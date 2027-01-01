plugin "terraform" {
  enabled = true
  preset  = "recommended"
}

plugin "azurerm" {
  enabled = true
  version = "0.33.0"
  source  = "github.com/terraform-linters/tflint-ruleset-azurerm"
}

# Key Vault destruction must stay scriptable: the whole resource group is torn
# down by scripts/destroy.sh before the student credit expires. Deletion
# protection on the vault itself is kept via soft_delete_retention_days.
rule "azurerm_resources_missing_prevent_destroy" {
  enabled = false
}
