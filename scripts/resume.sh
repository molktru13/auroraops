#!/usr/bin/env bash
# Starts the deallocated VM and waits for the public API to answer again.
set -euo pipefail
# shellcheck source=scripts/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

require_cmd az curl

APP_URL="$(tf_out app_url)"

echo "Iniciando ${VM_NAME}..."
az vm start --resource-group "$RESOURCE_GROUP" --name "$VM_NAME" --only-show-errors

echo "Aguardando ${APP_URL}/healthz responder (k3s + Caddy + pods)..."
for attempt in $(seq 1 60); do
  if curl -fsS --max-time 5 "${APP_URL}/healthz" >/dev/null 2>&1; then
    echo "AuroraOps está no ar novamente: ${APP_URL}"
    exit 0
  fi
  sleep 5
done

echo "AVISO: a VM iniciou, mas ${APP_URL}/healthz ainda não respondeu após 5 min." >&2
echo "Rode scripts/bootstrap.sh com SKIP_KUBECONFIG=0 para renovar o kubeconfig e verifique os pods." >&2
exit 1
