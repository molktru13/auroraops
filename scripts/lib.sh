#!/usr/bin/env bash
# Shared helpers for the AuroraOps operational scripts.
# Requires: az, terraform and (for most scripts) kubectl.
set -euo pipefail

# Keep number parsing/formatting (awk, printf) locale-independent.
export LC_ALL=C
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export TF_IN_AUTOMATION=1

RESOURCE_GROUP="${RESOURCE_GROUP:-auroraops-rg}"
VM_NAME="${VM_NAME:-auroraops-vm}"
ADMIN_USER="${ADMIN_USER:-azureuser}"
SSH_KEY="${SSH_KEY:-$HOME/.ssh/auroraops}"
KUBECONFIG="${KUBECONFIG:-$HOME/.kube/auroraops.yaml}"
export KUBECONFIG

require_cmd() {
  local cmd
  for cmd in "$@"; do
    if ! command -v "$cmd" >/dev/null 2>&1; then
      echo "ERRO: comando '$cmd' não encontrado no PATH." >&2
      exit 1
    fi
  done
}

# Reads an output from the local Terraform state without relying on the
# caller's working directory.
tf_out() {
  (cd "$ROOT_DIR/infra" && terraform output -raw "$1")
}
