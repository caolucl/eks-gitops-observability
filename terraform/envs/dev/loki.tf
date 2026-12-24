# S3 storage for Loki (argocd/apps/loki.yaml): the bucket, and an IRSA role
# that Loki's ServiceAccount assumes to use it.
module "loki_storage" {
  source = "../../modules/loki-storage"

  cluster_name      = var.cluster_name
  oidc_provider_arn = module.eks.oidc_provider_arn
  oidc_provider_url = module.eks.oidc_provider_url
}
