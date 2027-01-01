resource "azurerm_container_registry" "main" {
  name                = local.acr_name
  resource_group_name = azurerm_resource_group.main.name
  location            = azurerm_resource_group.main.location
  sku                 = "Basic"
  admin_enabled       = false
  tags                = local.tags
}

# Least-privilege, repository-scoped pull token for the k3s node.
resource "azurerm_container_registry_scope_map" "pull" {
  name                    = "${var.project_name}-pull-scope"
  container_registry_name = azurerm_container_registry.main.name
  resource_group_name     = azurerm_resource_group.main.name
  description             = "Read-only access to the aurora-api repository"
  actions = [
    "repositories/aurora-api/content/read",
  ]
}

resource "azurerm_container_registry_token" "pull" {
  name                    = "${var.project_name}-pull-token"
  container_registry_name = azurerm_container_registry.main.name
  resource_group_name     = azurerm_resource_group.main.name
  scope_map_id            = azurerm_container_registry_scope_map.pull.id
  enabled                 = true
}

resource "azurerm_container_registry_token_password" "pull" {
  container_registry_token_id = azurerm_container_registry_token.pull.id

  password1 {
    expiry = "2027-06-30T23:59:59Z"
  }
}
