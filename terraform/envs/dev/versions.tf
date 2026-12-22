terraform {
  required_version = ">= 1.7"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 5.0"
    }
  
    helm = {
      source  = "hashicorp/helm"
      version = "~> 3.0"
    }
    # No kubectl/kubernetes provider on purpose: both need the cluster address
    # at plan time, which doesn't exist yet on a fresh build. In-cluster objects
    # go through helm_release + terraform/charts/raw instead (see providers.tf).
  }  

  # No remote backend configured yet — state is local. Fine for a single-
  # operator portfolio project; CI validates with `init -backend=false`.
}

provider "aws" {
  region = var.aws_region

  default_tags {
    tags = {
      Project     = "eks-gitops-observability"
      Environment = "dev"
      ManagedBy   = "terraform"
    }
  }
}
