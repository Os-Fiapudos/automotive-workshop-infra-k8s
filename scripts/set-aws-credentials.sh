#!/usr/bin/env bash
# Stores the AWS Academy Learner Lab credentials in the homologacao and producao GitHub
# Environments of the four repositories. The lab session expires after ~4 h (D1): run this
# again after each new session, before any deploy.
#
#   scripts/set-aws-credentials.sh            # reads the [default] profile of ~/.aws/credentials
#   AWS_PROFILE=lab scripts/set-aws-credentials.sh
#   scripts/set-aws-credentials.sh < block.txt # the "AWS CLI" block of the lab page, pasted
#
# Learner Lab → AWS Details → AWS CLI → Show gives the block:
#   [default]
#   aws_access_key_id=...
#   aws_secret_access_key=...
#   aws_session_token=...
# Values go to `gh secret set` through stdin: they are never printed nor passed as arguments.
# Needs gh authenticated with admin rights on the organization.
set -euo pipefail

org="${GITHUB_ORG:-Os-Fiapudos}"
repos=(automotive-workshop-api automotive-workshop-infra-k8s automotive-workshop-infra-db automotive-workshop-lambda-auth)
environments=(homologacao producao)
profile="${AWS_PROFILE:-default}"

# Prints the value of key $2 in profile $1 of an INI stream on stdin.
ini_value() {
  awk -v profile="[$1]" -v key="$2" '
    /^[[:space:]]*\[/ { gsub(/[[:space:]]/, ""); in_profile = ($0 == profile); next }
    in_profile {
      line = $0; sub(/^[[:space:]]+/, "", line)
      split(line, kv, "=")
      name = kv[1]; gsub(/[[:space:]]/, "", name)
      if (name == key) { sub(/^[^=]*=[[:space:]]*/, "", line); sub(/[[:space:]\r]+$/, "", line); print line; exit }
    }'
}

if [ -t 0 ]; then
  source_file="${AWS_SHARED_CREDENTIALS_FILE:-$HOME/.aws/credentials}"
  [ -r "$source_file" ] || { echo "no $source_file: paste the lab's AWS CLI block on stdin instead" >&2; exit 2; }
  input="$(cat "$source_file")"
  origin="$source_file [$profile]"
else
  input="$(cat)"
  origin="stdin [$profile]"
fi

access_key="$(printf '%s\n' "$input" | ini_value "$profile" aws_access_key_id)"
secret_key="$(printf '%s\n' "$input" | ini_value "$profile" aws_secret_access_key)"
session_token="$(printf '%s\n' "$input" | ini_value "$profile" aws_session_token)"

for pair in "aws_access_key_id:$access_key" "aws_secret_access_key:$secret_key" "aws_session_token:$session_token"; do
  [ -n "${pair#*:}" ] || { echo "missing ${pair%%:*} in $origin" >&2; exit 2; }
done
case "$access_key" in
  ASIA*) ;;  # temporary (session) credentials, what the Learner Lab hands out
  *) echo "warning: the access key does not look like Learner Lab session credentials (ASIA...)" >&2 ;;
esac

gh auth status >/dev/null 2>&1 || { echo "gh is not authenticated (gh auth login)" >&2; exit 2; }

for repo in "${repos[@]}"; do
  for environment in "${environments[@]}"; do
    printf '%s' "$access_key" | gh secret set AWS_ACCESS_KEY_ID --repo "$org/$repo" --env "$environment"
    printf '%s' "$secret_key" | gh secret set AWS_SECRET_ACCESS_KEY --repo "$org/$repo" --env "$environment"
    printf '%s' "$session_token" | gh secret set AWS_SESSION_TOKEN --repo "$org/$repo" --env "$environment"
  done
  echo "$repo: credentials stored in ${environments[*]}"
done
echo "Done ($origin). They expire with the lab session (~4 h)."
