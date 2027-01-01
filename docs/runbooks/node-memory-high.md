# Runbook: Node Memory High (AuroraNodeMemoryHigh)

## Alert
- **Name**: `AuroraNodeMemoryHigh`
- **Severity**: Warning
- **Condition**: Available memory < 6% of total for 5 minutes
- **Expression**: `(1 - node_memory_MemAvailable_bytes / node_memory_MemTotal_bytes) > 0.94`

## Impact
- Risk of OOM kills
- Pod evictions
- Swap thrashing (3 GiB swap configured as safety valve)
- Degraded performance across all workloads

## Diagnosis

### 1. Check Current Memory
```bash
kubectl top nodes
free -h  # on VM via SSH
```

### 2. Check Top Consumers
```bash
# Per pod
kubectl top pods -A --sort-by=memory | head -20

# Per container (prometheus)
max by (job) (process_resident_memory_bytes{job=~"prometheus|alertmanager|grafana|loki|argocd-.*|aurora-api"})
```

### 3. Check Swap Usage
```bash
# On VM
swapon --show
free -h
# Prometheus
(1 - node_memory_SwapFree_bytes / clamp_min(node_memory_SwapTotal_bytes, 1)) * 100
```

### 4. Common Causes
| Cause | Indicators |
|-------|------------|
| Prometheus retention too high | `prometheus` pod > 500MB, check `--storage.tsdb.retention` |
| Loki compactor not running | `loki` pod growing, check retention config |
| Argo CD repo server cache | `argocd-repo-server` high memory, check `--repo.get` concurrency |
| Grafana dashboard rendering | `grafana` high memory, check concurrent users |
| Memory leak in app | `aurora-api` growing, check `GOMEMLIMIT` |
| k3s control plane | `k3s` process high, check etcd size |

## Resolution

### 1. Reduce Prometheus Retention
```bash
# Edit gitops/platform/prometheus.yaml
# --storage.tsdb.retention.time=6h
# --storage.tsdb.retention.size=256MB
# Commit + push → Argo CD sync
```

### 2. Reduce Loki Retention
```yaml
# gitops/platform/loki.yaml
limits_config:
  retention_period: 24h  # was 72h
```

### 3. Limit Argo CD Repo Server
```yaml
# gitops/argocd/values.yaml
repoServer:
  resources:
    limits:
      memory: 192Mi  # was 256Mi
```

### 3. Set GOMEMLIMIT on App
```yaml
# Already set in deployment
env:
- name: GOMEMLIMIT
  value: "80MiB"
```

### 4. Emergency: Restart Heavy Consumers
```bash
kubectl -n monitoring rollout restart deployment/prometheus
kubectl -n monitoring rollout restart deployment/loki
kubectl -n argocd rollout restart deployment/argocd-repo-server
```

### 5. Emergency: Clear Swap (requires VM reboot)
```bash
# On VM via SSH
sudo swapoff -a && sudo swapon -a
# Or reboot VM
./scripts/pause.sh && ./scripts/resume.sh
```

## Verification
1. Node available memory > 15%
2. Swap usage < 10%
3. `AuroraNodeMemoryHigh` clears
4. No OOM kills in `dmesg`

## Prevention
- Monitor `scripts/cost-status.sh` includes memory %
- Set `GOMEMLIMIT` on all Go services
- Configure Prometheus/Loki retention for disk + memory
- Use `scripts/pause.sh` overnight to reset state

## Related
- [Disk Space Low Runbook](disk-space-low.md)
- [Pod CrashLoop Runbook](pod-crashloop.md)