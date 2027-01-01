#!/usr/bin/env bash
# Bootstraps the in-cluster layer that is not managed by Argo CD itself:
#   kubeconfig -> namespaces -> secrets from Key Vault -> Argo CD (Helm) -> app-of-apps.
# Idempotent: safe to re-run after scripts/resume.sh or a Terraform rebuild.
#
# Env overrides:
#   SKIP_KUBECONFIG=1     reuse the existing $KUBECONFIG instead of fetching it over SSH
#   ARGOCD_CHART_VERSION  argo-cd Helm chart version (default 10.21.2)
set -euo pipefail
# shellcheck source=scripts/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

require_cmd az kubectl helm terraform

ARGOCD_CHART_VERSION="${ARGOCD_CHART_VERSION:-10.21.2}"
ARGOCD_NAMESPACE="${ARGOCD_NAMESPACE:-argocd}"

if ! az account show >/dev/null 2>&1; then
  echo "ERRO: execute 'az login' antes do bootstrap." >&2
  exit 1
fi

PUBLIC_IP="$(tf_out public_ip)"
KEY_VAULT="$(tf_out key_vault_name)"
ACR_LOGIN_SERVER="$(tf_out acr_login_server)"
APP_URL="$(tf_out app_url)"
GRAFANA_URL="$(tf_out grafana_url)"
ARGOCD_URL="$(tf_out argocd_url)"

if [ "${SKIP_KUBECONFIG:-0}" != "1" ]; then
  echo "==> [1/6] Baixando kubeconfig de ${ADMIN_USER}@${PUBLIC_IP}"
  if [ ! -f "$SSH_KEY" ]; then
    echo "ERRO: chave SSH não encontrada em $SSH_KEY (use SKIP_KUBECONFIG=1 para reaproveitar o kubeconfig atual)." >&2
    exit 1
  fi
  mkdir -p "$(dirname "$KUBECONFIG")"
  tmp_kubeconfig="$(mktemp)"
  trap 'rm -f "$tmp_kubeconfig"' EXIT
  ssh -i "$SSH_KEY" \
    -o IdentitiesOnly=yes \
    -o StrictHostKeyChecking=accept-new \
    "$ADMIN_USER@$PUBLIC_IP" \
    "sudo cat /etc/rancher/k3s/k3s.yaml" > "$tmp_kubeconfig"
  sed -E "s#server: https://127\.0\.0\.1:6443#server: https://${PUBLIC_IP}:6443#" \
    "$tmp_kubeconfig" > "$KUBECONFIG"
  chmod 600 "$KUBECONFIG"
  rm -f "$tmp_kubeconfig"
  trap - EXIT
else
  echo "==> [1/6] Reaproveitando kubeconfig em $KUBECONFIG"
fi

echo "==> [2/6] Aguardando o nó k3s ficar Ready"
kubectl wait --for=condition=Ready nodes --all --timeout=180s >/dev/null

echo "==> [3/6] Criando namespaces"
for ns in aurora monitoring "$ARGOCD_NAMESPACE"; do
  kubectl create namespace "$ns" --dry-run=client -o yaml \
    | kubectl label --local -f - app.kubernetes.io/part-of=auroraops -o yaml \
    | kubectl apply -f - >/dev/null
done

echo "==> [4/6] Sincronizando secrets do Key Vault (${KEY_VAULT})"
if ! GRAFANA_PASSWORD="$(az keyvault secret show --only-show-errors --vault-name "$KEY_VAULT" --name grafana-admin-password --query value -o tsv)"; then
  echo "ERRO: não foi possível ler o Key Vault. Se o IP público mudou, atualize admin_source_ip e rode 'terraform apply' em infra/." >&2
  exit 1
fi
kubectl -n monitoring create secret generic grafana-admin \
  --from-literal=admin-user=admin \
  --from-literal=admin-password="$GRAFANA_PASSWORD" \
  --dry-run=client -o yaml | kubectl apply -f - >/dev/null
unset GRAFANA_PASSWORD

ACR_USERNAME="$(az keyvault secret show --only-show-errors --vault-name "$KEY_VAULT" --name acr-pull-username --query value -o tsv)"
ACR_PASSWORD="$(az keyvault secret show --only-show-errors --vault-name "$KEY_VAULT" --name acr-pull-password --query value -o tsv)"
kubectl -n aurora create secret docker-registry acr-pull \
  --docker-server="$ACR_LOGIN_SERVER" \
  --docker-username="$ACR_USERNAME" \
  --docker-password="$ACR_PASSWORD" \
  --dry-run=client -o yaml | kubectl apply -f - >/dev/null
unset ACR_USERNAME ACR_PASSWORD

echo "==> [5/6] Instalando/atualizando Argo CD ${ARGOCD_CHART_VERSION}"
helm repo add argo https://argoproj.github.io/argo-helm --force-update >/dev/null
helm repo update argo >/dev/null
helm upgrade --install argocd argo/argo-cd \
  --namespace "$ARGOCD_NAMESPACE" \
  --version "$ARGOCD_CHART_VERSION" \
  -f "$ROOT_DIR/gitops/argocd/values.yaml" \
  --set-string "configs.cm.url=${ARGOCD_URL}" \
  --wait --timeout 10m

echo "==> [6/6] Aplicando app-of-apps"
kubectl apply -f "$ROOT_DIR/gitops/argocd/app-of-apps.yaml"

cat <<EOF

Bootstrap concluído. O Argo CD sincroniza gitops/platform e gitops/apps/aurora-api a cada ~3 min.

  Landing page : ${APP_URL}
  Grafana      : ${GRAFANA_URL}  (anônimo = Viewer; admin = usuário "admin" + senha do Key Vault)
  Argo CD      : ${ARGOCD_URL}  (somente leitura anônima)
  Senha Grafana: az keyvault secret show --vault-name ${KEY_VAULT} --name grafana-admin-password --query value -o tsv

Acompanhe a sincronização:
  kubectl -n argocd get applications
  kubectl get pods -A
EOF
