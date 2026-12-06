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
  description = "A multi-owner Firezone token shared by all Gateway instances (legacy). New deployments should use firezone_tokens instead. Mutually exclusive with firezone_tokens."
  type        = string
  default     = null
  sensitive   = true
}

variable "firezone_tokens" {
  description = "A list of single-owner Firezone tokens, one per Gateway instance. Each token can only be used by one connected Gateway at a time. The number of Gateway instances deployed is the length of this list. Mutually exclusive with firezone_token."
  type        = list(string)
  default     = null
  sensitive   = true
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
  description = "The number of fault domains"
  type        = number
  default     = 3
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

variable "auto_upgrade" {
  description = "Upgrade the Gateway package from the Firezone APT repository every minute, without replacing the instances. Requires firezone_version = \"latest\". Changing it replaces the scale sets."
  type        = bool
  nullable    = false
  default     = false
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
