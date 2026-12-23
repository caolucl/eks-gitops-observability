terraform {
  required_version = ">= 1.7"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 5.0"
    }
  }

  # Local state, like terraform/envs/dev -- but a separate state file, so the
  # cluster's `terraform destroy` can never delete this zone. Keep
  # terraform.tfstate in this folder (it's gitignored): it's how Terraform
  # knows it owns the zone.
}

provider "aws" {
  region = var.aws_region

  default_tags {
    tags = {
      Project   = "eks-gitops-observability"
      ManagedBy = "terraform"
      Stack     = "global-dns"
    }
  }
}
