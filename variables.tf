# ---------------------------------------------------------------
# Required
# ---------------------------------------------------------------

variable "ssh_key_ids" {
  type        = list(string)
  description = "DigitalOcean SSH key IDs (or fingerprints) to install on the droplet. At least one is required so cloud-init / operator access works."
  validation {
    condition     = length(var.ssh_key_ids) > 0
    error_message = "ssh_key_ids must contain at least one key."
  }
}

# ---------------------------------------------------------------
# Naming + placement
# ---------------------------------------------------------------

variable "environment" {
  type        = string
  description = "Environment label used in the droplet name and tags (e.g. 'dev', 'prod')."
  default     = "dev"
}

variable "region" {
  type        = string
  description = "DigitalOcean region slug."
  default     = "lon1"
}

variable "droplet_size" {
  type        = string
  description = "DigitalOcean droplet size slug. Flo benefits from multiple vCPUs (one shard per CPU)."
  default     = "s-2vcpu-4gb"
}

variable "image" {
  type        = string
  description = "Base image slug. Tested on Ubuntu 24.04 LTS; older Debian/Ubuntu releases may work but are unsupported."
  default     = "ubuntu-24-04-x64"
}

variable "tags" {
  type        = list(string)
  description = "Extra droplet tags. The module always adds 'flo' and 'flo-<environment>'."
  default     = []
}

variable "project_id" {
  type        = string
  description = "Optional DigitalOcean project ID to attach the droplet to. Empty disables attachment."
  default     = ""
}

# ---------------------------------------------------------------
# Droplet features
# ---------------------------------------------------------------

variable "enable_backups" {
  type        = bool
  description = "Enable weekly droplet backups."
  default     = false
}

variable "enable_monitoring" {
  type        = bool
  description = "Enable DigitalOcean monitoring agent."
  default     = true
}

variable "enable_ipv6" {
  type        = bool
  description = "Enable IPv6 on the droplet."
  default     = true
}

# ---------------------------------------------------------------
# Firewall
# ---------------------------------------------------------------

variable "create_firewall" {
  type        = bool
  description = "Create a DigitalOcean firewall in front of the droplet. Disable if you manage firewalls externally."
  default     = true
}

variable "ssh_allowed_cidrs" {
  type        = list(string)
  description = "CIDR blocks allowed to reach SSH (port 22). Tighten in production."
  default     = ["0.0.0.0/0", "::/0"]
}

variable "api_allowed_cidrs" {
  type        = list(string)
  description = "CIDR blocks allowed to reach the Flo wire-protocol port (var.listen_port) and extra_inbound_tcp_ports. Empty opens nothing: clients reach the node over SSH until you name them. Naming CIDRs also needs bind_address = \"0.0.0.0\" and plaintext_clients_trusted_network = true."
  default     = []

  # Clients' keys cross the network unencrypted, and a cluster asks for none, so
  # the port doesn't open to everyone.
  validation {
    condition = alltrue([for c in var.api_allowed_cidrs : strcontains(c, "/") ?
      try(cidrhost(c, 0) != "" && tonumber(split("/", c)[1]) >= (strcontains(c, ":") ? 32 : 8), false) :
      can(cidrhost("${c}/32", 0))
    ])
    error_message = "api_allowed_cidrs takes addresses and CIDR blocks no wider than /8 (IPv4) or /32 (IPv6): nothing on this port is encrypted, clients' keys included."
  }
}

variable "metrics_allowed_cidrs" {
  type        = list(string)
  description = "CIDR blocks allowed to reach the Prometheus metrics endpoint (listen_port + 1). Required when expose_metrics = true."
  default     = []

  validation {
    condition = alltrue([for c in var.metrics_allowed_cidrs : strcontains(c, "/") ?
      try(cidrhost(c, 0) != "" && tonumber(split("/", c)[1]) >= (strcontains(c, ":") ? 32 : 8), false) :
      can(cidrhost("${c}/32", 0))
    ])
    error_message = "metrics_allowed_cidrs takes addresses and CIDR blocks no wider than /8 (IPv4) or /32 (IPv6): nothing on this port is encrypted, the scraper's key included."
  }
}

variable "expose_metrics" {
  type        = bool
  description = "Open the metrics port (listen_port + 1) on the firewall. Off by default. Binds metrics off loopback, so it also needs plaintext_clients_trusted_network = true."
  default     = false
}

variable "cluster_allowed_cidrs" {
  type        = list(string)
  description = "CIDR blocks allowed to reach the peer port (listen_port + 500). Only used when cluster_enabled = true. null (the default) allows the droplet's VPC, which members seeded with peer_endpoint reach each other over. List addresses to reach members outside it (seed those with peer_endpoint_public)."
  default     = null

  validation {
    condition     = var.cluster_allowed_cidrs == null || length(coalesce(var.cluster_allowed_cidrs, [])) > 0
    error_message = "cluster_allowed_cidrs = [] opens the peer port to nothing, so no member could reach this one. Leave it null for the droplet's VPC, or list the members' addresses."
  }
}

variable "vpc_uuid" {
  type        = string
  description = "VPC to place the droplet in. Empty uses the region's default VPC. Cluster members in one VPC reach each other privately."
  default     = ""
}

variable "extra_inbound_tcp_ports" {
  type        = list(number)
  description = "Additional TCP ports to open inbound (gated by api_allowed_cidrs)."
  default     = []
}

# ---------------------------------------------------------------
# Flo installation
# ---------------------------------------------------------------

variable "flo_version" {
  type        = string
  description = "Flo release tag whose .deb to install (e.g. 'v0.1.0-dev.25'; this module needs that or later, as an earlier one asks clients for no key); its sha256 is checked. Empty means the newest release, prereleases included. Pin in production for reproducibility."
  default     = ""
}

