# One EKS cluster for both environments (D7), a managed node group bounded by min/max (D15,
# ADR-002: the HPA scales pods; no Cluster Autoscaler). LabRole for both the cluster and the
# nodes — the Learner Lab does not allow creating IAM roles (D1).

data "aws_iam_role" "lab_role" {
  name = var.lab_role_name
}

resource "aws_eks_cluster" "this" {
  name     = var.name
  version  = var.kubernetes_version
  role_arn = data.aws_iam_role.lab_role.arn

  vpc_config {
    subnet_ids              = concat(aws_subnet.private[*].id, aws_subnet.public[*].id)
    endpoint_private_access = true
    # The GitHub runners deploy over the public endpoint (with the Learner Lab credentials).
    endpoint_public_access = true
  }

  access_config {
    authentication_mode                         = "API_AND_CONFIG_MAP"
    bootstrap_cluster_creator_admin_permissions = true
  }

  depends_on = [aws_route_table_association.private, aws_route_table_association.public]
}

resource "aws_eks_node_group" "default" {
  cluster_name    = aws_eks_cluster.this.name
  node_group_name = "${var.name}-default"
  node_role_arn   = data.aws_iam_role.lab_role.arn
  subnet_ids      = aws_subnet.private[*].id
  instance_types  = [var.node_instance_type]
  capacity_type   = "ON_DEMAND"

  scaling_config {
    min_size     = var.node_min_size
    desired_size = var.node_desired_size
    max_size     = var.node_max_size
  }

  update_config {
    max_unavailable = 1
  }

  lifecycle {
    # Someone may resize by hand in the console during the demo; Terraform does not undo it.
    ignore_changes = [scaling_config[0].desired_size]
  }
}

resource "aws_eks_addon" "core" {
  for_each = toset(["vpc-cni", "kube-proxy", "coredns"])

  cluster_name                = aws_eks_cluster.this.name
  addon_name                  = each.key
  resolve_conflicts_on_create = "OVERWRITE"
  resolve_conflicts_on_update = "OVERWRITE"

  depends_on = [aws_eks_node_group.default]
}

# The internal NLB of each environment (stacks/edge) reaches the API on the nodes'
# NodePorts. Managed nodes use the cluster security group, so the rule goes there.
resource "aws_vpc_security_group_ingress_rule" "node_ports" {
  for_each = var.environments

  security_group_id = aws_eks_cluster.this.vpc_config[0].cluster_security_group_id
  description       = "NLB to the ${each.key} NodePort"
  cidr_ipv4         = var.vpc_cidr
  ip_protocol       = "tcp"
  from_port         = each.value.node_port
  to_port           = each.value.node_port
}
