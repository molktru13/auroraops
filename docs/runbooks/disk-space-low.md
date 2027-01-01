# Runbook: Disk Space Low (AuroraNodeDiskSpaceLow)

## Alert
- **Name**: `AuroraNodeDiskSpaceLow`
- **Severity**: Warning
- **Condition**: Root filesystem < 15% free for 5 minutes
- **Expression**: `node_filesystem_avail_bytes{mountpoint="/",fstype!~"tmpfs|overlay"} / node_filesystem_size_bytes{mountpoint="/",fstype!~"tmpfs|overlay"} < 0.15`

## Impact
- New pods cannot start (no space for container images/layers)
- Logs cannot be written
- Prometheus/Loki/Grafana PVCs cannot expand
- k3s/containerd may fail

## Diagnosis

### 1. Check Disk Usage
```bash
# On VM
df -h /
df -h /var/lib/rancher/k3s  # k3s data
df -h /var/lib/containerd   # containerd images
```

### 2. Check PVC Usage
```bash
kubectl -n monitoring get pvc
kubectl -n monitoring exec deployment/prometheus -- df -h /prometheus
kubectl -n monitoring exec deployment/loki -- df -h /loki
kubectl -n monitoring exec deployment/grafana -- df -h /var/lib/grafana
```

### 3. Common Causes
| Cause | Location | Fix |
|-------|----------|-----|
| Prometheus retention | `/prometheus` (PVC) | Reduce retention time/size |
| Loki retention | `/loki` (PVC) | Reduce retention, enable compactor |
| Container images | `/var/lib/containerd` | `crictl rmi --prune` |
| k3s etcd | `/var/lib/rancher/k3s/server/db` | Defrag etcd, reduce history |
| Grafana dashboards | `/var/lib/grafana` (PVC) | Clean old snapshots |
| Container logs | `/var/log/pods` | Log rotation (containerd handles) |

## Resolution

### 1. Reduce Prometheus Retention
```yaml
# gitops/platform/prometheus.yaml
args:
  - --storage.tsdb.retention.time=6h
  - --storage.tsdb.retention.size=256MB
# Push → Argo CD sync → Prometheus restarts
```

### 2. Reduce Loki Retention
```yaml
# gitops/platform/loki.yaml
limits_config:
  retention_period: 24h
chunk_store_config:
  max_look_back_period: 24h
```

### 3. Prune Container Images
```bash
# On VM via SSH
sudo crictl rmi --prune
# Or delete unused images
sudo crictl images | awk 'NR>1 {print $3}' | xargs sudo crictl rmi
```

### 4. Clean Grafana Data
```bash
kubectl -n monitoring exec deployment/grafana -- rm -rf /var/lib/grafana/snapshots/*
kubectl -n monitoring exec deployment/grafana -- rm -rf /var/lib/grafana/plugins/*
```

### 5. Defrag etcd (k3s)
```bash
# On VM via SSH
sudo systemctl stop k3s
sudo etcdctl --endpoints=https://127.0.0.1:2379 --cacert=/var/lib/rancher/k3s/server/tls/etcd/server-ca.crt --cert=/var/lib/rancher/k3s/server/tls/etcd/server-client.crt --key=/var/lib/rancher/k3s/server/tls/etcd/server-client.key defrag
sudo systemctl start k3s
```

### 6. Emergency: Resize Disk (requires VM resize)
```bash
# Azure Portal → VM → Disks → OS Disk → Increase size
# Then on VM:
sudo growpart /dev/sda 1
sudo resize2fs /dev/sda1
```

## Verification
1. Root fs free > 20%
2. All PVCs have space
3. `AuroraNodeDiskSpaceLow` clears
4. New pods can start

## Prevention
- Monitor via `scripts/cost-status.sh` (includes disk %)
- Set retention policies on all stateful components
- Schedule weekly `crictl rmi --prune` via cron
- Alert at 15% gives ~2-3 days buffer

## Related
- [Node Memory High Runbook](node-memory-high.md)
- [Pod CrashLoop Runbook](pod-crashloop.md)