variable "cluster_name" {
  type = string
}

variable "oidc_provider_arn" {
  description = "The EKS cluster's IAM OIDC provider ARN (module.eks.oidc_provider_arn)"
  type        = string
}

variable "oidc_provider_url" {
  description = "The EKS cluster's OIDC issuer URL (module.eks.oidc_provider_url)"
  type        = string
}

variable "namespace" {
  description = "Namespace Loki runs in (argocd/apps/loki.yaml)"
  type        = string
  default     = "monitoring"
}

variable "service_account" {
  description = "Loki's ServiceAccount name (serviceAccount.name in argocd/apps/loki.yaml)"
  type        = string
  default     = "loki"
}

variable "force_destroy" {
  description = "Let terraform destroy delete the bucket even with logs in it"
  type        = bool
  default     = true
}

variable "tags" {
  type    = map(string)
  default = {}
}
