#!/usr/bin/env bash
# First deploy of the whole Phase 3 platform, in dependency order, by dispatching the CI
# workflows of the four repositories and waiting for each one. Runs from any machine with
# gh authenticated as an organization admin: no AWS CLI, Terraform or kubectl needed here,
# every apply runs in GitHub Actions with the Learner Lab credentials of the Environments.
#
#   scripts/first-deploy.sh            # every step, in order
#   scripts/first-deploy.sh lambda     # resume from a step (that step and the next ones)
#
# Steps (each one waits for its runs; re-running a step is safe, every apply is idempotent):
#   preflight  checks gh, the credentials in the Environments and the API code on develop
#   enable     CLOUD_DEPLOY_ENABLED=true in the four repositories
#   cluster    infra-k8s on main: state bucket, VPC, EKS, namespaces, secrets, edge (producao)
#   database   infra-db on main: RDS, secrets, databases and users
#   lambda     lambda-auth on develop (homologacao) and main (producao)
#   edge       infra-k8s on develop and main again: edge of both environments with the
#              customer login route of the function
#   api        API on develop (homologacao) and, when main already has the Phase 3 code,
#              on main (producao): image publish, migrations, admin bootstrap, rollout, smoke
#   grants     infra-db on main again: SELECT on customers for the function user (the table
#              only exists after the API's migrations)
#   summary    public endpoints of both environments
#
# Before it: scripts/set-aws-credentials.sh with the current lab session.
set -euo pipefail

org="${GITHUB_ORG:-Os-Fiapudos}"
api=automotive-workshop-api
k8s=automotive-workshop-infra-k8s
db=automotive-workshop-infra-db
lambda=automotive-workshop-lambda-auth
image_package="automotive-workshop-api"
steps=(preflight enable cluster database lambda edge api grants summary)

log() { printf '\n==> %s\n' "$*"; }
fail() { printf 'error: %s\n' "$*" >&2; exit 1; }

