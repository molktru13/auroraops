resource "azurerm_linux_virtual_machine" "k3s" {
  name                            = local.vm_name
  resource_group_name             = azurerm_resource_group.main.name
  location                        = azurerm_resource_group.main.location
  size                            = var.vm_size
  admin_username                  = var.admin_username
  disable_password_authentication = true
  network_interface_ids           = [azurerm_network_interface.vm.id]
  tags                            = local.tags

  admin_ssh_key {
    username   = var.admin_username
    public_key = file(pathexpand(var.ssh_public_key_path))
  }

  os_disk {
    caching              = "ReadWrite"
    storage_account_type = "StandardSSD_LRS"
    disk_size_gb         = var.os_disk_size_gb
  }

  source_image_reference {
    publisher = "Canonical"
    offer     = "ubuntu-24_04-lts"
    sku       = "server"
    version   = "latest"
  }

  custom_data = base64encode(templatefile("${path.module}/templates/cloud-init.yaml.tftpl", {
    project_name   = var.project_name
    admin_username = var.admin_username
    owner_email    = var.owner_email
    k3s_version    = var.k3s_version
    public_ip      = azurerm_public_ip.vm.ip_address
    private_ip     = azurerm_network_interface.vm.private_ip_address
    app_host       = local.app_host
    grafana_host   = local.grafana_host
    argocd_host    = local.argocd_host
  }))

  lifecycle {
    ignore_changes = [custom_data]
  }
}
