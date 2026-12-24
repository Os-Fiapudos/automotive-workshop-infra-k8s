# Dashboards, alerts and the /ready synthetic of one environment (D8/D18, F3-12). The NRQL
# is specs/observability/design.md §5 of automotive-workshop-api; every Log query is scoped
# to the environment, every Span query to the service and the environment.

data "terraform_remote_state" "cluster" {
  backend = "s3"
  config = {
    bucket = var.state_bucket
    key    = "infra-k8s/cluster.tfstate"
    region = var.aws_region
  }
}

data "terraform_remote_state" "edge" {
  backend = "s3"
  config = {
    bucket = var.state_bucket
    key    = "infra-k8s/edge-${var.environment}.tfstate"
    region = var.aws_region
  }
}

locals {
  namespace = data.terraform_remote_state.cluster.outputs.environments[var.environment].namespace
  base_url  = trimsuffix(data.terraform_remote_state.edge.outputs.api_endpoint, "/")
  logs      = "FROM Log WHERE environment = '${var.environment}'"
  spans     = "FROM Span WHERE service.name = '${var.service_name}' AND deployment.environment = '${var.environment}' AND span.kind = 'server'"
  title     = "Automotive Workshop (${var.environment})"
}

resource "newrelic_one_dashboard" "this" {
  name        = local.title
  permissions = "public_read_only"

  page {
    name = "API e Kubernetes"

    widget_line {
      title  = "Latência por rota (p50/p95/p99, ms)"
      row    = 1
      column = 1
      width  = 6
      height = 3
      nrql_query {
        query = "SELECT percentile(duration.ms, 50, 95, 99) ${local.spans} FACET http.route TIMESERIES"
      }
    }

    widget_line {
      title  = "Erros HTTP por rota"
      row    = 1
      column = 7
      width  = 6
      height = 3
      nrql_query {
        query = "SELECT count(*) ${local.logs} AND event = 'http.request' AND numeric(status) >= 400 FACET route, status TIMESERIES"
      }
    }

    widget_line {
      title  = "CPU dos pods (cores)"
      row    = 4
      column = 1
      width  = 6
      height = 3
      nrql_query {
        query = "SELECT average(cpuUsedCores) FROM K8sContainerSample WHERE namespaceName = '${local.namespace}' FACET podName TIMESERIES"
      }
    }

    widget_line {
      title  = "Memória dos pods (bytes)"
      row    = 4
      column = 7
      width  = 6
      height = 3
      nrql_query {
        query = "SELECT average(memoryWorkingSetBytes) FROM K8sContainerSample WHERE namespaceName = '${local.namespace}' FACET podName TIMESERIES"
      }
    }
  }

  page {
    name = "Ordens de serviço"

    widget_bar {
      title  = "Volume diário de OS"
      row    = 1
      column = 1
      width  = 6
      height = 3
      nrql_query {
        query = "SELECT count(*) ${local.logs} AND event = 'service_order.created' TIMESERIES 1 day SINCE 30 days ago"
      }
    }

    widget_bar {
      title  = "Tempo médio por status (minutos)"
      row    = 1
      column = 7
      width  = 6
      height = 3
      nrql_query {
        query = "SELECT average(numeric(seconds_in_previous_status))/60 AS 'minutos' ${local.logs} AND event = 'service_order.status_changed' AND from_status IN ('IN_DIAGNOSIS','IN_PROGRESS','COMPLETED') FACET from_status SINCE 7 days ago"
      }
    }

    widget_line {
      title  = "Falhas de integração"
      row    = 4
      column = 1
      width  = 6
      height = 3
      nrql_query {
        query = "SELECT count(*) ${local.logs} AND event = 'integration.failure' FACET integration, reason TIMESERIES"
      }
    }

    widget_line {
      title  = "Falhas de processamento de OS"
      row    = 4
      column = 7
      width  = 6
      height = 3
      nrql_query {
        query = "SELECT count(*) ${local.logs} AND event = 'service_order.processing_failure' FACET route, status TIMESERIES"
      }
    }
  }
}

# ---- Alerts (requirements §4) ----

resource "newrelic_alert_policy" "this" {
  name                = local.title
  incident_preference = "PER_CONDITION"
}

