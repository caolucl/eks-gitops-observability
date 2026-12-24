output "bucket_name" {
  description = "loki.storage.bucketNames in argocd/apps/loki.yaml"
  value       = aws_s3_bucket.this.id
}

output "role_arn" {
  description = "Annotate Loki's ServiceAccount with this (argocd/apps/loki.yaml)"
  value       = aws_iam_role.this.arn
}
