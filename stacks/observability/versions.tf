terraform {
  required_version = ">= 1.16"

  required_providers {
    newrelic = {
      source  = "newrelic/newrelic"
      version = "3.104.2"
    }
  }

  # Partial configuration (key infra-k8s/observability-<environment>.tfstate).
  backend "s3" {}
}

# Credentials from the environment, never from tfvars:
#   NEW_RELIC_API_KEY (User key), NEW_RELIC_ACCOUNT_ID, NEW_RELIC_REGION (US|EU).
provider "newrelic" {}
