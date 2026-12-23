data "aws_partition" "current" {}

locals {
  oidc_sub = "${replace(var.oidc_provider_url, "https://", "")}:sub"
  oidc_aud = "${replace(var.oidc_provider_url, "https://", "")}:aud"
}

# --------------------------------------------------------------------------
# IRSA role for external-dns. Only its ServiceAccount, in its namespace, can
# assume it, and only with the sts.amazonaws.com audience.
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
  name               = "${var.cluster_name}-external-dns"
  assume_role_policy = data.aws_iam_policy_document.assume_role.json
  tags               = var.tags
}

# The permissions external-dns documents for the AWS provider, with record
# changes limited to the hosted zones it manages instead of every zone.
data "aws_iam_policy_document" "this" {
  statement {
    sid       = "ChangeRecordsInManagedZones"
    effect    = "Allow"
    actions   = ["route53:ChangeResourceRecordSets"]
    resources = [for id in var.hosted_zone_ids : "arn:${data.aws_partition.current.partition}:route53:::hostedzone/${id}"]
  }

  statement {
    sid    = "ListZonesAndRecords"
    effect = "Allow"
    actions = [
      "route53:ListHostedZones",
      "route53:ListResourceRecordSets",
      "route53:ListTagsForResources",
    ]
    resources = ["*"]
  }
}

resource "aws_iam_role_policy" "this" {
  name   = "external-dns"
  role   = aws_iam_role.this.id
  policy = data.aws_iam_policy_document.this.json
}
