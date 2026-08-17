output "cluster_name" {
  value = aws_eks_cluster.main.name
}

output "cluster_endpoint" {
  value     = aws_eks_cluster.main.endpoint
  sensitive = true
}

output "region" {
  value = var.region
}

output "configure_kubectl" {
  description = "Run this to point kubectl at the new cluster."
  value       = "aws eks update-kubeconfig --region ${var.region} --name ${aws_eks_cluster.main.name}"
}

output "alb_controller_role_arn" {
  description = "Pass to the AWS Load Balancer Controller service account."
  value       = aws_iam_role.alb.arn
}

output "vpc_id" {
  value = aws_vpc.main.id
}

output "capacity_type" {
  description = "SPOT or ON_DEMAND - the largest single lever on the bill."
  value       = var.capacity_type
}

output "estimated_monthly_cost_usd" {
  description = <<-EOT
    Rough run-rate if this is left up for a month. Control plane is fixed at
    $73; nodes vary with capacity type; NAT is ~$32 plus data processing; ALB
    is ~$18. Real figures and how to cut them are in docs/cost.md.
  EOT
  value = format(
    "~$%d/month (control plane $73 + %d x %s nodes + NAT $32 + ALB $18)",
    73 + 32 + 18 + (var.desired_nodes * (var.capacity_type == "SPOT" ? 18 : 60)),
    var.desired_nodes,
    var.capacity_type
  )
}
