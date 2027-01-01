# Runbook: API Down (AuroraApiDown)

## Alert
- **Name**: `AuroraApiDown`
- **Severity**: Critical
- **SLO**: Availability
- **Condition**: `up{job="aurora-api"} == 0` for 1 minute

## Impact
- All API endpoints unreachable
- Health checks fail
- Argo CD shows `Degraded` for `aurora-api` application

## Diagnosis

### 1. Check Pod Status
```bash
kubectl -n aurora get pods -l app=aurora-api
kubectl -n aurora describe pod -l app=aurora-api
```

### 2. Check Events
```bash
kubectl -n aurora get events --sort-by='.lastTimestamp' | tail -20
```

### 3. Common Causes
| Cause | Indicator |
|-------|-----------|
| ImagePullBackOff | `ErrImagePull` / `ImagePullBackOff` in events |
| OOMKilled | `OOMKilled` in container status, `dmesg | grep -i oom` |
| CrashLoopBackOff | `CrashLoopBackOff` status, check logs |
| Node pressure | Node `NotReady`, `MemoryPressure`, `DiskPressure` |
| Config error | Application logs show panic/config error |

### 4. Check Image Pull
```bash
# If ImagePullBackOff
kubectl -n aurora get secret acr-pull -o yaml
# Verify token in Key Vault
az keyvault secret show --vault-name auroraops-kv-fcva4 --name acr-pull-password
```

## Resolution

### ImagePullBackOff
1. Verify ACR token not expired (Key Vault secret `acr-pull-password`)
2. Re-run bootstrap: `./scripts/bootstrap.sh` (syncs secrets)
3. Force pod restart: `kubectl -n aurora rollout restart deployment/aurora-api`

### OOMKilled
1. Check memory limits: `kubectl -n aurora get deployment aurora-api -o yaml | grep -A 10 resources`
2. Increase memory limit (edit via Argo CD or Git)
3. Check for memory leaks in application logs

### CrashLoopBackOff
1. Check logs: `kubectl -n aurora logs deployment/aurora-api --previous --tail=100`
2. Fix configuration or code
3. Deploy fix via Git push

### Node Pressure
```bash
kubectl get nodes -o wide
kubectl top nodes
# If node NotReady, check k3s
systemctl status k3s
# If DiskPressure, clean up
kubectl -n monitoring get pvc
# Delete old Prometheus data if needed
```

## Verification
1. Pod status `Running` and `Ready`
2. `up{job="aurora-api"} == 1`
3. `curl https://app.20-43-8-52.sslip.io/healthz` returns 200
4. Argo CD `aurora-api` shows `Synced/Healthy`

## Escalation
- If unresolved in 10 min: `scripts/pause.sh` to preserve credit
- Page owner: `marcilio@workmail.com`

## Related
- [Image Pull Issues](https://kubernetes.io/docs/tasks/configure-pod-container/pull-image-private-registry/)
- [Node Pressure](https://kubernetes.io/docs/concepts/scheduling-eviction/node-pressure-eviction/)