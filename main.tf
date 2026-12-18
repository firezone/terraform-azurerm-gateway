# Checked here, outside any count, so an empty token list can't skip them.
data "azurerm_client_config" "current" {
  lifecycle {
    precondition {
      condition     = length([for v in [var.firezone_token, var.firezone_tokens, var.firezone_token_secret_ids] : v if v != null]) == 1
      error_message = "Exactly one of firezone_token (multi-owner, legacy), firezone_tokens or firezone_token_secret_ids (single-owner, one per instance) must be set."
    }

    precondition {
      condition     = !local.single_owner || var.desired_capacity == null
      error_message = "desired_capacity cannot be set with single-owner tokens; the number of instances is the length of the token list."
    }

    precondition {
      condition     = (var.firezone_token_secret_ids == null) == (var.firezone_token_secret_identity_id == null)
      error_message = "firezone_token_secret_identity_id must be set together with firezone_token_secret_ids, and only then."
    }

    precondition {
      condition     = var.firezone_token_secret_identity_id == null || contains([for id in var.user_assigned_identity_ids : lower(id)], lower(coalesce(var.firezone_token_secret_identity_id, "-")))
      error_message = "firezone_token_secret_identity_id must be one of user_assigned_identity_ids."
    }

    precondition {
      condition     = var.auto_upgrade_schedule == null || var.firezone_version == "latest"
      error_message = "auto_upgrade_schedule keeps the Gateway on the newest version, so firezone_version must be \"latest\" when it is set."
    }
  }
}

locals {
  # In single-owner mode one scale set is deployed per token, each with a
  # single instance; in legacy multi-owner mode a single scale set runs
  # var.desired_capacity (default 3) instances sharing one token.
  # With firezone_token_secret_ids, each instance reads its token from Key Vault
  # when the Gateway starts, so the token never passes through Terraform.
  single_owner   = var.firezone_tokens != null || var.firezone_token_secret_ids != null
  instance_count = var.firezone_token_secret_ids != null ? length(var.firezone_token_secret_ids) : var.firezone_tokens != null ? length(var.firezone_tokens) : 1

  install_scripts = [for i in range(local.instance_count) : templatefile("${path.module}/templates/install-gateway.sh", {
    firezone_package         = var.firezone_version == "latest" ? "firezone-gateway" : "firezone-gateway=${var.firezone_version}"
    firezone_token           = var.firezone_token_secret_ids != null ? null : var.firezone_tokens != null ? var.firezone_tokens[i] : var.firezone_token
    firezone_token_secret_id = var.firezone_token_secret_ids != null ? var.firezone_token_secret_ids[i] : null
    token_secret_identity_id = var.firezone_token_secret_identity_id
    firezone_api_url         = var.firezone_api_url
    log_format               = var.log_format
    log_level                = var.log_level
    enable_flow_logs         = var.observability_enable_flow_logs
    no_telemetry             = var.firezone_no_telemetry
    rust_backtrace           = var.rust_backtrace

    otel_resource_attributes = "cloud.provider=azure,cloud.region=${lower(replace(var.resource_group_location, " ", ""))}"

    firezone_apt_distribution   = var.firezone_apt_distribution
    additional_startup_commands = var.additional_startup_commands
    swap_size_gb                = var.swap_size_gb
    auto_upgrade_schedule       = var.auto_upgrade_schedule
  })]
}

# The install script only runs when an instance is created, so replace the scale
# set whenever the script changes. Its ID is part of the scale set name, so the
# replacement can be created before the old scale set is destroyed.
resource "terraform_data" "install_script" {
  count = local.instance_count

  triggers_replace = sha256(local.install_scripts[count.index])
}

moved {
  from = azurerm_orchestrated_virtual_machine_scale_set.firezone
  to   = azurerm_orchestrated_virtual_machine_scale_set.firezone[0]
}

