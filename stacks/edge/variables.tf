variable "aws_region" {
  type    = string
  default = "us-east-1"
}

variable "environment" {
  description = "homologacao or producao — must be a key of the cluster stack's environments output."
  type        = string

  validation {
    condition     = contains(["homologacao", "producao"], var.environment)
    error_message = "environment must be homologacao or producao."
  }
}

variable "name" {
  type    = string
  default = "automotive-workshop"
}

variable "state_bucket" {
  description = "S3 bucket holding the remote states (this stack reads infra-k8s/cluster and lambda-auth)."
  type        = string
}

variable "cluster_state_key" {
  type    = string
  default = "infra-k8s/cluster.tfstate"
}

variable "lambda_state_key" {
  description = "State key of the authentication function for this environment (automotive-workshop-lambda-auth)."
  type        = string
  default     = ""
}

variable "lambda_enabled" {
  description = "Route POST /api/v1/auth/customer/login to the authentication function. Off until lambda-auth is applied for this environment."
  type        = bool
  default     = true
}

variable "throttling_burst_limit" {
  type    = number
  default = 100
}

variable "throttling_rate_limit" {
  type    = number
  default = 50
}

variable "access_log_retention_days" {
  type    = number
  default = 7
}
