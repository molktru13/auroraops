#!/usr/bin/env bash
# End-to-end smoke test against the live AuroraOps deployment.
# Usage: scripts/smoke-test.sh            (HTTP checks + Kubernetes checks)
#        SKIP_K8S=1 scripts/smoke-test.sh (HTTP checks only)
set -euo pipefail
# shellcheck source=scripts/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

require_cmd curl
if [ "${SKIP_K8S:-0}" != "1" ]; then
  require_cmd kubectl
fi

APP_URL="$(tf_out app_url)"
GRAFANA_URL="$(tf_out grafana_url)"
ARGOCD_URL="$(tf_out argocd_url)"

failures=0
pass() { printf '  [ok] %s\n' "$1"; }
fail() { printf '  [FALHOU] %s\n' "$1" >&2; failures=$((failures + 1)); }

check_http() {
  local name="$1" url="$2" expected="${3:-200}" method="${4:-GET}" data="${5:-}"
  local code
  if [ -n "$data" ]; then
    code="$(curl -sS -o /dev/null -w '%{http_code}' --max-time 20 -X "$method" -H 'Content-Type: application/json' -d "$data" "$url" || true)"
  else
    code="$(curl -sS -o /dev/null -w '%{http_code}' --max-time 20 -X "$method" "$url" || true)"
  fi
  if [ "$code" = "$expected" ]; then
    pass "$name ($code)"
  else
    fail "$name: esperado $expected, recebido ${code:-sem resposta} ($url)"
  fi
}

echo "==> HTTPS e saúde"
check_http "App /healthz" "$APP_URL/healthz" 200
check_http "App /readyz" "$APP_URL/readyz" 200
check_http "App landing page" "$APP_URL/" 200
check_http "Grafana /api/health" "$GRAFANA_URL/api/health" 200
check_http "Argo CD UI" "$ARGOCD_URL/" 200

echo "==> API de tarefas (CRUD)"
create_body="$(curl -fsS --max-time 20 -H 'Content-Type: application/json' \
  -d '{"title":"smoke test AuroraOps"}' "$APP_URL/api/v1/tasks" || true)"
task_id=""
if [ -n "$create_body" ]; then
  task_id="$(printf '%s' "$create_body" | sed -n 's/.*"id"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p')"
fi
if [ -n "$task_id" ]; then
  pass "POST /api/v1/tasks (id=$task_id)"
else
  fail "POST /api/v1/tasks não retornou id: ${create_body:-sem resposta}"
fi
if [ -n "$task_id" ]; then
  check_http "GET /api/v1/tasks" "$APP_URL/api/v1/tasks" 200
  check_http "PATCH /api/v1/tasks/$task_id" "$APP_URL/api/v1/tasks/$task_id" 200 PATCH '{"done":true}'
  check_http "DELETE /api/v1/tasks/$task_id" "$APP_URL/api/v1/tasks/$task_id" 204 DELETE
fi

echo "==> Métricas e estado"
check_http "App /metrics" "$APP_URL/metrics" 200
if curl -fsS --max-time 20 "$APP_URL/metrics" | grep -q '^aurora_http_requests_total'; then
  pass "Métrica aurora_http_requests_total exposta"
else
  fail "Métrica aurora_http_requests_total ausente em /metrics"
fi
if curl -fsS --max-time 20 "$APP_URL/api/v1/status" | grep -q '"service":"auroraops-api"'; then
  pass "GET /api/v1/status"
else
  fail "GET /api/v1/status não retornou o payload esperado"
fi

if [ "${SKIP_K8S:-0}" != "1" ]; then
  echo "==> Cluster e GitOps"
  if kubectl wait --for=condition=Ready nodes --all --timeout=15s >/dev/null 2>&1; then
    pass "Nó k3s Ready"
  else
    fail "Nó k3s não está Ready"
  fi

  apps="$(kubectl -n argocd get applications.argoproj.io \
    -o jsonpath='{range .items[*]}{.metadata.name}={.status.sync.status}/{.status.health.status}{"\n"}{end}' 2>/dev/null || true)"
  for app in aurora-platform aurora-api; do
    line="$(printf '%s\n' "$apps" | grep "^${app}=" || true)"
    if [ "$line" = "${app}=Synced/Healthy" ]; then
      pass "Argo CD $app Synced/Healthy"
    else
      fail "Argo CD $app: ${line:-não encontrado}"
    fi
  done

  bad_pods="$(kubectl get pods -A \
    -o jsonpath='{range .items[*]}{.metadata.namespace}/{.metadata.name} {.status.phase}{"\n"}{end}' 2>/dev/null \
    | awk '$2 != "Running" && $2 != "Succeeded" { print $1 " (" $2 ")" }' || true)"
  if [ -z "$bad_pods" ]; then
    pass "Todos os pods Running/Completed"
  else
    fail "Pods fora de Running: $(printf '%s' "$bad_pods" | tr '\n' ' ')"
  fi
fi

echo
if [ "$failures" -eq 0 ]; then
  echo "Smoke test OK"
else
  echo "Smoke test falhou: $failures verificação(ões)." >&2
  exit 1
fi
