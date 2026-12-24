# Application secrets per environment (specs/cloud-deployment/design.md §2): generated here,
# read by the API's deploy (SECRETS_SOURCE=aws) and, for JWT_SECRET, by the authentication
# function. The values live in this stack's state: the S3 state bucket must be encrypted
# and private (scripts/bootstrap-state.sh).

resource "random_password" "jwt" {
  for_each = var.environments
  length   = 64
  special  = false
}

resource "random_password" "external_notification" {
  for_each = var.environments
  length   = 48
  special  = false
}

resource "random_password" "external_status" {
  for_each = var.environments
  length   = 48
  special  = false
}

resource "random_password" "admin" {
  for_each = var.environments
  length   = 24
  special  = false
}

resource "aws_secretsmanager_secret" "app" {
  for_each = var.environments

  name                    = "${var.name}/${each.key}/app"
  description             = "API application secrets (${each.key}) - JWT, external integration secrets, bootstrap admin"
  recovery_window_in_days = var.secret_recovery_window_days
}

resource "aws_secretsmanager_secret_version" "app" {
  for_each = var.environments

  secret_id = aws_secretsmanager_secret.app[each.key].id
  secret_string = jsonencode({
    JWT_SECRET                    = random_password.jwt[each.key].result
    EXTERNAL_NOTIFICATION_SECRET  = random_password.external_notification[each.key].result
    EXTERNAL_STATUS_UPDATE_SECRET = random_password.external_status[each.key].result
    ADMIN_EMAIL                   = each.value.admin_email
    ADMIN_PASSWORD                = random_password.admin[each.key].result
  })
}
