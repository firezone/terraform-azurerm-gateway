output "scale_set_ids" {
  description = "The IDs of the Gateway scale sets, one per token in firezone_tokens, or one for firezone_token."
  value       = azurerm_orchestrated_virtual_machine_scale_set.firezone[*].id
}

output "scale_set_names" {
  description = "The names of the Gateway scale sets, in the same order as scale_set_ids."
  value       = azurerm_orchestrated_virtual_machine_scale_set.firezone[*].name
}
