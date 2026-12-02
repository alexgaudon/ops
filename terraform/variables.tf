variable "cloudflare_api_token" {
  type = string
}

variable "tailscale_api_key" {
  type = string
}

variable "home_public_ipv4" {
  description = "Public IPv4 address of the home ingress, supplied via a local tfvars file."
  type        = string
  sensitive   = true
}
