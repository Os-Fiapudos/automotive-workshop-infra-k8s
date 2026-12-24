terraform {
  required_version = ">= 1.16"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "6.75.0"
    }
  }

  # Partial configuration, one state per environment
  # (key infra-k8s/edge-<environment>.tfstate) — README, "State".
  backend "s3" {}
}

provider "aws" {
  region = var.aws_region

  default_tags {
    tags = {
      project     = "automotive-workshop"
      stack       = "infra-k8s/edge"
      environment = var.environment
      managed-by  = "terraform"
    }
  }
}
