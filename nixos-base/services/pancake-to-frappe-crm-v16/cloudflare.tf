terraform {
  required_providers {
    cloudflare = {
      source  = "cloudflare/cloudflare"
      version = "~> 5.0"
    }
  }
}

provider "cloudflare" {}

variable "zone_id" {
  type = string
}

variable "hostname" {
  type = string
}
}

variable "tunnel_id" {
  type = string
}

variable "webhook_allowed_ips" {
  type    = list(string)
  default = ["203.171.22.6"]
}

resource "cloudflare_dns_record" "pancake_webhook" {
  zone_id = var.zone_id
  name    = var.hostname
  type    = "CNAME"
  content = "${var.tunnel_id}.cfargotunnel.com"
  ttl     = 1
  proxied = true
}

resource "cloudflare_ruleset" "pancake_webhook_ip_allowlist" {
  zone_id     = var.zone_id
  name        = "Pancake webhook IP allowlist"
  description = "Block webhook requests not sent from configured Pancake IP addresses."
  kind        = "zone"
  phase       = "http_request_firewall_custom"

  rules = [{
    action      = "block"
    description = "Block non-allowlisted webhook sources."
    enabled     = true
    expression  = "http.host eq \"${var.hostname}\" and not ip.src in {${join(" ", var.webhook_allowed_ips)}}"
    ref         = "pancake_webhook_ip_allowlist"
  }]
}
