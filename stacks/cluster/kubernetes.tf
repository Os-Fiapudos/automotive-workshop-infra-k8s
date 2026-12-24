# Cluster-wide objects Terraform owns: metrics-server (the HPA reads it) and the
# environment namespaces. The API's own objects (Deployment, Jobs, Secrets, ConfigMaps) are
# created by the API's deploy — never by Terraform (no object owned by both).

resource "helm_release" "metrics_server" {
  name       = "metrics-server"
  repository = "https://kubernetes-sigs.github.io/metrics-server/"
  chart      = "metrics-server"
  version    = var.metrics_server_chart_version
  namespace  = "kube-system"

  depends_on = [aws_eks_addon.core]
}

resource "kubernetes_namespace_v1" "environment" {
  for_each = var.environments

  metadata {
    name = each.value.namespace
    labels = {
      "app.kubernetes.io/part-of" = "automotive-workshop"
      "automotive-workshop/env"   = each.key
      # Every manifest of the API's k8s/ meets the restricted profile.
      "pod-security.kubernetes.io/enforce" = "restricted"
      "pod-security.kubernetes.io/warn"    = "restricted"
    }
  }

  depends_on = [aws_eks_node_group.default]
}
