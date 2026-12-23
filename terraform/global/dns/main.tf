# Public Route 53 hosted zone for var.domain_name (demo.luccao.online) -- the
# long-lived half of the shared-ALB setup. luccao.online itself stays wherever
# its DNS is today (GoDaddy); only the demo. subdomain is handed to Route 53,
# with 4 NS records named "demo" at GoDaddy pointing at this zone's
# nameservers (output name_servers). The rest of the domain (website, email)
# is untouched.
#
# Apply this once, before terraform/envs/dev. The cluster project only reads
# the zone (data "aws_route53_zone" in terraform/envs/dev/dns.tf) and creates
# records in it: the certificate's validation record via Terraform, and one
# record per service via external-dns.
#
# Every new zone gets new nameservers, so recreating it would mean updating
# the NS records at GoDaddy again. prevent_destroy stops that by accident.

resource "aws_route53_zone" "this" {
  name    = var.domain_name
  comment = "eks-gitops-observability services (managed by terraform/global/dns)"

  lifecycle {
    prevent_destroy = false
  }
}
