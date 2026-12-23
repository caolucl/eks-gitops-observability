output "zone_id" {
  description = "Hosted zone ID"
  value       = aws_route53_zone.this.zone_id
}

output "name_servers" {
  description = "Enter these 4 at GoDaddy: My Products -> domain -> DNS -> Nameservers -> Change -> I'll use my own nameservers"
  value       = aws_route53_zone.this.name_servers
}

output "check_delegation" {
  description = "Run until it prints the same 4 nameservers as name_servers"
  value       = "dig +short NS ${var.domain_name} @8.8.8.8 | sort"
}