resource "newrelic_nrql_alert_condition" "processing_5xx" {
  policy_id          = newrelic_alert_policy.this.id
  name               = "Falha de processamento de OS (5xx)"
  type               = "static"
  aggregation_method = "event_flow"
  aggregation_delay  = 120
  aggregation_window = 300

  nrql {
    query = "SELECT count(*) ${local.logs} AND event = 'service_order.processing_failure' AND numeric(status) >= 500"
  }

  critical {
    operator              = "above_or_equals"
    threshold             = var.thresholds.processing_5xx_per_5m
    threshold_duration    = 300
    threshold_occurrences = "at_least_once"
  }
}

resource "newrelic_nrql_alert_condition" "processing_409" {
  policy_id          = newrelic_alert_policy.this.id
  name               = "Conflitos de OS (409) acima do esperado"
  type               = "static"
  aggregation_method = "event_flow"
  aggregation_delay  = 120
  aggregation_window = 300

  nrql {
    query = "SELECT count(*) ${local.logs} AND event = 'service_order.processing_failure' AND numeric(status) = 409"
  }

  critical {
    operator              = "above_or_equals"
    threshold             = var.thresholds.processing_409_per_5m
    threshold_duration    = 300
    threshold_occurrences = "at_least_once"
  }
}

resource "newrelic_nrql_alert_condition" "resend" {
  policy_id          = newrelic_alert_policy.this.id
  name               = "Falhas de envio de e-mail (Resend)"
  type               = "static"
  aggregation_method = "event_flow"
  aggregation_delay  = 120
  aggregation_window = 900

  nrql {
    query = "SELECT count(*) ${local.logs} AND event = 'integration.failure' AND integration = 'resend'"
  }

  critical {
    operator              = "above_or_equals"
    threshold             = var.thresholds.resend_failures_per_15m
    threshold_duration    = 900
    threshold_occurrences = "at_least_once"
  }
}

# ---- /ready synthetic: 2 failed checks in a row ----

resource "newrelic_synthetics_monitor" "ready" {
  name              = "${local.title} /ready"
  type              = "SIMPLE"
  period            = "EVERY_MINUTE"
  status            = "ENABLED"
  uri               = "${local.base_url}/ready"
  locations_public  = [var.synthetic_location]
  validation_string = "ready"
  verify_ssl        = true
}

resource "newrelic_nrql_alert_condition" "ready" {
  policy_id          = newrelic_alert_policy.this.id
  name               = "API indisponível (/ready)"
  type               = "static"
  aggregation_method = "event_timer"
  aggregation_timer  = 60
  aggregation_window = 60

  nrql {
    query = "SELECT filter(count(*), WHERE result != 'SUCCESS') FROM SyntheticCheck WHERE monitorName = '${newrelic_synthetics_monitor.ready.name}'"
  }

  critical {
    operator              = "above_or_equals"
    threshold             = 1
    threshold_duration    = 120
    threshold_occurrences = "all"
  }
}

# ---- Optional e-mail notification ----

resource "newrelic_notification_destination" "email" {
  count = var.alert_email != "" ? 1 : 0

  name = "${local.title} e-mail"
  type = "EMAIL"

  property {
    key   = "email"
    value = var.alert_email
  }
}

resource "newrelic_notification_channel" "email" {
  count = var.alert_email != "" ? 1 : 0

  name           = "${local.title} e-mail"
  type           = "EMAIL"
  product        = "IINT"
  destination_id = newrelic_notification_destination.email[0].id

  property {
    key   = "subject"
    value = "[${var.environment}] {{issueTitle}}"
  }
}

resource "newrelic_workflow" "email" {
  count = var.alert_email != "" ? 1 : 0

  name                  = "${local.title} e-mail"
  muting_rules_handling = "NOTIFY_ALL_ISSUES"

  issues_filter {
    name = "policy"
    type = "FILTER"

    predicate {
      attribute = "labels.policyIds"
      operator  = "EXACTLY_MATCHES"
      values    = [newrelic_alert_policy.this.id]
    }
  }

  destination {
    channel_id = newrelic_notification_channel.email[0].id
  }
}
