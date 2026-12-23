output "role_arn" {
  description = "Annotate external-dns's ServiceAccount with this (argocd/apps/external-dns.yaml)"
  value       = aws_iam_role.this.arn
}
