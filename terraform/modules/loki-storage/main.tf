data "aws_caller_identity" "current" {}
data "aws_partition" "current" {}

locals {
  oidc_sub = "${replace(var.oidc_provider_url, "https://", "")}:sub"
  oidc_aud = "${replace(var.oidc_provider_url, "https://", "")}:aud"

  # Bucket names are global across all AWS accounts, so the account ID keeps
  # this one unique: eks-gitops-observability-dev-loki-<account id>.
  bucket_name = "${var.cluster_name}-loki-${data.aws_caller_identity.current.account_id}"
}

# --------------------------------------------------------------------------
# Bucket for Loki's chunks, index and ruler data. Loki's compactor applies
# retention (limits_config.retention_period in argocd/apps/loki.yaml), so
# there's no expiry rule here.
#
# force_destroy lets `terraform destroy` delete the bucket with logs still in
# it: this is a dev cluster that's rebuilt often. Loki can't write after its
# policy is gone, and the policy is destroyed first (it depends on the
# bucket), so nothing lands in the bucket while it's being emptied.
# --------------------------------------------------------------------------
resource "aws_s3_bucket" "this" {
  bucket        = local.bucket_name
  force_destroy = var.force_destroy
  tags          = var.tags
}

resource "aws_s3_bucket_public_access_block" "this" {
  bucket                  = aws_s3_bucket.this.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_server_side_encryption_configuration" "this" {
  bucket = aws_s3_bucket.this.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "this" {
  bucket = aws_s3_bucket.this.id

  rule {
    id     = "abort-incomplete-uploads"
    status = "Enabled"
    filter {}

    abort_incomplete_multipart_upload {
      days_after_initiation = 1
    }
  }
}

# --------------------------------------------------------------------------
# IRSA role for Loki. Only its ServiceAccount, in its namespace, can assume
# it, and only with the sts.amazonaws.com audience.
# --------------------------------------------------------------------------
data "aws_iam_policy_document" "assume_role" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRoleWithWebIdentity"]

    principals {
      type        = "Federated"
      identifiers = [var.oidc_provider_arn]
    }

    condition {
      test     = "StringEquals"
      variable = local.oidc_sub
      values   = ["system:serviceaccount:${var.namespace}:${var.service_account}"]
    }

    condition {
      test     = "StringEquals"
      variable = local.oidc_aud
      values   = ["sts.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "this" {
  name               = "${var.cluster_name}-loki"
  assume_role_policy = data.aws_iam_policy_document.assume_role.json
  tags               = var.tags
}

# The permissions Loki documents for S3, on this bucket only.
data "aws_iam_policy_document" "this" {
  statement {
    sid       = "ListBucket"
    effect    = "Allow"
    actions   = ["s3:ListBucket"]
    resources = [aws_s3_bucket.this.arn]
  }

  statement {
    sid    = "ReadWriteObjects"
    effect = "Allow"
    actions = [
      "s3:GetObject",
      "s3:PutObject",
      "s3:DeleteObject",
    ]
    resources = ["${aws_s3_bucket.this.arn}/*"]
  }
}

resource "aws_iam_role_policy" "this" {
  name   = "loki-s3"
  role   = aws_iam_role.this.id
  policy = data.aws_iam_policy_document.this.json
}