# ---------------------------------------------------------------
# Flo runtime config (rendered into /etc/flo/flo.toml)
# ---------------------------------------------------------------

variable "listen_port" {
  type        = number
  description = "Port for the Flo wire protocol. Metrics auto-binds to listen_port + 1."
  default     = 9000
}

variable "bind_address" {
  type        = string
  description = "IPv4 address Flo binds the wire-protocol listener to, and the peer listener in a cluster. The default serves the droplet itself (reach it over SSH). Any address off loopback, such as \"0.0.0.0\", also needs plaintext_clients_trusted_network = true."
  default     = "127.0.0.1"
}

variable "shards" {
  type        = number
  description = "Number of shards (threads). 0 means auto-detect from CPU count."
  default     = 0
  validation {
    condition     = var.shards >= 0
    error_message = "shards must be 0 (auto) or positive."
  }
}

variable "durability" {
  type        = string
  description = "Storage durability mode. One of 'sync' (on disk before a write is acknowledged), 'async_flush' (flushed within a second)."
  default     = "async_flush"
  validation {
    condition     = contains(["sync", "async_flush"], var.durability)
    error_message = "durability must be sync or async_flush."
  }
}

variable "hot_buffer_capacity" {
  type        = number
  description = "Size of the in-memory hot ring buffer in bytes. 0 uses the Flo default."
  default     = 0
}

variable "log_level" {
  type        = string
  description = "Log level (debug, info, warn, error)."
  default     = "info"
}

variable "enable_metrics" {
  type        = bool
  description = "Enable the Prometheus metrics endpoint."
  default     = true
}

variable "plaintext_clients_trusted_network" {
  type        = bool
  description = "Declare that only trusted hosts can reach this node: writes [server] plaintext_clients = \"trusted-network\". Nothing is encrypted, clients' keys included, so Flo binds the wire port and metrics off loopback only with it. Needs Flo v0.1.0-dev.25 or later."
  default     = false
}

# ---------------------------------------------------------------
# Cluster (optional)
# ---------------------------------------------------------------

variable "cluster_enabled" {
  type        = bool
  description = "Make this droplet a cluster member. Requires cluster_secret, cluster_client_keys_unchecked = true, and either cluster_first_member = true or cluster_seeds."
  default     = false
}

variable "cluster_client_keys_unchecked" {
  type        = bool
  description = "Say that you know a cluster doesn't ask clients for a key yet: writes [cluster] client_keys = \"not-checked\". Whoever reaches a member's wire port can read and change every namespace. Required when cluster_enabled = true; a single node asks every client for a key and refuses this."
  default     = false
}

variable "cluster_first_member" {
  type        = bool
  description = "This droplet starts the cluster: it leads a group of one until the others join it. Exactly one member of a new cluster sets this; it takes no cluster_seeds."
  default     = false
}

variable "cluster_node_id" {
  type        = number
  description = "This node's id within the cluster (1, 2, 3, ...). 0 derives one from hostname and port, which collides on cloned images; set it explicitly on members."
  default     = 0
  validation {
    condition     = var.cluster_node_id >= 0
    error_message = "cluster_node_id must be >= 0."
  }
}

variable "cluster_seeds" {
  type        = list(string)
  description = "Peer endpoints of members to join ('host:port', the member's listen_port + 500 — the module's peer_endpoint output). Required when cluster_enabled = true unless cluster_first_member = true."
  default     = []
}

variable "cluster_secret" {
  type        = string
  description = "Shared secret every node of the cluster proves at the peer handshake; a node refuses to start its Raft listener without one. Make it once with `flo server secret` (Flo accepts no other form) and use the same value on every node. Required when cluster_enabled = true."
  default     = ""
  sensitive   = true

  validation {
    condition     = var.cluster_secret == "" || can(regex("^flo-secret-[0-9a-f]{64}$", var.cluster_secret))
    error_message = "cluster_secret must be what `flo server secret` prints (flo-secret- then 64 lowercase hex characters); Flo refuses any other form."
  }
}

# ---------------------------------------------------------------
# Persistent storage (optional block-storage volume for /var/lib/flo)
# ---------------------------------------------------------------

variable "volume_size" {
  type        = number
  description = "Size in GB of a DigitalOcean block-storage volume to provision and mount at /var/lib/flo, where Flo keeps its data. 0 (default) keeps Flo's data on the droplet's root disk; any positive value provisions a volume that survives droplet replacement."
  default     = 0
  validation {
    condition     = var.volume_size >= 0 && var.volume_size <= 16384
    error_message = "volume_size must be between 0 and 16384 GB (DigitalOcean's max volume size)."
  }
}

variable "volume_name" {
  type        = string
  description = "Name of the DigitalOcean volume. Must be lowercase alphanumeric or hyphen, 1-64 chars. Empty (default) auto-derives from the droplet name. Only used when volume_size > 0."
  default     = ""
  validation {
    condition     = var.volume_name == "" || can(regex("^[a-z0-9][a-z0-9-]{0,63}$", var.volume_name))
    error_message = "volume_name must be empty or 1-64 lowercase alphanumeric / hyphen chars starting with a letter or digit."
  }
}

variable "volume_filesystem_type" {
  type        = string
  description = "Filesystem to format a freshly-created volume with. One of 'ext4' or 'xfs'. Existing filesystems on a re-attached volume are detected and never reformatted."
  default     = "ext4"
  validation {
    condition     = contains(["ext4", "xfs"], var.volume_filesystem_type)
    error_message = "volume_filesystem_type must be one of: ext4, xfs."
  }
}
