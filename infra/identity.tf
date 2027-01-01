resource "azurerm_user_assigned_identity" "github" {
  name                = "${var.project_name}-github"
  resource_group_name = azurerm_resource_group.main.name
  location            = azurerm_resource_group.main.location
  tags                = local.tags
}

# Two subjects are registered so that either the standard GitHub OIDC format
# (repo:owner/repo:ref:refs/heads/main) or the numeric-ID format
# (repo:owner@owner-id/repo@repo-id:ref:refs/heads/main) will be accepted.
# The numeric IDs below come from the first failed login attempt and are
# stable for this repository; they do not change unless the repo is transferred.
resource "azurerm_federated_identity_credential" "github_main" {
  name                      = "github-main"
  user_assigned_identity_id = azurerm_user_assigned_identity.github.id
  audience                  = ["api://AzureADTokenExchange"]
  issuer                    = "https://token.actions.githubusercontent.com"
  subject                   = "repo:${var.github_repository}:ref:refs/heads/main"
}

resource "azurerm_federated_identity_credential" "github_main_numeric" {
  name                      = "github-main-numeric"
  user_assigned_identity_id = azurerm_user_assigned_identity.github.id
  audience                  = ["api://AzureADTokenExchange"]
  issuer                    = "https://token.actions.githubusercontent.com"
  subject                   = "repo:molktru13@284982221/auroraops@1520575646:ref:refs/heads/main"
}

resource "azurerm_role_assignment" "github_acr_push" {
  scope                = azurerm_container_registry.main.id
  role_definition_name = "AcrPush"
  principal_id         = azurerm_user_assigned_identity.github.principal_id
  principal_type       = "ServicePrincipal"
}
