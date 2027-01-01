data "azurerm_client_config" "current" {}

resource "azurerm_key_vault" "main" {
  name                       = local.key_vault_name
  location                   = azurerm_resource_group.main.location
  resource_group_name        = azurerm_resource_group.main.name
  tenant_id                  = data.azurerm_client_config.current.tenant_id
  sku_name                   = "standard"
  rbac_authorization_enabled = false
  soft_delete_retention_days = 7
  purge_protection_enabled   = true
  tags                       = local.tags

  # No private endpoint (would add fixed monthly cost). The vault only accepts
  # data-plane calls from the admin IP and trusted Azure services.
  network_acls {
    default_action = "Deny"
    bypass         = "AzureServices"
    ip_rules       = [var.admin_source_ip]
  }

  access_policy {
    tenant_id = data.azurerm_client_config.current.tenant_id
    object_id = data.azurerm_client_config.current.object_id

    secret_permissions = [
      "Get",
      "List",
      "Set",
      "Delete",
      "Purge",
    ]
  }
}

resource "azurerm_key_vault_secret" "grafana_admin_password" {
  name            = "grafana-admin-password"
  value           = random_password.grafana_admin.result
  key_vault_id    = azurerm_key_vault.main.id
  content_type    = "text/plain"
  expiration_date = "2027-06-30T23:59:59Z"

  depends_on = [azurerm_key_vault.main]
}

resource "azurerm_key_vault_secret" "acr_pull_username" {
  name            = "acr-pull-username"
  value           = azurerm_container_registry_token.pull.name
  key_vault_id    = azurerm_key_vault.main.id
  content_type    = "text/plain"
  expiration_date = "2027-06-30T23:59:59Z"

  depends_on = [azurerm_key_vault.main]
}

resource "azurerm_key_vault_secret" "acr_pull_password" {
  name            = "acr-pull-password"
  value           = azurerm_container_registry_token_password.pull.password1[0].value
  key_vault_id    = azurerm_key_vault.main.id
  content_type    = "text/plain"
  expiration_date = "2027-06-30T23:59:59Z"

  depends_on = [azurerm_key_vault.main]
}
