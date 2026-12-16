# Firezone Gateway module for Azure

Deploys one or more [Firezone](https://www.firezone.dev) Gateways as
orchestrated virtual machine scale sets in an existing VNet. Each instance
installs the `firezone-gateway` package from the Firezone APT repository on
first boot and registers itself with your Firezone account.

## Prerequisites

- A Firezone account with a Site to deploy Gateways into. Generate deploy
  tokens from the admin portal under **Sites → \<site\> → Deploy Gateway**.
- An existing resource group and VNet with a subnet for the instances and
  egress to the internet (NAT Gateway or public IPs) so the Gateways can reach
  the Firezone API.
- A Debian-based image (Ubuntu LTS recommended, the default) — the install
  step uses `apt-get`.
- The `hashicorp/azurerm` provider 5.0 or later.

## Usage

```hcl
module "gateway" {
  source = "firezone/gateway/azurerm"

  # One single-owner token per Gateway instance; one instance is deployed
  # per token.
  firezone_tokens = var.firezone_tokens

  resource_group_location = azurerm_resource_group.firezone.location
  resource_group_name     = azurerm_resource_group.firezone.name

  private_subnet            = azurerm_subnet.private.id
  network_security_group_id = azurerm_network_security_group.firezone.id
  admin_ssh_key             = file("./id_rsa.pub")
}
```

See [examples/nat-gateway](./examples/nat-gateway) for a complete working
example including the VNet, subnets, NAT Gateway, and network security group.

### Legacy: multi-owner token

Multi-owner tokens are considered legacy and should only be used for existing
deployments. A single token is shared by every Gateway instance, and the
instance count is set with `desired_capacity`:

```hcl
module "gateway" {
  source = "firezone/gateway/azurerm"

  # A single multi-owner token shared by all Gateway instances (legacy).
  firezone_token   = var.firezone_token
  desired_capacity = 3

  resource_group_location = azurerm_resource_group.firezone.location
  resource_group_name     = azurerm_resource_group.firezone.name

  private_subnet            = azurerm_subnet.private.id
  network_security_group_id = azurerm_network_security_group.firezone.id
  admin_ssh_key             = file("./id_rsa.pub")
}
```

## Token modes

The module supports both Firezone token types. Set exactly one of these
variables:

| Mode | Variable | Behavior |
|------|----------|----------|
| Single-owner (default) | `firezone_tokens` | One token per instance; one single-instance scale set is deployed per token in the list. Each token can only be used by one connected Gateway at a time. |
| Single-owner from Key Vault | `firezone_token_secret_ids` | Like `firezone_tokens`, but each instance reads its token from Key Vault when the Gateway starts. See below. |
| Multi-owner (legacy) | `firezone_token` | A single token shared by every Gateway instance in one scale set; the instance count is set with `desired_capacity`. |

Single-owner tokens are the default way to deploy Gateways. Multi-owner tokens
are considered legacy and are supported for existing deployments only; new
deployments should use single-owner tokens.

With single-owner tokens, the number of Gateway instances is determined by the
length of the token list — to scale up, append tokens; to scale down, remove
tokens from the end. Do not set `desired_capacity` in this mode. Tokens are
assigned to scale sets by list position: `firezone_tokens[0]` goes to scale
set `0`, and so on. A single-owner token can be reused by a replacement
instance once the previous Gateway using it has disconnected from the portal.
When changing the list, replace tokens in place rather than removing entries
from the middle — removing a middle entry shifts every token after it to a
different scale set and forces those instances to be replaced.

### Tokens from Key Vault

With `firezone_token_secret_ids`, tokens never pass through Terraform, so
they stay out of its plans and state. Each instance reads its token from Key
Vault with a user-assigned managed identity every time the Gateway starts.
To rotate a token, update the secret and restart the Gateway
(`systemctl restart firezone-gateway`).

```hcl
module "gateway" {
  # ...
  user_assigned_identity_ids        = [azurerm_user_assigned_identity.gateway.id]
  firezone_token_secret_identity_id = azurerm_user_assigned_identity.gateway.id
  firezone_token_secret_ids = [
    "https://example.vault.azure.net/secrets/gateway-token-0",
    "https://example.vault.azure.net/secrets/gateway-token-1",
  ]
}
```

The identity needs the Key Vault Secrets User role on each secret. If the vault
has public network access disabled, the instances' network must resolve and
reach one of its private endpoints.

## High availability

Deploy at least 3 replicas for high availability. Gateways in the same Site
automatically load-balance and fail over. See the
[Gateway deployment docs](https://www.firezone.dev/kb/deploy/gateways) for
sizing and architecture recommendations.

## Upgrading and instance replacement

Set `firezone_version` to the Gateway version you want, for example `"1.6.5"`.
With the default `"latest"`, each instance installs the newest release at the
time it is created.

To upgrade, change `firezone_version` and run `terraform apply`. The token and
other settings are passed via the custom script extension, so changing
`firezone_version`, tokens, or logging settings **replaces the scale sets**.
This is safe for connectivity as long as other Gateways in the Site remain
online, but plan for it in production: Terraform may replace all scale sets in
parallel.

You can also upgrade a running instance in place with
`sudo apt-get update && sudo apt-get install --only-upgrade firezone-gateway`.

## Host setup

Besides the Gateway, each instance gets:

- APT settings that wait for package locks held by other agents and retry failed downloads.
- The `firezone-archive-keyring` package, which keeps the Firezone APT key current.
- Bounded logs: the journal is capped at 256 MB, and rsyslog files rotate at 100 MB, checked every five minutes.
- rsyslog, which the Azure Monitor Agent needs to collect syslog.
- An optional swap file, set with `swap_size_gb`.

## Telemetry

The module sets `OTEL_RESOURCE_ATTRIBUTES` to
`cloud.provider=azure,cloud.region=<region>`, so the Gateway's OpenTelemetry
metrics carry the cloud and region. The Gateway sends crash reports unless
`firezone_no_telemetry` is set.

## Inputs

| Name | Description | Type | Default | Required |
|------|-------------|------|---------|:--------:|
| `resource_group_location` | The location for the resource group. | `string` | n/a | yes |
| `resource_group_name` | The name of the resource group. | `string` | n/a | yes |
| `private_subnet` | The private subnet id. | `string` | n/a | yes |
| `network_security_group_id` | The network security group id to attach to the instances. | `string` | n/a | yes |
| `admin_ssh_key` | The admin SSH public key. | `string` | n/a | yes |
| `firezone_tokens` | A list of single-owner Firezone tokens, one per Gateway instance. One instance is deployed per token. Mutually exclusive with `firezone_token` and `firezone_token_secret_ids`. | `list(string)` | `null` | one of |
| `firezone_token_secret_ids` | Versionless Key Vault secret IDs of single-owner Firezone tokens, one per Gateway instance, read when the Gateway starts. Mutually exclusive with `firezone_token` and `firezone_tokens`. | `list(string)` | `null` | one of |
| `firezone_token_secret_identity_id` | ID of the user-assigned identity, also in `user_assigned_identity_ids`, that reads `firezone_token_secret_ids`. | `string` | `null` | with `firezone_token_secret_ids` |
| `firezone_token` | A multi-owner Firezone token shared by all Gateway instances (legacy). Mutually exclusive with `firezone_tokens` and `firezone_token_secret_ids`. | `string` | `null` | one of |
| `desired_capacity` | The number of Gateway instances to deploy when using `firezone_token` (legacy). Must not be set with single-owner tokens. | `number` | `3` | no |
| `admin_username` | The admin username. | `string` | `"firezone"` | no |
| `source_image_reference` | The source image reference for the instances. This module assumes a Debian-based image. | `object` | Ubuntu 22.04 LTS | no |
| `instance_type` | The instance type. Gateways are lightweight; see [sizing recommendations](https://www.firezone.dev/kb/deploy/gateways#sizing-recommendations). | `string` | `"Standard_B1ls"` | no |
| `firezone_version` | The Gateway version to install from the Firezone APT repository, or `"latest"`. Changing it replaces the instances. | `string` | `"latest"` | no |
| `firezone_apt_distribution` | The Firezone APT repository distribution: `"stable"` for released versions, or `"preview"` for builds that are not released yet. Changing it replaces the scale sets. | `string` | `"stable"` | no |
| `firezone_api_url` | The Firezone API URL. | `string` | `"wss://api.firezone.dev"` | no |
| `public_ipv6_prefix` | The public IPv6 prefix to use. | `string` | `null` | no |
| `platform_fault_domain_count` | The number of fault domains to spread instances across. The default of 1 lets Azure spread them as widely as it can, which works in every region; some regions offer only 2 fault domains. Changing it replaces the scale sets. | `number` | `1` | no |
| `log_level` | Sets `RUST_LOG` for the Gateway process. | `string` | `"info"` | no |
| `log_format` | Sets `FIREZONE_LOG_FORMAT`. Either `human` or `json`. | `string` | `"human"` | no |
| `observability_enable_flow_logs` | Sets `FIREZONE_FLOW_LOGS=true` for the Gateway. | `bool` | `false` | no |
| `firezone_no_telemetry` | Sets `FIREZONE_NO_TELEMETRY=true`, which turns off the Gateway's crash reporting. | `bool` | `false` | no |
| `rust_backtrace` | Sets `RUST_BACKTRACE` for the Gateway process: `"0"`, `"1"` or `"full"`. | `string` | `null` | no |
| `encryption_at_host_enabled` | Encrypts the instances' temporary disks and caches on the host. The subscription must have the `EncryptionAtHost` feature registered. | `bool` | `false` | no |
| `os_disk_storage_account_type` | The storage account type of the instances' OS disks, such as `Premium_LRS` or `StandardSSD_LRS`. | `string` | `"Premium_LRS"` | no |
| `accelerated_networking_enabled` | Turns on accelerated networking for the instances' network interfaces. The `instance_type` must support it. | `bool` | `false` | no |
| `swap_size_gb` | Size of the swap file in GB, or `0` for no swap. Changing it replaces the scale sets. | `number` | `0` | no |
| `additional_startup_commands` | Additional shell commands to run on each instance after the Gateway starts. Changing it replaces the scale sets. | `list(string)` | `[]` | no |
| `auto_upgrade_schedule` | When to upgrade the Gateway package from the Firezone APT repository in place, as a systemd `OnCalendar` expression such as `"minutely"` or `"*-*-* 03:00:00"`. Requires `firezone_version = "latest"`. No in-place upgrades when `null`. | `string` | `null` | no |
| `extensions` | Additional VM extensions to install after the Gateway, such as the Azure Monitor agent. `settings` and `protected_settings` are JSON strings. | `list(object)` | `[]` | no |
| `enable_public_ipv4` | Give each instance a public IPv4 address, for subnets with no other route to the internet. | `bool` | `false` | no |
| `public_ipv4_prefix` | ID of a public IPv4 prefix to take the addresses from when `enable_public_ipv4` is `true`. | `string` | `null` | no |
| `enable_entra_ssh_login` | Install the `AADSSHLoginForLinux` extension for SSH sign-in with Microsoft Entra ID. Grant the login role on the resource group, because flexible scale set instances are not inside the scale set's scope. | `bool` | `false` | no |
| `user_assigned_identity_ids` | IDs of user-assigned managed identities to attach to the instances. | `list(string)` | `[]` | no |
| `boot_diagnostics_storage_uri` | URI of the storage account for boot diagnostics. Off when `null`. | `string` | `null` | no |
| `extra_tags` | Extra tags for the instances. | `map(string)` | `{ "Name" = "firezone-gateway-instance" }` | no |

## Outputs

| Name | Description |
|------|-------------|
| `scale_set_ids` | The IDs of the Gateway scale sets, one per single-owner token, or one for `firezone_token`. |
| `scale_set_names` | The names of the Gateway scale sets, in the same order as `scale_set_ids`. |

## Examples

- [NAT Gateway](./examples/nat-gateway): Deploy one or more Firezone Gateways
  in a single Azure VNet configured with a NAT Gateway for egress. Read this
  if you're looking to deploy Firezone Gateways behind a single, shared static
  IP address on Azure.

## License

See [LICENSE](./LICENSE).
