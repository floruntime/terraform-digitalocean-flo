# Nothing is encrypted, keys included, so Flo refuses to start with the
# wire port or metrics off loopback unless the network is declared trusted.
# The plan refuses what wouldn't boot, or what nobody could reach.

mock_provider "digitalocean" {
  mock_resource "digitalocean_droplet" {
    defaults = {
      id                   = "1001"
      vpc_uuid             = "vpc-default"
      ipv4_address         = "203.0.113.10"
      ipv4_address_private = "10.110.0.5"
    }
  }
}

variables {
  ssh_key_ids = ["1"]
}

run "the_default_listens_on_loopback_and_declares_nothing" {
  command = apply

  assert {
    condition     = strcontains(local.flotoml, "[server]\nport = 9000\nbind = \"127.0.0.1\"\n") && !strcontains(local.flotoml, "plaintext_clients")
    error_message = "By default Flo should listen on loopback, with no declaration."
  }
  # Flo runs the dashboard only with --dev, and refuses to start with it set.
  assert {
    condition     = !strcontains(local.flotoml, "[dashboard]") && !strcontains(local.flotoml, "client_keys")
    error_message = "A single node's config should hold no [dashboard] and no client_keys."
  }
  assert {
    condition     = output.first_admin_key_command == "ssh root@203.0.113.10 cat /var/lib/flo/admin.key" && output.wire_ssh_tunnel == "ssh -N -L 9000:127.0.0.1:9000 root@203.0.113.10"
    error_message = "The outputs should say how to get the first key and reach the wire port."
  }
}

run "the_tunnel_goes_to_the_loopback_address_flo_binds" {
  command = apply

  variables {
    bind_address = "127.0.0.2"
  }

  assert {
    condition     = output.wire_ssh_tunnel == "ssh -N -L 9000:127.0.0.2:9000 root@203.0.113.10"
    error_message = "The tunnel should end at the address Flo listens on."
  }
}

run "off_loopback_without_the_declaration_is_refused" {
  command = plan

  variables {
    bind_address = "0.0.0.0"
  }

  expect_failures = [digitalocean_droplet.this]
}

run "exposed_metrics_without_the_declaration_are_refused" {
  command = plan

  variables {
    expose_metrics        = true
    metrics_allowed_cidrs = ["10.0.0.0/16"]
  }

  expect_failures = [digitalocean_droplet.this]
}

run "exposed_metrics_need_ranges" {
  command = plan

  variables {
    expose_metrics                    = true
    plaintext_clients_trusted_network = true
  }

  expect_failures = [digitalocean_droplet.this]
}

run "opening_the_wire_port_on_a_loopback_node_is_refused" {
  command = plan

  variables {
    api_allowed_cidrs = ["203.0.113.0/24"]
  }

  expect_failures = [digitalocean_droplet.this]
}

run "a_cluster_member_on_loopback_is_refused" {
  command = plan

  variables {
    cluster_enabled      = true
    cluster_first_member = true
    cluster_node_id      = 1
    cluster_secret       = "flo-secret-0000000000000000000000000000000000000000000000000000000000000000"
    # Listed so that the plan reads no VPC.
    cluster_allowed_cidrs         = ["10.0.0.0/16"]
    cluster_client_keys_unchecked = true
  }

  expect_failures = [digitalocean_droplet.this]
}

run "with_the_declaration_it_opens" {
  command = apply

  variables {
    bind_address                      = "0.0.0.0"
    plaintext_clients_trusted_network = true
    api_allowed_cidrs                 = ["203.0.113.0/24"]
  }

  assert {
    condition     = strcontains(local.flotoml, "bind = \"0.0.0.0\"") && strcontains(local.flotoml, "plaintext_clients = \"trusted-network\"")
    error_message = "The bind and the declaration should be written under [server]."
  }
}

run "unencrypted_ports_do_not_open_to_everyone" {
  command = plan

  variables {
    bind_address                      = "0.0.0.0"
    expose_metrics                    = true
    plaintext_clients_trusted_network = true
    api_allowed_cidrs                 = ["0.0.0.0/0"]
    metrics_allowed_cidrs             = ["10.0.0.0/16", "0.0.0.0/1"]
  }

  expect_failures = [var.api_allowed_cidrs, var.metrics_allowed_cidrs]
}

run "a_cluster_member_that_does_not_say_keys_are_unchecked_is_refused" {
  command = plan

  variables {
    bind_address                      = "0.0.0.0"
    plaintext_clients_trusted_network = true
    cluster_enabled                   = true
    cluster_first_member              = true
    cluster_node_id                   = 1
    cluster_secret                    = "flo-secret-0000000000000000000000000000000000000000000000000000000000000000"
    cluster_allowed_cidrs             = ["10.0.0.0/16"]
  }

  expect_failures = [digitalocean_droplet.this]
}

run "a_cluster_member_says_keys_are_unchecked" {
  command = apply

  variables {
    bind_address                      = "0.0.0.0"
    plaintext_clients_trusted_network = true
    cluster_enabled                   = true
    cluster_first_member              = true
    cluster_node_id                   = 1
    cluster_secret                    = "flo-secret-0000000000000000000000000000000000000000000000000000000000000000"
    cluster_allowed_cidrs             = ["10.0.0.0/16"]
    cluster_client_keys_unchecked     = true
  }

  assert {
    condition     = strcontains(split("[cluster]", local.flotoml)[1], "\nclient_keys = \"not-checked\"\n")
    error_message = "The setting should be written under [cluster]."
  }
  assert {
    condition     = output.first_admin_key_command == ""
    error_message = "A cluster member's clients need no key."
  }
}

run "a_single_node_does_not_take_the_cluster_setting" {
  command = plan

  variables {
    cluster_client_keys_unchecked = true
  }

  expect_failures = [digitalocean_droplet.this]
}
