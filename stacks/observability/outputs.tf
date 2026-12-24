output "dashboard_permalink" {
  value = newrelic_one_dashboard.this.permalink
}

output "alert_policy_id" {
  value = newrelic_alert_policy.this.id
}

output "synthetic_monitor_id" {
  value = newrelic_synthetics_monitor.ready.id
}