resource "azurerm_orchestrated_virtual_machine_scale_set" "firezone" {
  count = local.instance_count

  name = local.single_owner ? (
    "firezone-gateway-vmss-${count.index}-${replace(var.resource_group_location, " ", "")}-${substr(terraform_data.install_script[count.index].id, 0, 8)}"
    ) : (
    "firezone-gateway-vmss-${replace(var.resource_group_location, " ", "")}-${substr(terraform_data.install_script[count.index].id, 0, 8)}"
  )
  location                    = var.resource_group_location
  resource_group_name         = var.resource_group_name
  sku_name                    = var.instance_type
  instances                   = local.single_owner ? 1 : coalesce(var.desired_capacity, 3)
  platform_fault_domain_count = var.platform_fault_domain_count
  encryption_at_host_enabled  = var.encryption_at_host_enabled

  source_image_reference {
    publisher = var.source_image_reference.publisher
    offer     = var.source_image_reference.offer
    sku       = var.source_image_reference.sku
    version   = var.source_image_reference.version
  }

  network_interface {
    name    = "firezone-nic"
    primary = true

    # Required to egress traffic
    ip_forwarding_enabled = true

    accelerated_networking_enabled = var.accelerated_networking_enabled

    network_security_group_id = var.network_security_group_id

    ip_configuration {
      name      = "internal-ipv4"
      primary   = true
      subnet_id = var.private_subnet
      version   = "IPv4"

      dynamic "public_ip_address" {
        for_each = var.enable_public_ipv4 ? [1] : []
        content {
          name                = "public-ipv4"
          version             = "IPv4"
          public_ip_prefix_id = var.public_ipv4_prefix
          sku_name            = "Standard_Regional"
        }
      }
    }

    dynamic "ip_configuration" {
      for_each = var.public_ipv6_prefix != null ? [1] : []
      content {
        name      = "internal-ipv6"
        primary   = false
        subnet_id = var.private_subnet
        version   = "IPv6"
        public_ip_address {
          name                = "public-ipv6"
          version             = "IPv6"
          public_ip_prefix_id = var.public_ipv6_prefix
          sku_name            = "Standard_Regional"
        }
      }
    }
  }

  os_profile {
    linux_configuration {
      admin_username = var.admin_username

      admin_ssh_key {
        username   = var.admin_username
        public_key = var.admin_ssh_key
      }
    }
  }

  os_disk {
    caching              = "None"
    storage_account_type = var.os_disk_storage_account_type
  }

  extension {
    name                 = "firezone-gateway-install"
    publisher            = "Microsoft.Azure.Extensions"
    type                 = "CustomScript"
    type_handler_version = "2.1"

    # Both extensions use apt, so the Entra extension waits for the install to finish.
    extensions_to_provision_after_vm_creation = concat(
      var.enable_entra_ssh_login ? ["AADSSHLoginForLinux"] : [],
      [for extension in var.extensions : extension.name],
    )

    protected_settings = jsonencode({
      script = base64encode(local.install_scripts[count.index])
    })
  }

  dynamic "extension" {
    for_each = var.enable_entra_ssh_login ? [1] : []
    content {
      name                               = "AADSSHLoginForLinux"
      publisher                          = "Microsoft.Azure.ActiveDirectory"
      type                               = "AADSSHLoginForLinux"
      type_handler_version               = "1.0"
      auto_upgrade_minor_version_enabled = true
    }
  }

  dynamic "extension" {
    for_each = var.extensions
    content {
      name                               = extension.value.name
      publisher                          = extension.value.publisher
      type                               = extension.value.type
      type_handler_version               = extension.value.type_handler_version
      auto_upgrade_minor_version_enabled = extension.value.auto_upgrade_minor_version_enabled
      settings                           = extension.value.settings
      protected_settings                 = extension.value.protected_settings
    }
  }

  dynamic "identity" {
    for_each = length(var.user_assigned_identity_ids) > 0 ? [1] : []
    content {
      type         = "UserAssigned"
      identity_ids = var.user_assigned_identity_ids
    }
  }

  dynamic "boot_diagnostics" {
    for_each = var.boot_diagnostics_storage_uri != null ? [1] : []
    content {
      storage_account_uri = var.boot_diagnostics_storage_uri
    }
  }

  tags = var.extra_tags

  lifecycle {
    # The replacement retries until the old scale set releases its token.
    create_before_destroy = true
    replace_triggered_by  = [terraform_data.install_script[count.index]]
  }
}
