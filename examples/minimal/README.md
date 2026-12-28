# Example: minimal Flo node

Single droplet with the module defaults: the firewall opens only SSH, and Flo
listens on loopback. Reach it over SSH.

```bash
export TF_VAR_do_token=...
export TF_VAR_ssh_key_name=my-key
terraform init
terraform apply
```

Clients need a key. The first start leaves the first admin's on the droplet, a
few minutes after `terraform apply` returns, once Flo is installed. With the tunnel
open in another terminal (`$(terraform output -raw wire_ssh_tunnel)`), log the CLI
in with it, and delete the file:

```bash
$(terraform output -raw first_admin_key_command) | flo auth login &&
  ssh root@$(terraform output -raw ipv4_address) rm /var/lib/flo/admin.key
flo kv set hello world
```

To reach the wire port directly, set `bind_address = "0.0.0.0"`,
`api_allowed_cidrs` to the ranges your clients connect from, and
`plaintext_clients_trusted_network = true`. Nothing is encrypted, clients' keys
included, so name only hosts and networks you trust.
