variable "aws_region" {
  description = "Region for the provider; Route 53 itself is global"
  type        = string
  default     = "us-east-1"
}

variable "domain_name" {
  description = "Domain registered at GoDaddy, delegated to this zone. Must match domain_name in terraform/envs/dev."
  type        = string
  default     = "luccao.online"
}
