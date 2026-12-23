# Public Route 53 hosted zone for var.domain_name -- the long-lived half of
# the shared-ALB setup. The domain stays registered at GoDaddy; GoDaddy's
# nameservers point here (output name_servers), and Route 53 answers for it.
#
# Apply this once, before terraform/envs/dev. The cluster project only reads
# the zone (data "aws_route53_zone" in terraform/envs/dev/dns.tf) and creates
# records in it: the certificate's validation record via Terraform, and one
# record per service via external-dns.
#
# Every new zone gets new nameservers, so recreating it would mean updating
# GoDaddy again. prevent_destroy stops that by accident; remove it only if
# you really mean to give up the domain's DNS here.

resource "aws_route53_zone" "this" {
  name    = var.domain_name
  comment = "eks-gitops-observability services (managed by terraform/global/dns)"

  lifecycle {
    prevent_destroy = true
  }
}
