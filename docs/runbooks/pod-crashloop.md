# Runbook: Pod CrashLoop (AuroraPodCrashLooping)

## Alert
- **Name**: `AuroraPodCrashLooping`
- **Severity**: Warning
- **Condition**: Container restarts > 3 in 10 minutes for 5 minutes
- **Expression**: `increase(kube_pod_container_status_restarts_total[10m]) > 3`

## Impact
- Service disruption (pod not Ready)
- Argo CD shows `Degraded` for affected application
- Load balancer removes pod from endpoints

## Diagnosis

### 1. Identify Affected Pod
```bash
kubectl get pods -A --field-selector=status.phase!=Running
kubectl get pods -A -o jsonpath='{range .items[*]}{.metadata.namespace}/{.metadata.name} {.status.containerStatuses[*].restartCount}{"\n"}{end}' | awk '$2 > 3'
```

### 2. Check Logs
```bash
# Current logs
kubectl -n <namespace> logs <pod> --tail=100

# Previous container (before last restart)
kubectl -n <namespace> logs <pod> --previous --tail=100
```

### 3. Check Events
```bash
kubectl -n <namespace> describe pod <pod> | tail -30
```

### 4. Common Causes by Component

| Component | Common Causes |
|-----------|---------------|
| **aurora-api** | Config error, port conflict, OOM, image pull fail |
| **loadgen** | Transient network, API down |
| **prometheus** | Retention config, disk full, OOM |
| **loki** | Compactor error, retention, S3 config (not used) |
| **grafana** | Database migration, plugin error, PVC perm |
| **promtail** | Log path mismatch, permission, journal missing |
| **argocd-*** | Redis connection, repo auth, resource limits |
| **node-exporter** | HostPath permission, kernel version |

## Resolution

### aurora-api
```bash
# Check logs
kubectl -n aurora logs deployment/aurora-api --previous --tail=100

# Common fixes:
# 1. ImagePullBackOff → ./scripts/bootstrap.sh (syncs ACR secret)
# 2. OOMKilled → increase memory limit in gitops/apps/aurora-api/deployment.yaml
# 3. Config error → check env vars, fix in Git
# 4. Port conflict → check NodePort 30081 not in use
```

### prometheus
```bash
# Check retention flags
kubectl -n monitoring get deployment prometheus -o yaml | grep -A 20 args
# Reduce retention if OOM
# --storage.tsdb.retention.time=6h --storage.tsdb.retention.size=256MB
```

### loki
```bash
# Check retention
kubectl -n monitoring get deployment loki -o yaml | grep -A 5 retention
# Reduce: limits_config.retention_period: 24h
```

### grafana
```bash
# Check PVC permissions
kubectl -n monitoring exec deployment/grafana -- ls -la /var/lib/grafana
# Fix: ensure runAsUser: 472, fsGroup: 472 in deployment
```

### promtail
```bash
# Check log path
kubectl -n monitoring logs daemonset/promtail --tail=50
# Verify glob: /var/log/pods/*/*/*.log matches k3s layout
```

### argocd-repo-server
```bash
# Check repo credentials
kubectl -n argocd logs deployment/argocd-repo-server --tail=50
# Check GitHub token / SSH key in argocd-secret
```

### argocd-application-controller
```bash
# Check resource limits
kubectl -n argocd get statefulset argocd-application-controller -o yaml | grep -A 10 resources
# Increase memory if OOM
```

## Verification
1. Pod status `Running` and `Ready` (1/1)
2. Restart count stable (no new restarts for 10 min)
3. `AuroraPodCrashLooping` clears
4. Argo CD application `Synced/Healthy`

## Prevention
- Set appropriate `resources.limits.memory` with `GOMEMLIMIT=0.8*limit`
- Configure liveness/readiness probes with adequate `initialDelaySeconds`
- Use `restartPolicy: Always` (default) with backoff
- Monitor restart rate via `kube_pod_container_status_restarts_total`

## Escalation
- If multiple components crashing: check node health (`kubectl top nodes`, `dmesg`)
- If systemic: `scripts/pause.sh` → investigate → `scripts/resume.sh`
- Page owner: `marcilio@workmail.com`

## Related
- [Node Memory High Runbook](node-memory-high.md)
- [API Down Runbook](api-down.md)
- [Disk Space Low Runbook](disk-space-low.md)