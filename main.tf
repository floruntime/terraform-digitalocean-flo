# ---------------------------------------------------------------
# terraform-digitalocean-flo
#
# Provisions a single DigitalOcean droplet running the Flo server.
# Cloud-init installs Flo from the release's .deb and writes a
# flo.toml shaped by this module's inputs.
#
# Cluster mode (var.cluster_enabled = true) makes this node a member:
# the first member (cluster_first_member = true) starts the cluster,
# the others join it through cluster_seeds (its peer endpoint). To
# stand up a multi-node cluster, instantiate this module N times with
# distinct cluster_node_id values and one shared cluster_secret.
# ---------------------------------------------------------------

locals {
  name = "flo-${var.environment}${var.cluster_enabled ? "-${var.cluster_node_id}" : ""}"

  # Derived ports (Flo convention):
  #   metrics = listen_port + 1
  #   peer    = listen_port + 500
  metrics_port = var.listen_port + 1
  raft_port    = var.listen_port + 500

  # The peer port's sources: the droplet's VPC unless the operator lists others.
  cluster_cidrs = var.cluster_allowed_cidrs != null ? var.cluster_allowed_cidrs : [one(data.digitalocean_vpc.this[*].ip_range)]

  # As Flo judges it: 127.0.0.0/8 or "localhost". It binds no IPv6 address.
  bind_on_loopback = startswith(var.bind_address, "127.") || var.bind_address == "localhost"

  # Persistent volume wiring.
  volume_enabled = var.volume_size > 0
  volume_name    = var.volume_name != "" ? var.volume_name : "${local.name}-data"

  # DigitalOcean exposes attached volumes at this stable udev path.
  # The suffix is the volume name with non-alnum chars stripped to '_'.
  # See https://docs.digitalocean.com/products/volumes/how-to/mount/
  volume_device_path = local.volume_enabled ? "/dev/disk/by-id/scsi-0DO_Volume_${replace(local.volume_name, "-", "")}" : ""

  # The user_data script is rendered with module inputs. Cloud-init
  # is at-most-once: changing user_data does NOT re-run on existing
  # droplets, so changes here only take effect on a fresh apply.
  user_data = templatefile("${path.module}/templates/user_data.sh.tftpl", {
    flo_version            = var.flo_version
    flotoml                = local.flotoml
    volume_enabled         = local.volume_enabled
    volume_device_path     = local.volume_device_path
    volume_filesystem_type = var.volume_filesystem_type
  })

  flotoml = templatefile("${path.module}/templates/flo.toml.tftpl", {
    listen_port                       = var.listen_port
    bind_address                      = var.bind_address
    shards                            = var.shards
    durability                        = var.durability
    hot_buffer_capacity               = var.hot_buffer_capacity
    log_level                         = var.log_level
    enable_metrics                    = var.enable_metrics
    expose_metrics                    = var.expose_metrics
    plaintext_clients_trusted_network = var.plaintext_clients_trusted_network
    cluster_enabled                   = var.cluster_enabled
    cluster_client_keys_unchecked     = var.cluster_client_keys_unchecked
    cluster_first_member              = var.cluster_first_member
    cluster_node_id                   = var.cluster_node_id
    cluster_seeds                     = var.cluster_seeds
    cluster_secret                    = var.cluster_secret
  })
}

resource "digitalocean_volume" "this" {
  count = local.volume_enabled ? 1 : 0

  name                    = local.volume_name
  region                  = var.region
  size                    = var.volume_size
  initial_filesystem_type = var.volume_filesystem_type
  description             = "Persistent data volume for ${local.name}"

  # Stateful data: Terraform must refuse to destroy this resource.
  # Operators who genuinely want to delete a volume must remove it
  # from state (or set this to false locally) and apply explicitly.
  lifecycle {
    prevent_destroy = true
  }
}

