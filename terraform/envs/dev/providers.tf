# Helm provider shared by every in-cluster resource in this folder
# (argocd.tf, karpenter.tf, storage.tf), plus the local raw chart they use.
#
# Every in-cluster object goes through the helm provider (no kubectl provider).
# The helm provider only connects to the cluster when it actually installs or
# removes something, so a single `terraform apply` can create the cluster and
# everything in it, and `terraform destroy` works after the cluster is gone.

# Authenticates with a short-lived token from `aws eks get-token`, as the same
# IAM identity that runs Terraform (the cluster creator, which EKS grants
# cluster-admin by default). Requires the AWS CLI on the machine running
# Terraform.
provider "helm" {
  kubernetes = {
    host                   = module.eks.cluster_endpoint
    cluster_ca_certificate = base64decode(module.eks.cluster_certificate_authority_data)
    exec = {
      api_version = "client.authentication.k8s.io/v1beta1"
      command     = "aws"
      args        = ["eks", "get-token", "--cluster-name", module.eks.cluster_name, "--region", var.aws_region]
    }
  }
}

locals {
  # Local chart that applies plain manifests unchanged (terraform/charts/raw).
  raw_chart = "${path.module}/../../charts/raw"
}
