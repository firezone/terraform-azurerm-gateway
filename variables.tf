variable "resource_group_location" {
  description = "The location for the resource group"
  type        = string
}

variable "resource_group_name" {
  description = "The name of the resource group"
  type        = string
}

variable "source_image_reference" {
  description = "The source image reference for the instances"
  type = object({
    publisher = string
    offer     = string
    sku       = string
    version   = string
  })

  default = {
    publisher = "Canonical"
    offer     = "0001-com-ubuntu-server-jammy"
    sku       = "22_04-lts"
    version   = "latest"
  }
}

variable "instance_type" {
  description = "The instance type"
  type        = string
  default     = "Standard_B1ls"
}

variable "desired_capacity" {
  description = "The number of Gateway instances to deploy when using firezone_token (legacy). Defaults to 3. Must not be set when using firezone_tokens, where the number of instances is the length of the token list."
  type        = number
  default     = null
}

variable "admin_username" {
  description = "The admin username"
  type        = string
  default     = "firezone"
}

variable "admin_ssh_key" {
  description = "The admin SSH public key"
  type        = string
}

variable "firezone_token" {
  description = "A multi-owner Firezone token shared by all Gateway instances (legacy). New deployments should use firezone_tokens instead. Mutually exclusive with firezone_tokens and firezone_token_secret_ids."
  type        = string
  default     = null
  sensitive   = true
}

variable "firezone_tokens" {
  description = "A list of single-owner Firezone tokens, one per Gateway instance. Each token can only be used by one connected Gateway at a time. The number of Gateway instances deployed is the length of this list. Mutually exclusive with firezone_token and firezone_token_secret_ids."
  type        = list(string)
  default     = null
  sensitive   = true
}

variable "firezone_token_secret_ids" {
  description = "Versionless Key Vault secret IDs (https://<vault>.vault.azure.net/secrets/<name>) of single-owner Firezone tokens, one per Gateway instance. Each instance reads its token with firezone_token_secret_identity_id every time the Gateway starts, so the tokens never pass through Terraform. To rotate a token, update the secret and restart the Gateway. Mutually exclusive with firezone_token and firezone_tokens."
  type        = list(string)
  default     = null

  validation {
    condition     = var.firezone_token_secret_ids == null ? true : length(var.firezone_token_secret_ids) > 0
    error_message = "firezone_token_secret_ids must not be empty."
  }

  # The instances request their Key Vault access token for the Azure public
  # cloud, so only that cloud's vault hosts are accepted.
  validation {
    condition     = var.firezone_token_secret_ids == null ? true : alltrue([for id in var.firezone_token_secret_ids : can(regex("^https://[a-zA-Z][a-zA-Z0-9-]{1,22}[a-zA-Z0-9]\\.vault\\.azure\\.net/secrets/[a-zA-Z0-9-]{1,127}/?$", id))])
    error_message = "Each firezone_token_secret_ids entry must be a versionless Key Vault secret ID, such as https://example.vault.azure.net/secrets/gateway-token-0."
  }

  validation {
    condition     = var.firezone_token_secret_ids == null ? true : length(distinct([for id in var.firezone_token_secret_ids : lower(trimsuffix(id, "/"))])) == length(var.firezone_token_secret_ids)
    error_message = "firezone_token_secret_ids must not repeat a secret; each single-owner token can only be used by one instance."
  }
}

variable "firezone_token_secret_identity_id" {
  description = "Resource ID of the user-assigned managed identity that reads firezone_token_secret_ids. It must be in user_assigned_identity_ids and have the Key Vault Secrets User role on the secrets. Required with firezone_token_secret_ids."
  type        = string
  default     = null

  validation {
    condition     = var.firezone_token_secret_identity_id == null ? true : can(regex("(?i)^/subscriptions/[0-9a-f-]{36}/resourcegroups/[-\\w.()]+/providers/microsoft\\.managedidentity/userassignedidentities/[-\\w]+$", var.firezone_token_secret_identity_id))
    error_message = "firezone_token_secret_identity_id must be the resource ID of a user-assigned managed identity."
  }
}

variable "firezone_version" {
  description = "The Gateway version to install from the Firezone APT repository, or \"latest\". Changing it replaces the instances."
  type        = string
  default     = "latest"

  validation {
    condition     = var.firezone_version == "latest" || can(regex("^[0-9]+\\.[0-9]+\\.[0-9]+$", var.firezone_version))
    error_message = "firezone_version must be \"latest\" or a version such as \"1.6.5\"."
  }
}

variable "firezone_apt_distribution" {
  description = "The Firezone APT repository distribution to install the Gateway from: \"stable\" for released versions, or \"preview\" for builds that are not released yet. Changing it replaces the scale sets."
  type        = string
  nullable    = false
  default     = "stable"

  validation {
    condition     = contains(["stable", "preview"], var.firezone_apt_distribution)
    error_message = "firezone_apt_distribution must be \"stable\" or \"preview\"."
  }
}

variable "firezone_api_url" {
  description = "The Firezone API URL"
  type        = string
  default     = "wss://api.firezone.dev"
}

variable "private_subnet" {
  description = "The private subnet ID"
  type        = string
}

variable "public_ipv6_prefix" {
  description = "The public IPv6 prefix to use"
  type        = string
  default     = null
}

variable "network_security_group_id" {
  description = "The network security group id to attach to the instances"
  type        = string
}

variable "extra_tags" {
  description = "Extra tags to attach to the instances"
  type        = map(string)
  default     = { "Name" = "firezone-gateway-instance" }
}

