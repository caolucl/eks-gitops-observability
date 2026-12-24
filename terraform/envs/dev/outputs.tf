output "cluster_name" {
  value = module.eks.cluster_name
}

output "cluster_endpoint" {
  value = module.eks.cluster_endpoint
}

output "configure_kubectl" {
  description = "Run this to point kubectl at the new cluster"
  value       = "aws eks update-kubeconfig --region ${var.aws_region} --name ${module.eks.cluster_name}"
}

output "ecr_repository_url" {
  value = module.ecr.repository_url
}

output "vpc_id" {
  value = module.vpc.vpc_id
}

# Stage 7 — fed into argocd/apps/karpenter.yaml's Helm values.
output "karpenter_controller_role_arn" {
  value = module.karpenter.controller_role_arn
}

output "karpenter_interruption_queue" {
  value = module.karpenter.interruption_queue_name
}

output "karpenter_node_role_name" {
  description = "The EC2NodeClass 'role' field in argocd/apps/karpenter-nodepool.yaml"
  value       = module.karpenter.node_iam_role_name
}

# Stage 8 — fed into argocd/apps/aws-load-balancer-controller.yaml's Helm values.
output "alb_controller_role_arn" {
  value = module.alb_controller.controller_role_arn
}
# Stage 9
output "argocd_admin_password_command" {
  description = "Prints the initial Argo CD admin password"
  value       = "kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d; echo"
}

output "argocd_url_command" {
  description = "Prints the Argo CD ALB hostname once the AWS Load Balancer Controller has provisioned it"
  value       = "kubectl -n argocd get ingress argocd-server -o jsonpath='{.status.loadBalancer.ingress[0].hostname}'; echo"
}

# Shared ALB / DNS
output "wildcard_certificate_arn" {
  description = "ACM certificate for *.<domain_name>; the ALB controller discovers it by hostname"
  value       = aws_acm_certificate_validation.wildcard.certificate_arn
}

output "external_dns_role_arn" {
  description = "Goes into argocd/apps/external-dns.yaml (ServiceAccount annotation)"
  value       = module.external_dns.role_arn
}

output "service_urls" {
  description = "Where each service answers once external-dns has created the records"
  value = {
    demo_app    = "https://demo-app.${var.domain_name}"
    demo_app_02 = "https://demo-app-02.${var.domain_name}"
    argocd      = "https://argocd.${var.domain_name}"
    grafana     = "https://grafana.${var.domain_name}"
  }
}

# Loki on S3 -- fed into argocd/apps/loki.yaml's Helm values.
output "loki_bucket_name" {
  value = module.loki_storage.bucket_name
}

output "loki_role_arn" {
  value = module.loki_storage.role_arn
}

# CloudFront in front of Argo CD (cloudfront.tf)
output "argocd_cloudfront_domain" {
  description = "argocd.<domain_name> is an alias to this"
  value       = aws_cloudfront_distribution.argocd.domain_name
}
