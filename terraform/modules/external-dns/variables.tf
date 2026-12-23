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

variable "hosted_zone_ids" {
  description = "Route 53 hosted zones external-dns may change records in"
  type        = list(string)
}

variable "namespace" {
  description = "Namespace external-dns runs in (argocd/apps/external-dns.yaml)"
  type        = string
  default     = "external-dns"
}

variable "service_account" {
  description = "external-dns ServiceAccount name (the chart's default for release external-dns)"
  type        = string
  default     = "external-dns"
}

variable "tags" {
  type    = map(string)
  default = {}
}
