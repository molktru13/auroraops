#!/usr/bin/env bash
# Tears down all AuroraOps Azure resources to stop billing completely.
# Irreversible: destroys the resource group, Terraform state resources and the
# Key Vault secrets (soft-deleted for 7 days because purge protection is on).
set -euo pipefail
# shellcheck source=scripts/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

require_cmd terraform

if [ "${FORCE:-0}" != "1" ]; then
  read -r -p "Isso remove TODOS os recursos de AuroraOps. Digite 'destroy' para confirmar: " answer
  if [ "$answer" != "destroy" ]; then
    echo "Cancelado."
    exit 1
  fi
fi

echo "Executando terraform destroy..."
(
  cd "$ROOT_DIR/infra"
  terraform destroy -auto-approve -input=false
)

if [ "${KEEP_KUBECONFIG:-0}" != "1" ] && [ -f "$KUBECONFIG" ]; then
  rm -f "$KUBECONFIG"
  echo "Kubeconfig local removido: $KUBECONFIG"
fi
rm -f "$ROOT_DIR/infra/tfplan"

cat <<EOF
Recursos destruídos. Nada mais deve gerar cobrança.
O Key Vault fica em soft-delete por 7 dias (purge protection habilitada) e o
nome tem sufixo aleatório, então um novo 'terraform apply' cria outro vault.
Confira com: scripts/cost-status.sh
EOF
