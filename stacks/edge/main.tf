# One edge per environment (ADR-003): API Gateway HTTP API → VPC link → internal NLB →
# the environment's NodePort on the nodes; POST /api/v1/auth/customer/login → Lambda.

data "terraform_remote_state" "cluster" {
  backend = "s3"
  config = {
    bucket = var.state_bucket
    key    = var.cluster_state_key
    region = var.aws_region
  }
}

data "terraform_remote_state" "lambda" {
  count   = var.lambda_enabled ? 1 : 0
  backend = "s3"
  config = {
    bucket = var.state_bucket
    key    = var.lambda_state_key != "" ? var.lambda_state_key : "lambda-auth/${var.environment}.tfstate"
    region = var.aws_region
  }
}

locals {
  cluster     = data.terraform_remote_state.cluster.outputs
  node_port   = local.cluster.environments[var.environment].node_port
  prefix      = "${var.name}-${var.environment == "producao" ? "prd" : "hml"}"
  lambda      = var.lambda_enabled ? data.terraform_remote_state.lambda[0].outputs : null
  lambda_name = var.lambda_enabled ? local.lambda.function_name : null
}

# ---- Internal NLB in front of the NodePort ----

resource "aws_lb" "api" {
  name               = local.prefix
  internal           = true
  load_balancer_type = "network"
  subnets            = local.cluster.private_subnet_ids
  security_groups    = [aws_security_group.nlb.id]

  enable_cross_zone_load_balancing = true
}

resource "aws_security_group" "nlb" {
  name        = "${local.prefix}-nlb"
  description = "Internal NLB of ${var.environment}: only the VPC link reaches it"
  vpc_id      = local.cluster.vpc_id
}

resource "aws_vpc_security_group_ingress_rule" "nlb_from_vpc_link" {
  security_group_id            = aws_security_group.nlb.id
  referenced_security_group_id = aws_security_group.vpc_link.id
  ip_protocol                  = "tcp"
  from_port                    = 80
  to_port                      = 80
}

resource "aws_vpc_security_group_egress_rule" "nlb_to_nodes" {
  security_group_id = aws_security_group.nlb.id
  cidr_ipv4         = local.cluster.vpc_cidr
  ip_protocol       = "tcp"
  from_port         = local.node_port
  to_port           = local.node_port
}

resource "aws_lb_target_group" "api" {
  name        = local.prefix
  port        = local.node_port
  protocol    = "TCP"
  target_type = "instance"
  vpc_id      = local.cluster.vpc_id

  # The same signal as the pods' readinessProbe: a node whose pods cannot reach the
  # database is taken out of the NLB.
  health_check {
    protocol            = "HTTP"
    path                = "/ready"
    port                = "traffic-port"
    healthy_threshold   = 2
    unhealthy_threshold = 2
    interval            = 10
  }

  deregistration_delay = 30
}

resource "aws_autoscaling_attachment" "api" {
  autoscaling_group_name = local.cluster.node_group_asg_name
  lb_target_group_arn    = aws_lb_target_group.api.arn
}

resource "aws_lb_listener" "api" {
  load_balancer_arn = aws_lb.api.arn
  port              = 80
  protocol          = "TCP"

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.api.arn
  }
}

# ---- API Gateway HTTP API ----

resource "aws_security_group" "vpc_link" {
  name        = "${local.prefix}-vpc-link"
  description = "VPC link of the ${var.environment} HTTP API"
  vpc_id      = local.cluster.vpc_id
}

resource "aws_vpc_security_group_egress_rule" "vpc_link_to_nlb" {
  security_group_id            = aws_security_group.vpc_link.id
  referenced_security_group_id = aws_security_group.nlb.id
  ip_protocol                  = "tcp"
  from_port                    = 80
  to_port                      = 80
}

resource "aws_apigatewayv2_vpc_link" "this" {
  name               = local.prefix
  subnet_ids         = local.cluster.private_subnet_ids
  security_group_ids = [aws_security_group.vpc_link.id]
}

resource "aws_apigatewayv2_api" "this" {
  name          = local.prefix
  protocol_type = "HTTP"
  description   = "Automotive workshop API (${var.environment})"
}

resource "aws_cloudwatch_log_group" "access" {
  name              = "/aws/apigateway/${local.prefix}"
  retention_in_days = var.access_log_retention_days
}

resource "aws_apigatewayv2_stage" "default" {
  api_id      = aws_apigatewayv2_api.this.id
  name        = "$default"
  auto_deploy = true

  default_route_settings {
    throttling_burst_limit = var.throttling_burst_limit
    throttling_rate_limit  = var.throttling_rate_limit
  }

  # No request/response body, header or query string is logged (tokens, documents).
  access_log_settings {
    destination_arn = aws_cloudwatch_log_group.access.arn
    format = jsonencode({
      requestId          = "$context.requestId"
      routeKey           = "$context.routeKey"
      status             = "$context.status"
      responseLatency    = "$context.responseLatency"
      integrationStatus  = "$context.integrationStatus"
      integrationLatency = "$context.integrationLatency"
      integrationError   = "$context.integrationErrorMessage"
    })
  }
}

resource "aws_apigatewayv2_integration" "api" {
  api_id             = aws_apigatewayv2_api.this.id
  integration_type   = "HTTP_PROXY"
  integration_method = "ANY"
  integration_uri    = aws_lb_listener.api.arn
  connection_type    = "VPC_LINK"
  connection_id      = aws_apigatewayv2_vpc_link.this.id

  # The gateway request id becomes the API's correlation id (specs/observability/), so a
  # request can be followed from the access log to the API logs and traces.
  request_parameters = {
    "overwrite:header.X-Correlation-ID" = "$context.requestId"
  }
}

resource "aws_apigatewayv2_route" "api" {
  for_each = toset(["ANY /{proxy+}", "GET /"])

  api_id    = aws_apigatewayv2_api.this.id
  route_key = each.key
  target    = "integrations/${aws_apigatewayv2_integration.api.id}"
}

# ---- Customer login → authentication function (D19) ----

resource "aws_apigatewayv2_integration" "login" {
  count = var.lambda_enabled ? 1 : 0

  api_id                 = aws_apigatewayv2_api.this.id
  integration_type       = "AWS_PROXY"
  integration_uri        = local.lambda.invoke_arn
  payload_format_version = "2.0"
  timeout_milliseconds   = 10000
}

resource "aws_apigatewayv2_route" "login" {
  count = var.lambda_enabled ? 1 : 0

  api_id    = aws_apigatewayv2_api.this.id
  route_key = "POST /api/v1/auth/customer/login"
  target    = "integrations/${aws_apigatewayv2_integration.login[0].id}"
}

resource "aws_lambda_permission" "login" {
  count = var.lambda_enabled ? 1 : 0

  statement_id  = "AllowApiGateway-${local.prefix}"
  action        = "lambda:InvokeFunction"
  function_name = local.lambda_name
  principal     = "apigateway.amazonaws.com"
  source_arn    = "${aws_apigatewayv2_api.this.execution_arn}/*/*/api/v1/auth/customer/login"
}
