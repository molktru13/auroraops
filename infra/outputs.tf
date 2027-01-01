output "resource_group_name" {
  value = azurerm_resource_group.main.name
}

output "location" {
  value = azurerm_resource_group.main.location
}

output "public_ip" {
  value = azurerm_public_ip.vm.ip_address
}

output "ssh_command" {
  value = "ssh -i ~/.ssh/auroraops ${var.admin_username}@${azurerm_public_ip.vm.ip_address}"
}

output "app_url" {
  value = "https://${local.app_host}"
}

output "grafana_url" {
  value = "https://${local.grafana_host}"
}

output "argocd_url" {
  value = "https://${local.argocd_host}"
}

output "acr_name" {
  value = azurerm_container_registry.main.name
}

output "acr_login_server" {
  value = azurerm_container_registry.main.login_server
}

output "key_vault_name" {
  value = azurerm_key_vault.main.name
}

output "github_client_id" {
  value = azurerm_user_assigned_identity.github.client_id
}

output "github_tenant_id" {
  value = azurerm_user_assigned_identity.github.tenant_id
}

output "subscription_id" {
  value = data.azurerm_client_config.current.subscription_id
}

output "vm_name" {
  value = azurerm_linux_virtual_machine.k3s.name
}

output "vm_size" {
  value = azurerm_linux_virtual_machine.k3s.size
}
