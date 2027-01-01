variable "project_name" {
  description = "Short project name used as a prefix for all resources."
  type        = string
  default     = "auroraops"
}

variable "location" {
  description = "Azure region. Canada Central was selected after checking SKU availability for this student subscription."
  type        = string
  default     = "canadacentral"
}

variable "environment" {
  description = "Environment tag."
  type        = string
  default     = "demo"
}

variable "vm_size" {
  description = "VM size for the single-node k3s cluster. Standard_B2als_v2 (2 vCPU / 4 GiB) was chosen after the 1 GiB SKU thrashed swap under k3s, Argo CD and the observability stack."
  type        = string
  default     = "Standard_B2als_v2"
}

variable "admin_username" {
  description = "Linux admin user for the k3s node."
  type        = string
  default     = "azureuser"
}

variable "ssh_public_key_path" {
  description = "Path to the SSH public key used for the VM."
  type        = string
  default     = "~/.ssh/auroraops.pub"
}

variable "admin_source_ip" {
  description = "CIDR allowed to reach SSH (22) and the Kubernetes API (6443). Keep this restricted to your current public IP."
  type        = string
  default     = "190.11.213.184/32"
}

variable "owner_email" {
  description = "Email used for budget alerts and the Let's Encrypt account."
  type        = string
  default     = "marcilio@workmail.com"
}

variable "github_repository" {
  description = "GitHub repository (owner/name) allowed to use OIDC federation to push images to ACR."
  type        = string
  default     = "molktru13/auroraops"
}

variable "k3s_version" {
  description = "Pinned k3s version (https://github.com/k3s-io/k3s/releases)."
  type        = string
  default     = "v1.37.4+k3s1"
}

variable "os_disk_size_gb" {
  description = "OS disk size. Holds k3s, ACR-unrelated data, swap and local-path PVs."
  type        = number
  default     = 30
}

variable "monthly_budget" {
  description = "Monthly budget in the billing currency (BRL for this student account). 240 BRL is roughly USD 44, matching the 4 GiB VM + ACR Basic + public IP + disk run rate."
  type        = number
  default     = 240
}

variable "budget_start_date" {
  description = "Budget start date (RFC3339). Must be the first day of a month for monthly budgets."
  type        = string
  default     = "2027-01-01T00:00:00Z"
}

variable "budget_end_date" {
  description = "Budget end date (RFC3339)."
  type        = string
  default     = "2027-03-31T23:59:59Z"
}
