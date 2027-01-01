# Service Level Objectives (SLOs)

## Overview

AuroraOps defines SLOs for the **Aurora API** (`/api/v1/tasks` endpoints) covering availability and latency. The observability stack (Prometheus → Alertmanager → Grafana) measures SLIs, evaluates SLOs, and fires alerts on burn-rate.

## SLO Definitions

| SLO | Service | SLI | Target | Window |
|-----|---------|-----|--------|--------|
| **Availability** | Aurora API | Ratio of successful (non-5xx) requests on `/api/v1/tasks` | **99.5%** | Rolling 30 days |
| **Latency** | Aurora API | p95 of request duration on `/api/v1/tasks` | **≤ 500 ms** | Rolling 30 days |

## Error Budgets

| SLO | Target | Error Budget (30d) | Burn Rate Alert Threshold |
|-----|--------|-------------------|---------------------------|
| Availability | 99.5% | 0.5% of requests = ~21.6 min downtime | 2% error rate for 30s (fast burn) |
| Latency | p95 ≤ 500ms | 0.5% of requests > 500ms | p95 > 500ms for 30s |

## Alert Rules

### Availability: `AuroraApiHighErrorRate`

```yaml
- alert: AuroraApiHighErrorRate
  expr: |
    sum(rate(aurora_http_requests_total{route=~"tasks|task_item",status=~"5.."}[2m]))
    /
    clamp_min(sum(rate(aurora_http_requests_total{route=~"tasks|task_item"}[2m])), 0.001)
    > 0.2
  for: 30s
  labels:
    severity: critical
    service: aurora-api
    slo: availability
  annotations:
    summary: "Aurora API error rate is above 20%"
    description: "The 2m error ratio for /api/v1/tasks is {{ $value | humanizePercentage }} (threshold 20% for 30s). This burns the 99.5% availability SLO fast."
    runbook_url: "https://github.com/molktru13/auroraops/blob/main/docs/runbooks/high-error-rate.md"
```

**Trigger**: 5xx ratio > 20% on `/api/v1/tasks` for 30 seconds.
**Meaning**: At this rate, the 30-day error budget (0.5%) would be consumed in ~2.5 minutes.

### Latency: `AuroraApiHighLatency`

```yaml
- alert: AuroraApiHighLatency
  expr: |
    histogram_quantile(0.95,
      sum(rate(aurora_http_request_duration_seconds_bucket{route=~"tasks|task_item"}[2m])) by (le)
    ) > 0.5
  for: 30s
  labels:
    severity: warning
    service: aurora-api
    slo: latency
  annotations:
    summary: "Aurora API p95 latency is above 500ms"
    description: "p95 latency over the last 2m is {{ $value | humanizeDuration }} (threshold 500ms for 30s)."
    runbook_url: "https://github.com/molktru13/auroraops/blob/main/docs/runbooks/high-latency.md"
```

**Trigger**: p95 > 500ms on `/api/v1/tasks` for 30 seconds.

### Infrastructure Alerts

| Alert | Expression | Severity | SLO |
|-------|------------|----------|-----|
| `AuroraApiDown` | `up{job="aurora-api"} == 0` for 1m | critical | availability |
| `AuroraNodeMemoryHigh` | `(1 - node_memory_MemAvailable_bytes / node_memory_MemTotal_bytes) > 0.94` for 5m | warning | – |
| `AuroraNodeDiskSpaceLow` | `node_filesystem_avail_bytes / node_filesystem_size_bytes < 0.15` for 5m | warning | – |
| `AuroraPodCrashLooping` | `increase(kube_pod_container_status_restarts_total[10m]) > 3` for 5m | warning | – |

## Recording Rules

```yaml
groups:
- name: auroraops.recording
  interval: 15s
  rules:
  - record: aurora:http_request_rate:1m
    expr: sum(rate(aurora_http_requests_total{route=~"tasks|task_item"}[1m]))
  - record: aurora:http_error_ratio:5m
    expr: |
      sum(rate(aurora_http_requests_total{route=~"tasks|task_item",status=~"5.."}[5m]))
      / clamp_min(sum(rate(aurora_http_requests_total{route=~"tasks|task_item"}[5m])), 0.001)
  - record: aurora:http_latency_p95:5m
    expr: |
      histogram_quantile(0.95,
        sum(rate(aurora_http_request_duration_seconds_bucket{route=~"tasks|task_item"}[5m])) by (le)
      )
```

