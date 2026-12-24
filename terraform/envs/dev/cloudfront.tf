# CloudFront in front of Argo CD.
#
#   browser / argocd CLI --HTTPS--> CloudFront (argocd.demo.luccao.online)
#     --HTTPS + X-Origin-Verify header--> shared ALB (argocd-origin.demo.luccao.online)
#     --> argocd-server
#
# The hostnames and the header come from argocd-values.yaml, the same file
# Argo CD's Ingress is built from, so the two can't drift apart:
#   - global.domain                  -> CloudFront's alias (argocd.)
#   - server.ingress.hostname        -> the origin (argocd-origin.), whose
#                                       record external-dns creates
#   - the conditions.argocd-server   -> the header CloudFront adds; the ALB
#     annotation                        rule rejects requests without it
#
# Nothing is cached: Argo CD is an API and a live UI. CloudFront forwards
# every header, cookie and query string except Host, so the ALB sees the
# origin hostname and matches Argo CD's rule.
#
# The certificate is the wildcard from dns.tf. CloudFront only accepts ACM
# certificates from us-east-1, so this needs var.aws_region = "us-east-1".

locals {
  argocd_values = yamldecode(file("${path.module}/argocd-values.yaml"))

  argocd_public_host = local.argocd_values.global.domain
  argocd_origin_host = local.argocd_values.server.ingress.hostname

  argocd_origin_header = jsondecode(
    local.argocd_values.server.ingress.annotations["alb.ingress.kubernetes.io/conditions.argocd-server"]
  )[0].httpHeaderConfig
}

data "aws_cloudfront_cache_policy" "disabled" {
  name = "Managed-CachingDisabled"
}

data "aws_cloudfront_origin_request_policy" "all_viewer_except_host" {
  name = "Managed-AllViewerExceptHostHeader"
}

resource "aws_cloudfront_distribution" "argocd" {
  enabled         = true
  is_ipv6_enabled = true
  comment         = "Argo CD (${var.cluster_name})"
  aliases         = [local.argocd_public_host]
  # North America, Europe, Asia (incl. Vietnam), Middle East and Africa.
  price_class = "PriceClass_200"

  origin {
    origin_id   = "argocd-alb"
    domain_name = local.argocd_origin_host

    custom_origin_config {
      http_port              = 80
      https_port             = 443
      origin_protocol_policy = "https-only"
      origin_ssl_protocols   = ["TLSv1.2"]
      # The UI's live updates are long-lived requests. 60s is CloudFront's
      # maximum without a quota increase; the UI reconnects when one ends.
      origin_read_timeout = 60
    }

    custom_header {
      name  = local.argocd_origin_header.httpHeaderName
      value = local.argocd_origin_header.values[0]
    }
  }

  default_cache_behavior {
    target_origin_id         = "argocd-alb"
    viewer_protocol_policy   = "redirect-to-https"
    allowed_methods          = ["GET", "HEAD", "OPTIONS", "PUT", "POST", "PATCH", "DELETE"]
    cached_methods           = ["GET", "HEAD"]
    compress                 = true
    cache_policy_id          = data.aws_cloudfront_cache_policy.disabled.id
    origin_request_policy_id = data.aws_cloudfront_origin_request_policy.all_viewer_except_host.id
  }

  restrictions {
    geo_restriction {
      restriction_type = "none"
    }
  }

  viewer_certificate {
    acm_certificate_arn      = aws_acm_certificate_validation.wildcard.certificate_arn
    ssl_support_method       = "sni-only"
    minimum_protocol_version = "TLSv1.2_2021"
  }

  lifecycle {
    precondition {
      condition     = var.aws_region == "us-east-1"
      error_message = "CloudFront needs an ACM certificate from us-east-1, and the wildcard certificate is created in var.aws_region."
    }
    precondition {
      condition     = local.argocd_origin_host != local.argocd_public_host
      error_message = "server.ingress.hostname in argocd-values.yaml must differ from global.domain: global.domain points at CloudFront, the ingress hostname at the ALB."
    }
  }
}

# argocd.<domain> -> CloudFront. external-dns doesn't manage this name (no
# Ingress uses it any more); it creates argocd-origin.<domain> -> ALB.
# allow_overwrite: on a cluster built before CloudFront, an old record can
# still be there. See the README for the order to switch a running cluster.
resource "aws_route53_record" "argocd" {
  for_each = toset(["A", "AAAA"])

  zone_id         = data.aws_route53_zone.this.zone_id
  name            = local.argocd_public_host
  type            = each.key
  allow_overwrite = true

  alias {
    name                   = aws_cloudfront_distribution.argocd.domain_name
    zone_id                = aws_cloudfront_distribution.argocd.hosted_zone_id
    evaluate_target_health = false
  }
}
