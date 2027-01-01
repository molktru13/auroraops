locals {
  suffix = random_string.suffix.result

  acr_name            = lower("${var.project_name}acr${local.suffix}")
  key_vault_name      = lower("${var.project_name}-kv-${local.suffix}")
  resource_group_name = "${var.project_name}-rg"
  vm_name             = "${var.project_name}-vm"
  public_ip_dns_label = "${var.project_name}-${local.suffix}"
  public_ip_dashed    = replace(azurerm_public_ip.vm.ip_address, ".", "-")
  public_suffix       = "${local.public_ip_dashed}.sslip.io"
  app_host            = "app.${local.public_suffix}"
  grafana_host        = "grafana.${local.public_suffix}"
  argocd_host         = "argocd.${local.public_suffix}"

  tags = {
    project     = var.project_name
    environment = var.environment
    managed_by  = "terraform"
    repository  = var.github_repository
    owner       = var.owner_email
  }
}

resource "random_string" "suffix" {
  length  = 5
  upper   = false
  special = false
  numeric = true
}

resource "random_password" "grafana_admin" {
  length  = 24
  special = false
}