# dispatch <repo> <branch>: starts the CI workflow and prints the id of the new run.
dispatch() {
  local repo=$1 branch=$2 since id _
  local t=$(( $(date -u +%s) - 30 ))
  since="$(date -u -d "@$t" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -r "$t" +%Y-%m-%dT%H:%M:%SZ)"
  gh workflow run ci.yml --repo "$org/$repo" --ref "$branch" >/dev/null
  for _ in $(seq 1 30); do
    id="$(gh run list --repo "$org/$repo" --workflow ci.yml --branch "$branch" --event workflow_dispatch \
      --limit 5 --json databaseId,createdAt \
      --jq "[.[] | select(.createdAt >= \"$since\")] | sort_by(.createdAt) | last | .databaseId // empty")"
    [ -n "$id" ] && { echo "$id"; return; }
    sleep 4
  done
  fail "the run dispatched on $repo@$branch did not show up"
}

# wait_run <repo> <run id>: waits for the run; fails with its link when it does not succeed.
wait_run() {
  local repo=$1 id=$2
  echo "    https://github.com/$org/$repo/actions/runs/$id"
  if ! gh run watch "$id" --repo "$org/$repo" --interval 20 --exit-status >/dev/null 2>&1; then
    gh run view "$id" --repo "$org/$repo" --json jobs \
      --jq '.jobs[] | select(.conclusion == "failure") | "    failed job: \(.name)"' || true
    return 1
  fi
}

run_and_wait() {  # run_and_wait <repo> <branch>
  local id
  echo "  $1 @ $2"
  id="$(dispatch "$1" "$2")"
  wait_run "$1" "$id" || fail "$1 @ $2 failed: fix it and resume with: scripts/first-deploy.sh $current_step"
}

branch_has_phase3_api() {  # the cloud deploy (scripts/deploy.sh kubeconfig stage) is on that branch
  gh api "repos/$org/$api/contents/scripts/deploy.sh?ref=$1" --jq .content 2>/dev/null \
    | base64 -d 2>/dev/null | grep -q 'stage_kubeconfig'
}

image_is_public() {  # anonymous pull token for the GHCR package
  local owner="${org,,}"
  curl -fsS "https://ghcr.io/token?scope=repository:$owner/$image_package:pull" 2>/dev/null \
    | grep -q '"token"'
}

step_preflight() {
  log "preflight"
  gh auth status >/dev/null 2>&1 || fail "gh is not authenticated (gh auth login)"
  local repo environment missing=()
  for repo in "$api" "$k8s" "$db" "$lambda"; do
    for environment in homologacao producao; do
      gh secret list --repo "$org/$repo" --env "$environment" --json name --jq '.[].name' \
        | grep -qx AWS_SESSION_TOKEN || missing+=("$repo/$environment")
    done
  done
  [ ${#missing[@]} -eq 0 ] || fail "no AWS credentials in: ${missing[*]} (run scripts/set-aws-credentials.sh)"
  branch_has_phase3_api develop || fail "$api develop does not have the Phase 3 deploy yet: merge PR #52 first"
  echo "  credentials present in the 8 Environments; API develop has the Phase 3 deploy"
}

step_enable() {
  log "enable: CLOUD_DEPLOY_ENABLED=true"
  local repo
  for repo in "$api" "$k8s" "$db" "$lambda"; do
    gh variable set CLOUD_DEPLOY_ENABLED --repo "$org/$repo" --body true
  done
  # The edge applied together with the cluster has no function to route to yet.
  gh variable set LAMBDA_AUTH_ENABLED --repo "$org/$k8s" --body false
  echo "  done (LAMBDA_AUTH_ENABLED=false until the function exists)"
}

step_cluster() {
  log "cluster (infra-k8s @ main): takes ~15-20 min"
  gh variable set LAMBDA_AUTH_ENABLED --repo "$org/$k8s" --body false
  run_and_wait "$k8s" main
}

step_database() {
  log "database (infra-db @ main): takes ~10-15 min"
  run_and_wait "$db" main
}

step_lambda() {
  log "lambda (lambda-auth @ develop and main)"
  run_and_wait "$lambda" develop
  run_and_wait "$lambda" main
}

step_edge() {
  log "edge with the customer login route (infra-k8s @ develop and main)"
  gh variable set LAMBDA_AUTH_ENABLED --repo "$org/$k8s" --body true
  run_and_wait "$k8s" develop
  run_and_wait "$k8s" main
}

api_deploy() {  # api_deploy <branch>
  local branch=$1 id
  echo "  $api @ $branch"
  id="$(dispatch "$api" "$branch")"
  if wait_run "$api" "$id"; then return; fi
  if ! image_is_public && [ -z "$(gh variable list --repo "$org/$api" --json name --jq '.[] | select(.name == "GHCR_PULL_USERNAME") | .name')" ]; then
    cat <<EOF

  The image package is private, so the cluster cannot pull it. Make it public (one click):
    https://github.com/orgs/$org/packages/container/package/$image_package
    → Package settings → Danger Zone → Change visibility → Public
  (or set the GHCR_PULL_USERNAME variable and the GHCR_PULL_TOKEN Environment secret).
EOF
    if [ -t 0 ]; then
      read -r -p "  Press Enter once it is public to re-run the failed jobs... " _
      gh run rerun "$id" --repo "$org/$api" --failed
      wait_run "$api" "$id" || fail "$api @ $branch failed again: resume with scripts/first-deploy.sh api"
      return
    fi
  fi
  fail "$api @ $branch failed: fix it and resume with scripts/first-deploy.sh api"
}

step_api() {
  log "api: publish + migrations + bootstrap + rollout + smoke"
  api_deploy develop
  if branch_has_phase3_api main; then
    api_deploy main
  else
    echo "  main does not have the Phase 3 code yet: producao is skipped."
    echo "  After merging develop into main, run: scripts/first-deploy.sh api"
  fi
}

step_grants() {
  log "grants (infra-db @ main): SELECT on customers for the function users"
  run_and_wait "$db" main
}

step_summary() {
  log "summary"
  local branch id endpoint
  for branch in develop main; do
    id="$(gh run list --repo "$org/$k8s" --workflow ci.yml --branch "$branch" --status success \
      --limit 1 --json databaseId --jq '.[0].databaseId // empty')"
    [ -n "$id" ] || continue
    endpoint="$(gh run view "$id" --repo "$org/$k8s" --log 2>/dev/null \
      | grep -oE 'API endpoint \([a-z]+\): https://[^ ]+' | tail -1 || true)"
    [ -n "$endpoint" ] && echo "  $endpoint"
  done
  cat <<EOF
  Next:
    - customer login: POST <endpoint>/api/v1/auth/customer/login {"document": "<CPF>"}
    - admin password: Secrets Manager automotive-workshop/<environment>/app (ADMIN_EMAIL/ADMIN_PASSWORD)
    - New Relic (optional): NEW_RELIC_ENABLED=true + account variables/secrets, then re-run: scripts/first-deploy.sh edge
EOF
}

start="${1:-preflight}"
found=false
for current_step in "${steps[@]}"; do
  [ "$current_step" = "$start" ] && found=true
  $found && "step_$current_step"
done
$found || fail "unknown step: $start (one of: ${steps[*]})"
log "first deploy finished"
