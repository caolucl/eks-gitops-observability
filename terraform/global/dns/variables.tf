variable "aws_region" {
  description = "Region for the provider; Route 53 itself is global"
  type        = string
  default     = "us-east-1"
}

variable "domain_name" {
  description = "Subdomain this zone serves, delegated from luccao.online with NS records at GoDaddy. Must match domain_name in terraform/envs/dev."
  type        = string
  default     = "demo.luccao.online"
}
