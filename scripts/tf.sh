#!/usr/bin/env bash
# terraform for one stack with its S3 backend configured from the environment.
#   scripts/tf.sh <cluster|edge|observability> [environment] <terraform args...>
# edge and observability need the environment (homologacao|producao).
# Needs the lab credentials; TF_STATE_BUCKET is optional (see below).
set -euo pipefail

# Without TF_STATE_BUCKET, the bucket scripts/bootstrap-state.sh creates for this account.
: "${TF_STATE_BUCKET:=automotive-workshop-tfstate-$(aws sts get-caller-identity --query Account --output text)}"

stack="${1:?usage: scripts/tf.sh <cluster|edge|observability> [environment] <args...>}"; shift
case "$stack" in
  cluster) key="infra-k8s/cluster.tfstate"; env_vars=() ;;
  edge|observability)
    environment="${1:?$stack needs the environment (homologacao|producao)}"; shift
    case "$environment" in homologacao|producao) ;; *) echo "unknown environment: $environment" >&2; exit 2 ;; esac
    key="infra-k8s/${stack}-${environment}.tfstate"
    env_vars=(-var="environment=$environment" -var="state_bucket=$TF_STATE_BUCKET") ;;
  *) echo "unknown stack: $stack" >&2; exit 2 ;;
esac

root="$(cd "$(dirname "$0")/.." && pwd)"
dir="$root/stacks/$stack"
region="${AWS_REGION:-us-east-1}"
# A separate data dir per stack+environment: switching environments never reuses a
# backend initialised for the other one.
export TF_DATA_DIR="$dir/.terraform-${environment:-shared}"

terraform -chdir="$dir" init -input=false -reconfigure \
  -backend-config="bucket=$TF_STATE_BUCKET" \
  -backend-config="key=$key" \
  -backend-config="region=$region" \
  -backend-config="use_lockfile=true" >/dev/null

command="${1:?missing terraform command (plan, apply, output...)}"; shift
case "$command" in
  plan|apply|destroy|import|refresh)
    terraform -chdir="$dir" "$command" -var="aws_region=$region" "${env_vars[@]}" "$@" ;;
  *) terraform -chdir="$dir" "$command" "$@" ;;
esac
