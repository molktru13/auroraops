#!/usr/bin/env bash
# Cost guardrail dashboard for the Azure for Students credit.
# Shows remaining credit (Consumption lots), burn runway, month-to-date cost,
# budget consumption and VM power state.
#
# Env overrides:
#   DAILY_BURN_USD=1.40   estimated all-in daily burn while the VM is running
set -euo pipefail
# shellcheck source=scripts/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

require_cmd az awk
DAILY_BURN_USD="${DAILY_BURN_USD:-1.40}"

if ! az account show >/dev/null 2>&1; then
  echo "ERRO: execute 'az login' primeiro." >&2
  exit 1
fi

SUBSCRIPTION_ID="$(tf_out subscription_id)"
RESOURCE_GROUP="$(tf_out resource_group_name)"

echo "== AuroraOps · crédito e custo =="
echo "Assinatura : ${SUBSCRIPTION_ID}"
echo

echo "-- Crédito Azure for Students (lotes de crédito) --"
billing_accounts="$(az rest --method get \
  --url "https://management.azure.com/providers/Microsoft.Billing/billingAccounts?api-version=2024-04-01" \
  --query "value[].name" -o tsv 2>/dev/null || true)"

total_remaining=""
if [ -n "$billing_accounts" ]; then
  while IFS= read -r account; do
    [ -n "$account" ] || continue
    encoded="$(printf '%s' "$account" | sed 's/:/%3A/g')"
    profiles="$(az rest --method get \
      --url "https://management.azure.com/providers/Microsoft.Billing/billingAccounts/${encoded}/billingProfiles?api-version=2024-04-01" \
      --query "value[].name" -o tsv 2>/dev/null || true)"
    while IFS= read -r profile; do
      [ -n "$profile" ] || continue
      lots="$(az rest --method get \
        --url "https://management.azure.com/providers/Microsoft.Billing/billingAccounts/${encoded}/billingProfiles/${profile}/providers/Microsoft.Consumption/lots?api-version=2023-03-01" \
        --query "value[].{name:name,remaining:properties.closedBalance.value,currency:properties.closedBalance.currency,original:properties.originalAmount.value,expiry:properties.expirationDate}" \
        -o tsv 2>/dev/null || true)"
      while IFS=$'\t' read -r name remaining currency original expiry; do
        [ -n "$name" ] || continue
        # Starter/empty lots have original amount 0; only credit lots matter.
        if ! awk -v o="$original" 'BEGIN { exit !(o + 0 > 0) }'; then
          continue
        fi
        printf '  %s\n' "$name"
        printf '    restante: %.2f %s de %.2f · expira: %s\n' "$remaining" "$currency" "$original" "$expiry"
        total_remaining="$(awk -v a="$total_remaining" -v b="$remaining" -v c="$currency" 'BEGIN {
          if (a == "") { printf "%.2f %s", b, c }
          else { split(a, p, " "); printf "%.2f %s", p[1] + b, c }
        }')"
      done <<< "$lots"
    done <<< "$profiles"
  done <<< "$billing_accounts"
else
  echo "  (não foi possível listar contas de faturamento com este login)"
fi

if [ -n "$total_remaining" ]; then
  echo "  TOTAL RESTANTE: ${total_remaining}"
  read -r remaining_num currency <<< "$total_remaining"
  days="$(awk -v r="$remaining_num" -v b="$DAILY_BURN_USD" 'BEGIN { if (b > 0) printf "%.1f", r / b; else print "0" }')"
  days_int="$(awk -v r="$remaining_num" -v b="$DAILY_BURN_USD" 'BEGIN { if (b > 0) printf "%d", r / b; else print "0" }')"
  echo
  echo "-- Autonomia estimada (burn de US\$ ${DAILY_BURN_USD}/dia com a VM ligada) --"
  echo "  ~${days} dias até o crédito zerar se nada for pausado"
  if zero_date="$(date -u -d "+${days_int} days" +%Y-%m-%d 2>/dev/null)"; then
    echo "  Data aproximada: ${zero_date}"
  fi
  echo "  Com a VM desalocada (scripts/pause.sh) restam apenas disco + IP + ACR (~US\$0.36/dia)."
  echo "  Se o crédito acabar, a assinatura para de aceitar recursos pagos; faça scripts/destroy.sh antes disso."
fi
echo

echo "-- Custo do mês (Cost Management, pode atrasar algumas horas) --"
cost_body='{"type":"ActualCost","timeframe":"MonthToDate","dataset":{"granularity":"None","aggregation":{"totalCost":{"function":"Sum","name":"PreTaxCost"}}}}'
mtd_vals=()
for _ in 1 2 3 4; do
  # az tsv prints a top-level array as one value per line (cost, currency).
  mapfile -t mtd_vals < <(az rest --method post \
    --url "https://management.azure.com/subscriptions/${SUBSCRIPTION_ID}/providers/Microsoft.CostManagement/query?api-version=2023-11-01" \
    --body "$cost_body" --query "properties.rows[0]" -o tsv 2>/dev/null) || true
  if [ "${#mtd_vals[@]}" -ge 2 ]; then
    break
  fi
  mtd_vals=()
  sleep 6
done
if [ "${#mtd_vals[@]}" -ge 2 ]; then
  printf '  Acumulado no mês: %s %s (relatório pode atrasar; o saldo de crédito acima é a fonte de verdade)\n' \
    "${mtd_vals[0]%$'\r'}" "${mtd_vals[1]%$'\r'}"
else
  echo "  (API retornou 429/erro; tente novamente em alguns minutos)"
fi

budget_vals=()
mapfile -t budget_vals < <(az rest --method get \
  --url "https://management.azure.com/subscriptions/${SUBSCRIPTION_ID}/resourceGroups/${RESOURCE_GROUP}/providers/Microsoft.Consumption/budgets/auroraops-monthly-budget?api-version=2023-05-01" \
  --query "[properties.amount, properties.currentSpend.amount, properties.currentSpend.unit]" -o tsv 2>/dev/null) || true
if [ "${#budget_vals[@]}" -ge 3 ]; then
  printf '  Orçamento mensal: %s %s (gasto atual: %s %s) · alertas em 50/75/90%% real e 100%% previsto\n' \
    "${budget_vals[0]%$'\r'}" "${budget_vals[2]%$'\r'}" "${budget_vals[1]%$'\r'}" "${budget_vals[2]%$'\r'}"
fi
echo

power_state="$(az vm get-instance-view --resource-group "$RESOURCE_GROUP" --name "$VM_NAME" \
  --query "instanceView.statuses[?starts_with(code,'PowerState/')].displayStatus | [0]" \
  -o tsv --only-show-errors 2>/dev/null || echo "desconhecido")"
echo "-- VM ${VM_NAME} --"
echo "  Estado: ${power_state}"
