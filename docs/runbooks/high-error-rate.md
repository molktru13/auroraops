# Runbook: High Error Rate (AuroraApiHighErrorRate)

## Alert
- **Name**: `AuroraApiHighErrorRate`
- **Severity**: Critical
- **SLO**: Availability (99.5%)
- **Condition**: 5xx error ratio on `/api/v1/tasks` > 20% for 30s

## Impact
- Users experience failures on task CRUD operations
- Error budget burning at ~1440x normal rate
- At sustained 20% error rate, 30-day budget (0.5%) consumed in ~2.5 minutes

## Diagnosis

### 1. Check Current Error Rate
```bash
# Via Prometheus query
sum(rate(aurora_http_requests_total{route=~"tasks|task_item",status=~"5.."}[2m]))
/
clamp_min(sum(rate(aurora_http_requests_total{route=~"tasks|task_item"}[2m])), 0.001)
```

### 2. Check Fault Injection State
```bash
curl -s https://app.20-43-8-52.sslip.io/api/v1/status | jq .fault
# Or via Prometheus:
max by (mode) (aurora_demo_fault_active)
```
**Common cause**: Fault injection lab active (error mode).

### 3. Check Application Logs
```bash
# Via Loki (Grafana Explore)
{namespace="aurora", app="aurora-api"} |~ "ERROR|500|503"

# Or kubectl
kubectl -n aurora logs deployment/aurora-api --tail=100
```

### 4. Check Upstream Dependencies
- None (in-memory store, no external deps)

## Resolution

### If Fault Injection Active
```bash
# Clear fault via API
curl -X POST https://app.20-43-8-52.sslip.io/api/v1/demo/fault \
  -H 'Content-Type: application/json' \
  -d '{"mode": "none"}'
```
Or use the Fault Lab on the landing page (`/`) → "Clear Fault".

### If Application Error (Not Fault)
1. Check recent deploy: `kubectl -n argocd get application aurora-api -o yaml | grep -A 5 image`
2. Rollback if bad deploy: `kubectl -n argocd annotate application aurora-api argocd.argoproj.io/refresh=hard --overwrite`
3. Or manual rollback: `kubectl -n aurora rollout undo deployment/aurora-api`

### If Resource Exhaustion
```bash
kubectl top pods -n aurora
kubectl top nodes
# Check for OOM kills
kubectl -n aurora get pods -o jsonpath='{.items[*].status.containerStatuses[*].lastState.terminated.reason}'
```

## Verification
1. Error rate returns to < 0.1%: `AuroraApiHighErrorRate` clears
2. Availability SLO panel shows > 99.5%
3. Smoke test passes: `./scripts/smoke-test.sh`

## Escalation
- If unresolved in 15 min: `scripts/pause.sh` to stop burn
- Page owner: `marcilio@workmail.com`
- Destroy if credit critical: `scripts/destroy.sh`

## Related
- [High Latency Runbook](high-latency.md)
- [API Down Runbook](api-down.md)
- [SLO Definitions](../slo.md)