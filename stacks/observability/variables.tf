variable "aws_region" {
  description = "Region of the S3 state bucket."
  type        = string
  default     = "us-east-1"
}

variable "environment" {
  description = "homologacao or producao — the API's APP_ENV, which every log line carries as environment."
  type        = string

  validation {
    condition     = contains(["homologacao", "producao"], var.environment)
    error_message = "environment must be homologacao or producao."
  }
}

variable "service_name" {
  description = "OTEL_SERVICE_NAME / service attribute of the API (k8s/configmap.yaml)."
  type        = string
  default     = "automotive-workshop-api"
}

variable "state_bucket" {
  description = "S3 bucket of the remote states (reads infra-k8s/cluster and infra-k8s/edge-<environment>)."
  type        = string
}

variable "synthetic_location" {
  type    = string
  default = "AWS_US_EAST_1"
}

variable "alert_email" {
  description = "E-mail that receives the alert policy's incidents. Empty: the policy exists, nobody is notified."
  type        = string
  default     = ""
}

# Thresholds of specs/observability/requirements.md §4 (D10 — proposal for the team to confirm).
variable "thresholds" {
  type = object({
    processing_5xx_per_5m   = number
    processing_409_per_5m   = number
    resend_failures_per_15m = number
  })
  default = {
    processing_5xx_per_5m   = 1
    processing_409_per_5m   = 10
    resend_failures_per_15m = 3
  }
}
