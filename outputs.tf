output "droplet_id" {
  description = "DigitalOcean droplet ID."
  value       = digitalocean_droplet.this.id
}

output "droplet_name" {
  description = "Droplet name."
  value       = digitalocean_droplet.this.name
}

output "ipv4_address" {
  description = "Public IPv4 address of the droplet."
  value       = digitalocean_droplet.this.ipv4_address
}

output "ipv4_address_private" {
  description = "Private IPv4 address (VPC), if assigned."
  value       = digitalocean_droplet.this.ipv4_address_private
}

output "ipv6_address" {
  description = "Public IPv6 address of the droplet (empty if disabled)."
  value       = digitalocean_droplet.this.ipv6_address
}

output "urn" {
  description = "Droplet URN, useful when wiring further DigitalOcean resources."
  value       = digitalocean_droplet.this.urn
}

output "listen_endpoint" {
  description = "host:port to point Flo clients (and the `flo` CLI) at."
  value       = "${digitalocean_droplet.this.ipv4_address}:${var.listen_port}"
}

output "wire_ssh_tunnel" {
  description = "SSH command that forwards Flo's wire port to the same port on your machine, for a node your machine can't reach otherwise. Empty when bind_address is neither loopback nor 0.0.0.0."
  value       = local.bind_on_loopback || var.bind_address == "0.0.0.0" ? "ssh -N -L ${var.listen_port}:${local.bind_on_loopback ? var.bind_address : "127.0.0.1"}:${var.listen_port} root@${digitalocean_droplet.this.ipv4_address}" : ""
}

output "first_admin_key_command" {
  description = "SSH command that prints the first admin's key, which a single node leaves on the droplet at its first start. Save the key, then delete the file. Empty for a cluster member, whose clients need no key."
  value       = var.cluster_enabled ? "" : "ssh root@${digitalocean_droplet.this.ipv4_address} cat /var/lib/flo/admin.key"
}

output "metrics_endpoint" {
  description = "Prometheus metrics endpoint. Empty when enable_metrics = false."
  value       = var.enable_metrics ? "http://${digitalocean_droplet.this.ipv4_address}:${local.metrics_port}/metrics" : ""
}

output "peer_endpoint" {
  description = "host:port, on the droplet's private (VPC) address, that joining members in the same VPC list in their cluster_seeds (the peer port, listen_port + 500). Empty when cluster_enabled = false."
  value       = var.cluster_enabled ? "${digitalocean_droplet.this.ipv4_address_private}:${local.raft_port}" : ""
}

output "peer_endpoint_public" {
  description = "host:port on the public address, for members outside this VPC; they also need their addresses in cluster_allowed_cidrs. Empty when cluster_enabled = false."
  value       = var.cluster_enabled ? "${digitalocean_droplet.this.ipv4_address}:${local.raft_port}" : ""
}

output "raft_port" {
  description = "The peer port members talk over (listen_port + 500)."
  value       = local.raft_port
}

output "firewall_id" {
  description = "Firewall ID (empty when create_firewall = false)."
  value       = var.create_firewall ? digitalocean_firewall.this[0].id : ""
}

output "volume_id" {
  description = "DigitalOcean volume ID mounted at /var/lib/flo. Empty when volume_size = 0."
  value       = local.volume_enabled ? digitalocean_volume.this[0].id : ""
}

output "volume_name" {
  description = "DigitalOcean volume name. Empty when volume_size = 0."
  value       = local.volume_enabled ? digitalocean_volume.this[0].name : ""
}

output "volume_urn" {
  description = "DigitalOcean volume URN. Empty when volume_size = 0."
  value       = local.volume_enabled ? digitalocean_volume.this[0].urn : ""
}