## Grafana Dashboards

### AuroraOps · API SRE (`aurora-api-sre`)

Panels:
1. **Availability · 5 min** (stat) – 99.5% SLO, thresholds at 99.5%/99.9%
2. **Requests/s** (stat) – total HTTP throughput
3. **5xx/s** (stat) – error rate with thresholds
4. **Latency p95 · 2 min** (stat) – with 250ms/500ms thresholds
5. **Requests by route/status** (timeseries) – RED method
6. **Active alerts** (table) – `ALERTS{alertstate="firing"}`
7. **5xx % · SLO routes** (timeseries) – with 0.5% budget line
8. **Latency p50/p95/p99** (timeseries) – histogram quantiles
9. **Fault injection state** (state-timeline) – `aurora_demo_fault_active`
10. **Error budget remaining · 6h** (stat) – clamp_max(1 - errors/budget, 1)
11. **Build info** (table) – `aurora_build_info`
12. **Structured logs** (logs) – Loki `{namespace="aurora", app="aurora-api"}`

### AuroraOps · Platform & FinOps (`aurora-platform`)

Panels:
1. Node CPU, Memory %, Disk %, Pod count (stats)
2. CPU by mode, Memory/Swap %, Network, Disk usage (timeseries)
3. Pods by namespace, Container restarts (timeseries)
4. Argo CD sync/health status (state-timeline)
5. Component RSS memory (FinOps)
6. Loki logs for `namespace="aurora"`

## Burn Rate Math

**Fast burn** (2% error rate for 30s):
- 30-day budget: 0.5% of requests
- At 2% error rate: budget consumed in `0.5% / 2% * 30d = 0.75 days = 18 hours`
- Alert fires at 30s → ~1440x faster than budget exhaustion

**Slow burn** (0.6% error rate for 5m):
- Would consume budget in `0.5% / 0.6% * 30d = 25 days`
- Not alerted (below 2% threshold)

## Fault Injection for Testing

The landing page (`/`) includes a **Fault Lab** to validate alerts:

| Fault | Effect | Expected Alert |
|-------|--------|----------------|
| Latency | Adds 800ms to `/api/v1/tasks` | `AuroraApiHighLatency` (p95 > 500ms) |
| Error | Returns 503 on `/api/v1/tasks` | `AuroraApiHighErrorRate` (5xx > 20%) |

Both auto-expire (default 90s, max 5min). Metrics update in real time.

## Runbook Links

- [High Error Rate](runbooks/high-error-rate.md)
- [High Latency](runbooks/high-latency.md)
- [API Down](runbooks/api-down.md)
- [Node Memory High](runbooks/node-memory-high.md)
- [Disk Space Low](runbooks/disk-space-low.md)
- [Pod CrashLoop](runbooks/pod-crashloop.md)

## SLO Review Cadence

| Cadence | Action |
|---------|--------|
| Daily | `scripts/cost-status.sh` + check Grafana SLO panel |
| Weekly | Review error budget consumption, adjust thresholds if needed |
| Monthly | SLO report: actual vs target, incident count, MTTR |
| Quarterly | Retire/modify SLOs based on business requirements |

## Measuring SLO Compliance

```promql
# Availability (30d)
1 - (sum(increase(aurora_http_requests_total{route=~"tasks|task_item",status=~"5.."}[30d]))
   / clamp_min(sum(increase(aurora_http_requests_total{route=~"tasks|task_item"}[30d])), 0.001))

# Latency p95 (30d)
histogram_quantile(0.95,
  sum(rate(aurora_http_request_duration_seconds_bucket{route=~"tasks|task_item"}[30d])) by (le)
)
```

Target: Availability ≥ 0.995, Latency p95 ≤ 0.5s