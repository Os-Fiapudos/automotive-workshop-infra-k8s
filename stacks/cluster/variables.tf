variable "aws_region" {
  description = "Learner Lab region (proposal: us-east-1 — confirm in the lab)."
  type        = string
  default     = "us-east-1"
}

variable "name" {
  description = "Prefix of every resource name."
  type        = string
  default     = "automotive-workshop"
}

variable "lab_role_name" {
  description = "The only IAM role the Learner Lab lets us use — for the cluster and the nodes (D1)."
  type        = string
  default     = "LabRole"
}

variable "kubernetes_version" {
  description = "EKS version (proposal — check `aws eks describe-cluster-versions` in the lab). Keep KUBERNETES_VERSION of the API's iac.yml in sync."
  type        = string
  default     = "1.35"
}

variable "vpc_cidr" {
  type    = string
  default = "10.40.0.0/16"
}

variable "node_instance_type" {
  description = "Managed node group instance type (D15)."
  type        = string
  default     = "t3.medium"
}

variable "node_min_size" {
  type    = number
  default = 2
}

variable "node_desired_size" {
  type    = number
  default = 2
}

variable "node_max_size" {
  description = "Upper bound of the node group (D15: no Cluster Autoscaler — the HPA scales pods, this bounds the nodes)."
  type        = number
  default     = 4
}

variable "environments" {
  description = "One namespace per environment in the single cluster (D7), and the NodePort the environment's NLB targets (ADR-003)."
  type = map(object({
    namespace   = string
    node_port   = number
    admin_email = string
  }))
  default = {
    homologacao = {
      namespace   = "automotive-workshop-hml"
      node_port   = 30080
      admin_email = "admin@homologacao.automotive-workshop.invalid"
    }
    producao = {
      namespace   = "automotive-workshop-prd"
      node_port   = 30081
      admin_email = "admin@producao.automotive-workshop.invalid"
    }
  }
}

variable "metrics_server_chart_version" {
  description = "metrics-server Helm chart (the HPA needs it)."
  type        = string
  default     = "3.14.0"
}

variable "newrelic_enabled" {
  description = "Install the New Relic Kubernetes integration (nri-bundle — D8/D18, specs/observability/ BR13). Needs newrelic_license_key."
  type        = bool
  default     = false
}

variable "newrelic_license_key" {
  description = "New Relic ingest license key (pass with TF_VAR_newrelic_license_key; never commit it)."
  type        = string
  default     = ""
  sensitive   = true
}

variable "newrelic_chart_version" {
  type    = string
  default = "9.0.7"
}

variable "secret_recovery_window_days" {
  description = "Secrets Manager recovery window. 0 deletes at once, so a destroyed lab can be recreated with the same names."
  type        = number
  default     = 0
}
