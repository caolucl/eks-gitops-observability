# One shared ALB with HTTPS for every service, each on its own hostname under
# var.domain_name (demo-app., demo-app-02., argocd., grafana.). This file provides the
# AWS side:
#   - a wildcard ACM certificate, validated through the Route 53 zone. The
#     AWS Load Balancer Controller finds it by hostname (certificate
#     discovery), so no certificate ARN goes into Git.
#   - the IAM role external-dns uses to create the records
#     (argocd/apps/external-dns.yaml).
#
# var.domain_name is a subdomain (demo.luccao.online) with its own public
# Route 53 hosted zone, created once by terraform/global/dns (separate state,
# so destroying the cluster never deletes it) and delegated from luccao.online
# with 4 NS records at GoDaddy. Here the zone is only looked up. Apply
# terraform/global/dns and add the NS records first -- see its README.

data "aws_route53_zone" "this" {
  name         = var.domain_name
  private_zone = false
}

resource "aws_acm_certificate" "wildcard" {
  domain_name       = "*.${var.domain_name}"
  validation_method = "DNS"

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_route53_record" "wildcard_validation" {
  for_each = {
    for dvo in aws_acm_certificate.wildcard.domain_validation_options : dvo.domain_name => {
      name   = dvo.resource_record_name
      type   = dvo.resource_record_type
      record = dvo.resource_record_value
    }
  }

  zone_id         = data.aws_route53_zone.this.zone_id
  name            = each.value.name
  type            = each.value.type
  records         = [each.value.record]
  ttl             = 300
  allow_overwrite = true
}

# Waits until ACM has issued the certificate. The in-cluster releases depend
# on this (argocd.tf), so on destroy the ALB using it is gone before Terraform
# tries to delete the certificate.
resource "aws_acm_certificate_validation" "wildcard" {
  certificate_arn         = aws_acm_certificate.wildcard.arn
  validation_record_fqdns = [for r in aws_route53_record.wildcard_validation : r.fqdn]
}

module "external_dns" {
  source = "../../modules/external-dns"

  cluster_name      = var.cluster_name
  oidc_provider_arn = module.eks.oidc_provider_arn
  oidc_provider_url = module.eks.oidc_provider_url
  hosted_zone_ids   = [data.aws_route53_zone.this.zone_id]
}
