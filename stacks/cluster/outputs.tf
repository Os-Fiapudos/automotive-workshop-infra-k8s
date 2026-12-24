# The contract with the other stacks and repositories (specs/cloud-deployment/design.md §2
# in automotive-workshop-api). No output holds a credential.

output "vpc_id" {
  value = aws_vpc.this.id
}

output "vpc_cidr" {
  value = aws_vpc.this.cidr_block
}

output "private_subnet_ids" {
  value = aws_subnet.private[*].id
}

output "public_subnet_ids" {
  value = aws_subnet.public[*].id
}

output "cluster_name" {
  value = aws_eks_cluster.this.name
}

output "cluster_security_group_id" {
  description = "Security group of the nodes (RDS accepts 5432 from it — infra-db)."
  value       = aws_eks_cluster.this.vpc_config[0].cluster_security_group_id
}

output "node_group_asg_name" {
  description = "Auto Scaling group of the node group (the NLB target groups attach to it — stacks/edge)."
  value       = aws_eks_node_group.default.resources[0].autoscaling_groups[0].name
}

output "environments" {
  description = "Namespace and NodePort per environment."
  value       = { for name, environment in var.environments : name => { namespace = environment.namespace, node_port = environment.node_port } }
}

output "app_secret_arns" {
  value = { for name, secret in aws_secretsmanager_secret.app : name => secret.arn }
}