resource "digitalocean_droplet" "this" {
  # What a cluster member needs, checked together: these rules span
  # several inputs, which a variable's own validation cannot see.
  lifecycle {
    precondition {
      condition     = !var.cluster_enabled || length(var.cluster_secret) > 0
      error_message = "cluster_secret is required when cluster_enabled = true."
    }
    precondition {
      condition     = !var.cluster_enabled || var.cluster_first_member || length(var.cluster_seeds) > 0
      error_message = "A cluster member either starts the cluster (cluster_first_member = true) or joins it (cluster_seeds); with cluster_enabled = true set one of them."
    }
    precondition {
      condition     = !var.cluster_first_member || length(var.cluster_seeds) == 0
      error_message = "cluster_first_member starts the cluster and takes no cluster_seeds; joining members list the first member's peer_endpoint instead."
    }
    precondition {
      condition     = !var.cluster_enabled || var.cluster_client_keys_unchecked
      error_message = "A cluster doesn't ask clients for a key yet: whoever reaches a member's wire port can read and change every namespace. Flo starts a member only when told that you know, so set cluster_client_keys_unchecked = true if only hosts you trust that much can reach it."
    }
    precondition {
      condition     = var.cluster_enabled || !var.cluster_client_keys_unchecked
      error_message = "cluster_client_keys_unchecked is for a cluster member. A single node asks every client for a key; remove it, or set cluster_enabled = true."
    }
    precondition {
      condition     = local.bind_on_loopback || var.plaintext_clients_trusted_network
      error_message = "Nothing clients send is encrypted, their keys included, so Flo refuses to start with its wire port off loopback unless the network is declared trusted. Keep bind_address on 127.0.0.1, or set plaintext_clients_trusted_network = true if only trusted hosts can reach it."
    }
    precondition {
      condition     = !(var.enable_metrics && var.expose_metrics) || var.plaintext_clients_trusted_network
      error_message = "expose_metrics binds metrics off loopback, and Flo refuses to start so unless the network is declared trusted: set plaintext_clients_trusted_network = true if only trusted hosts can reach it."
    }
    precondition {
      condition     = !(var.create_firewall && var.enable_metrics && var.expose_metrics) || length(var.metrics_allowed_cidrs) > 0
      error_message = "expose_metrics = true needs the ranges that may scrape, in metrics_allowed_cidrs."
    }
    precondition {
      condition     = !local.bind_on_loopback || length(var.api_allowed_cidrs) == 0
      error_message = "api_allowed_cidrs opens the wire port on the firewall, but Flo listens on loopback: set bind_address = \"0.0.0.0\" and plaintext_clients_trusted_network = true, or leave api_allowed_cidrs empty."
    }
    precondition {
      condition     = !local.bind_on_loopback || !var.cluster_enabled
      error_message = "A cluster member on loopback can't be reached by the others: set bind_address = \"0.0.0.0\" and plaintext_clients_trusted_network = true."
    }
    precondition {
      condition     = !var.cluster_enabled || var.shards <= 1
      error_message = "A cluster replicates one shard for now; set shards = 1 (or 0, which resolves to 1) on every member."
    }
  }

  name     = local.name
  image    = var.image
  region   = var.region
  size     = var.droplet_size
  ssh_keys = var.ssh_key_ids

  monitoring = var.enable_monitoring
  backups    = var.enable_backups
  ipv6       = var.enable_ipv6
  vpc_uuid   = var.vpc_uuid != "" ? var.vpc_uuid : null

  # Attaching at create time guarantees the device is present when
  # cloud-init runs. The mount step in user_data still waits for the
  # udev symlink to settle as a belt-and-braces safety net.
  volume_ids = local.volume_enabled ? [digitalocean_volume.this[0].id] : []

  user_data = local.user_data

  tags = concat(["flo", "flo-${var.environment}"], var.tags)
}

# The VPC the droplet landed in, for the peer port's default source range.
data "digitalocean_vpc" "this" {
  # Read only when the peer rule needs it, so a single node makes no extra
  # API call.
  count = var.cluster_enabled && var.create_firewall && var.cluster_allowed_cidrs == null ? 1 : 0

  id = digitalocean_droplet.this.vpc_uuid
}

resource "digitalocean_firewall" "this" {
  count = var.create_firewall ? 1 : 0

  name        = "${local.name}-fw"
  droplet_ids = [digitalocean_droplet.this.id]

  # SSH
  inbound_rule {
    protocol         = "tcp"
    port_range       = "22"
    source_addresses = var.ssh_allowed_cidrs
  }

  # A rule needs at least one source, so an empty CIDR list means no rule.

  # Flo wire protocol
  dynamic "inbound_rule" {
    for_each = length(var.api_allowed_cidrs) > 0 ? [var.listen_port] : []
    content {
      protocol         = "tcp"
      port_range       = tostring(inbound_rule.value)
      source_addresses = var.api_allowed_cidrs
    }
  }

  # Prometheus metrics endpoint (only opened when explicitly enabled)
  dynamic "inbound_rule" {
    for_each = var.enable_metrics && var.expose_metrics && length(var.metrics_allowed_cidrs) > 0 ? [local.metrics_port] : []
    content {
      protocol         = "tcp"
      port_range       = tostring(inbound_rule.value)
      source_addresses = var.metrics_allowed_cidrs
    }
  }

  # Peer traffic between members: the VPC by default. Every peer proves
  # the cluster secret either way; this keeps the port off the internet too.
  dynamic "inbound_rule" {
    for_each = var.cluster_enabled ? [local.raft_port] : []
    content {
      protocol         = "tcp"
      port_range       = tostring(inbound_rule.value)
      source_addresses = local.cluster_cidrs
    }
  }

  # Extra ports the operator wants reachable.
  dynamic "inbound_rule" {
    for_each = length(var.api_allowed_cidrs) > 0 ? var.extra_inbound_tcp_ports : []
    content {
      protocol         = "tcp"
      port_range       = tostring(inbound_rule.value)
      source_addresses = var.api_allowed_cidrs
    }
  }

  outbound_rule {
    protocol              = "tcp"
    port_range            = "1-65535"
    destination_addresses = ["0.0.0.0/0", "::/0"]
  }
  outbound_rule {
    protocol              = "udp"
    port_range            = "1-65535"
    destination_addresses = ["0.0.0.0/0", "::/0"]
  }
  outbound_rule {
    protocol              = "icmp"
    destination_addresses = ["0.0.0.0/0", "::/0"]
  }
}

resource "digitalocean_project_resources" "this" {
  count   = var.project_id != "" ? 1 : 0
  project = var.project_id
  resources = concat(
    [digitalocean_droplet.this.urn],
    local.volume_enabled ? [digitalocean_volume.this[0].urn] : [],
  )
}
