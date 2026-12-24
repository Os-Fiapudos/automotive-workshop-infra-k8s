#!/usr/bin/env bash
# Creates the S3 bucket holding every Terraform state of the project (infra-k8s, infra-db,
# lambda-auth). Run once per Learner Lab account, with the lab credentials loaded.
# Idempotent: an existing bucket only has its protections (re)applied.
#
# The states hold generated secrets (random_password): the bucket is private, encrypted
# and versioned. Locking uses S3 native lock files (use_lockfile=true) — no DynamoDB.
set -euo pipefail

region="${AWS_REGION:-us-east-1}"
account="$(aws sts get-caller-identity --query Account --output text)"
bucket="${TF_STATE_BUCKET:-automotive-workshop-tfstate-${account}}"

if aws s3api head-bucket --bucket "$bucket" 2>/dev/null; then
  echo "bucket $bucket already exists"
else
  if [ "$region" = "us-east-1" ]; then
    aws s3api create-bucket --bucket "$bucket" --region "$region" >/dev/null
  else
    aws s3api create-bucket --bucket "$bucket" --region "$region" \
      --create-bucket-configuration "LocationConstraint=$region" >/dev/null
  fi
  echo "bucket $bucket created"
fi

aws s3api put-public-access-block --bucket "$bucket" --public-access-block-configuration \
  BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true
aws s3api put-bucket-versioning --bucket "$bucket" --versioning-configuration Status=Enabled
aws s3api put-bucket-encryption --bucket "$bucket" --server-side-encryption-configuration \
  '{"Rules":[{"ApplyServerSideEncryptionByDefault":{"SSEAlgorithm":"AES256"},"BucketKeyEnabled":true}]}'

echo "TF_STATE_BUCKET=$bucket"
