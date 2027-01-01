#!/usr/bin/env bash
# Deallocates the VM to stop compute billing. Disk, static IP, ACR Basic and
# Key Vault keep billing a small fixed amount (~US$0.36/day total).
set -euo pipefail
# shellcheck source=scripts/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

require_cmd az

echo "Desalocando ${VM_NAME} (o k3s fica indisponível enquanto estiver pausada)..."
az vm deallocate --resource-group "$RESOURCE_GROUP" --name "$VM_NAME" --only-show-errors

cat <<EOF
VM desalocada. Compute (~US\$0.042/h) parou de ser cobrado.
Custos fixos restantes: disco + IP estático + ACR Basic (~US\$0.36/dia).
Retome com scripts/resume.sh; k3s, Caddy e os pods sobem sozinhos no boot.
EOF
