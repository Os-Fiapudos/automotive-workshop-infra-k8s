# New Relic Kubernetes integration (specs/observability/ BR13: CPU/memory of pods and
# nodes, pod logs) — off until the team has the account (newrelic_enabled + license key).
# Dashboards, alerts and the synthetic monitor are in stacks/observability.

resource "kubernetes_namespace_v1" "newrelic" {
  count = var.newrelic_enabled ? 1 : 0

  metadata {
    name = "newrelic"
    # The agents read host metrics and need privileged pods.
    labels = { "pod-security.kubernetes.io/enforce" = "privileged" }
  }
}

resource "helm_release" "newrelic" {
  count = var.newrelic_enabled ? 1 : 0

  name       = "newrelic-bundle"
  repository = "https://helm-charts.newrelic.com"
  chart      = "nri-bundle"
  version    = var.newrelic_chart_version
  namespace  = kubernetes_namespace_v1.newrelic[0].metadata[0].name

  set = [
    { name = "global.cluster", value = var.name },
    { name = "newrelic-infrastructure.privileged", value = "true" },
    { name = "kube-state-metrics.enabled", value = "true" },
    { name = "newrelic-logging.enabled", value = "true" },
    { name = "kubeEvents.enabled", value = "true" },
  ]
  set_sensitive = [
    { name = "global.licenseKey", value = var.newrelic_license_key },
  ]

  lifecycle {
    precondition {
      condition     = var.newrelic_license_key != ""
      error_message = "newrelic_enabled needs newrelic_license_key (TF_VAR_newrelic_license_key)."
    }
  }

  depends_on = [helm_release.metrics_server]
}