variable "platform_fault_domain_count" {
  description = "The number of fault domains to spread instances across. The default of 1 lets Azure spread them as widely as it can, which works in every region; some regions offer only 2 fault domains. Changing it replaces the scale sets."
  type        = number
  default     = 1

  validation {
    condition     = contains([1, 2, 3], var.platform_fault_domain_count)
    error_message = "platform_fault_domain_count must be 1, 2 or 3."
  }
}

################################################################################
## Observability
################################################################################

variable "log_level" {
  description = "Sets RUST_LOG environment variable which applications should use to configure Rust Logger. Default: 'info'."
  nullable    = false
  type        = string
  default     = "info"
}

variable "log_format" {
  description = "Sets FIREZONE_LOG_FORMAT environment variable which applications should use to configure Rust Logger format. Default: 'human'."
  nullable    = false
  type        = string
  default     = "human"

  validation {
    condition     = contains(["human", "json"], var.log_format)
    error_message = "log_format must be either 'human' or 'json'."
  }
}

variable "observability_enable_flow_logs" {
  type     = bool
  nullable = false
  default  = false

  description = "Sets FIREZONE_FLOW_LOGS=true for the Gateway when enabled. Default: false."
}

variable "swap_size_gb" {
  description = "Size of the swap file in GB, or 0 for no swap. Changing it replaces the scale sets."
  type        = number
  nullable    = false
  default     = 0

  validation {
    condition     = var.swap_size_gb >= 0 && floor(var.swap_size_gb) == var.swap_size_gb
    error_message = "swap_size_gb must be a whole number of 0 or more."
  }
}

variable "additional_startup_commands" {
  description = "Additional shell commands to run on each instance after the Gateway starts. Each list item is run in order. Changing it replaces the scale sets."
  type        = list(string)
  nullable    = false
  default     = []

  validation {
    condition     = alltrue([for command in var.additional_startup_commands : trimspace(command) != ""])
    error_message = "additional_startup_commands cannot contain empty commands."
  }
}

variable "auto_upgrade_schedule" {
  description = "When to upgrade the Gateway package from the Firezone APT repository in place, as a systemd OnCalendar expression such as \"minutely\", \"hourly\" or \"*-*-* 03:00:00\". Requires firezone_version = \"latest\". The Gateway is not upgraded in place when this is null. Changing it replaces the scale sets."
  type        = string
  default     = null

  validation {
    condition     = var.auto_upgrade_schedule == null ? true : can(regex("^[^\\n'\"]+$", var.auto_upgrade_schedule))
    error_message = "auto_upgrade_schedule must be a single-line systemd OnCalendar expression without quotes."
  }
}

variable "enable_entra_ssh_login" {
  description = "Install the AADSSHLoginForLinux extension so users can sign in to the instances over SSH with Microsoft Entra ID. Grant them the Virtual Machine Administrator Login or Virtual Machine User Login role on the resource group: the instances of a scale set in flexible orchestration mode are not inside the scale set's scope."
  type        = bool
  nullable    = false
  default     = false
}

variable "user_assigned_identity_ids" {
  description = "IDs of user-assigned managed identities to attach to the instances."
  type        = list(string)
  nullable    = false
  default     = []
}

variable "boot_diagnostics_storage_uri" {
  description = "URI of the storage account for boot diagnostics. Boot diagnostics are off when this is null."
  type        = string
  default     = null
}

variable "extensions" {
  description = "Additional VM extensions to install on each instance after the Gateway is installed, such as the Azure Monitor agent. settings and protected_settings are JSON strings. protected_settings are stored in the Terraform state."
  type = list(object({
    name                               = string
    publisher                          = string
    type                               = string
    type_handler_version               = string
    auto_upgrade_minor_version_enabled = optional(bool, true)
    settings                           = optional(string)
    protected_settings                 = optional(string)
  }))
  nullable = false
  default  = []
}

variable "enable_public_ipv4" {
  description = "Give each instance a public IPv4 address. Use this when the subnet has no other route to the internet, such as a NAT gateway."
  type        = bool
  nullable    = false
  default     = false
}

variable "public_ipv4_prefix" {
  description = "ID of a public IPv4 prefix to take the instances' addresses from when enable_public_ipv4 is true. Azure assigns addresses outside any prefix when this is null."
  type        = string
  default     = null
}

variable "firezone_no_telemetry" {
  description = "Sets FIREZONE_NO_TELEMETRY=true, which turns off the Gateway's crash reporting."
  nullable    = false
  type        = bool
  default     = false
}

variable "rust_backtrace" {
  description = "Sets RUST_BACKTRACE for the Gateway process: \"0\", \"1\" or \"full\". Unset by default."
  type        = string
  default     = null

  validation {
    condition     = var.rust_backtrace == null ? true : contains(["0", "1", "full"], var.rust_backtrace)
    error_message = "rust_backtrace must be \"0\", \"1\" or \"full\"."
  }
}

variable "encryption_at_host_enabled" {
  description = "Encrypt the instances' temporary disks and caches on the host. The subscription must have the EncryptionAtHost feature registered."
  nullable    = false
  type        = bool
  default     = false
}

variable "os_disk_storage_account_type" {
  description = "The storage account type of the instances' OS disks, such as Premium_LRS or StandardSSD_LRS."
  nullable    = false
  type        = string
  default     = "Premium_LRS"
}

variable "accelerated_networking_enabled" {
  description = "Turn on accelerated networking for the instances' network interfaces. The instance_type must support it."
  nullable    = false
  type        = bool
  default     = false
}
