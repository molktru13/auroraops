# Runbook: High Latency (AuroraApiHighLatency)

## Alert
- **Name**: `AuroraApiHighLatency`
- **Severity**: Warning
- **SLO**: Latency (p95 ≤ 500ms)
- **Condition**: p95 latency on `/api/v1/tasks` > 500ms for 30s

## Impact
- Users experience slow responses on task operations
- Latency error budget burning
- At sustained p95 > 500ms, budget consumed rapidly

## Diagnosis

### 1. Check Current Latency
```bash
# Via Prometheus
histogram_quantile(0.95,
  sum(rate(aurora_http_request_duration_seconds_bucket{route=~"tasks|task_item"}[2m])) by (le)
)
```

### 2. Check Fault Injection State
```bash
curl -s https://app.20-43-8-52.sslip.io/api/v1/status | jq .fault
max by (mode) (aurora_demo_fault_active)
```
**Common cause**: Fault injection lab active (latency mode, adds 800ms).

### 3. Check Node Resources
```bash
kubectl top nodes
kubectl top pods -n aurora
# Check for CPU throttling
kubectl -n aurora get pods -o jsonpath='{.items[*].status.containerStatuses[*].cpu}'
```

### 4. Check Application Metrics
```promql
# In-flight requests
aurora_http_in_flight{route=~"tasks|task_item"}

# Request rate
sum(rate(aurora_http_requests_total{route=~"tasks|task_item"}[1m]))
```

## Resolution

### If Fault Injection Active
```bash
curl -X POST https://app.20-43-8-52.sslip.io/api/v1/demo/fault \
  -H 'Content-Type: application/json' \
  -d '{"mode": "none"}'
```
Or use Fault Lab on landing page.

### If CPU Throttling
```bash
# Check CPU limits
kubectl -n aurora get deployment aurora-api -o yaml | grep -A 5 resources
# Increase limits if needed (edit deployment via Argo CD)
```

### If Load Spiking
- Load generator runs synthetic traffic every 2s
- Check if external traffic: `kubectl -n aurora logs deployment/aurora-api --tail=50`

### If Node Pressure
```bash
kubectl top nodes
# If memory > 90%, check for leaks
kubectl -n monitoring logs deployment/prometheus --tail=20 | grep -i oom
```

## Verification
1. p95 latency returns to < 250ms
2. `AuroraApiHighLatency` clears
3. Latency SLO panel shows green

## Escalation
- If unresolved in 30 min: investigate resource limits
- Page owner: `marcilio@workmail.com`

## Related
- [High Error Rate Runbook](high-error-rate.md)
- [Node Memory High Runbook](node-memory-high.md)
- [SLO Definitions](../slo.md)