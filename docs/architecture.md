# Architecture Decision Records

## Overview

AuroraOps is a single-node Kubernetes platform running on an Azure VM (not AKS) to stay within the Azure for Students credit. The stack demonstrates production-grade GitOps, observability, and SRE practices on a budget.

## Key Decisions

### 1. Single-node k3s on Azure VM (not AKS)

**Context**: Azure Kubernetes Service (AKS) has a minimum node count and control plane cost that exceeds the student credit.

**Decision**: Run k3s on a single Ubuntu 24.04 VM (Standard_B2als_v2, 2 vCPU / 4 GiB).

**Trade-offs**:
- ✅ No control plane cost, full Kubernetes API
- ✅ Full control over k3s configuration (disabled components)
- ❌ No HA control plane, manual upgrades
- ❌ No Azure integration (load balancer, managed identities for pods)

**Mitigation**: GitOps (Argo CD) provides declarative recovery; VM can be recreated from Terraform in ~5 min.

### 2. VM SKU: Standard_B2als_v2 (4 GiB) over Standard_B2ats_v2 (1 GiB)

**Context**: Initial deployment on 1 GiB burstable VM (Standard_B2ats_v2) resulted in:
- Load average 6-7, 97-99% iowait
- 700 MB swap in use
- k3s API timeouts, pod OOM kills
- Argo CD controller + Prometheus + Grafana + Loki couldn't fit in memory

**Decision**: Upgrade to Standard_B2als_v2 (2 vCPU / 4 GiB, AMD EPYC, on-demand $0.0418/hr).

**Result**: Stable operation, ~2.8 GiB available, 0 swap usage under normal load.

### 3. Caddy on host for TLS termination

**Context**: In-cluster Ingress controllers (Traefik, NGINX) add memory overhead and complexity for single-node.

**Decision**: Run Caddy 2.6 on the host (Ubuntu apt), configure via cloud-init template. Caddy proxies to Kubernetes NodePort services (30080 Grafana, 30081 API, 30082 Argo CD).

**Benefits**:
- Automatic Let's Encrypt TLS (HTTP-01 on port 80, HTTPS on 443)
- No in-cluster certificate management
- Low memory footprint (~10 MB)
- Host-level access to NodePorts (no CNI/iptables complexity)

### 4. k3s Component Disabling

**Disabled components** (via `--disable` flag):
- `traefik` – replaced by host Caddy
- `servicelb` – not needed (NodePort + Caddy)
- `metrics-server` – Prometheus scrapes kubelet/cAdvisor directly
- `helm-controller` – Argo CD manages Helm releases

**Kubelet args**:
- `fail-swap-on=false` – allow swap as safety valve
- `eviction-hard=memory.available<64Mi` – aggressive eviction to protect node

### 5. Argo CD App-of-Apps Pattern

**Structure**:
```
argocd/
  app-of-apps.yaml  →  Application: aurora-platform (gitops/platform)
                      Application: aurora-api     (gitops/apps/aurora-api)
```

**Configuration** (gitops/argocd/values.yaml):
- Anonymous read-only UI (`users.anonymous.enabled=true`, `policy.default=role:readonly`)
- Insecure mode behind Caddy TLS (`server.insecure=true`)
- Metrics enabled on controller/server/repoServer (ports 8082/8083/8084)
- ApplicationSet controller scaled to 0 replicas (not used)
- Dex/Notifications disabled

### 6. Observability Stack

| Component | Version | Storage | Retention |
|-----------|---------|---------|-----------|
| Prometheus | v3.17.0 | PVC 1 GiB | 12h / 512 MB |
| Alertmanager | v0.35.1 | emptyDir | N/A (blackhole) |
| Grafana | 13.4.1 | PVC 512 MiB | Dashboards provisioned |
| Loki | 3.7.11 | PVC 1 GiB | 72h (TSDB filesystem) |
| Promtail | 3.6.11 | DaemonSet | Ships to Loki |
| Node Exporter | 1.13.1 | DaemonSet | Host metrics |
| kube-state-metrics | 2.21.0 | Deployment | Kubernetes object metrics |

**Promtail log discovery**: Static glob `/var/log/pods/*/*/*.log` matches k3s/containerd log layout (`/var/log/pods/{namespace}_{pod}_{uid}/{container}/*.log`).

### 7. Application: Aurora API

**Tech**: Go 1.27 stdlib + `github.com/prometheus/client_golang`

**Endpoints**:
- `GET /healthz` – liveness
- `GET /readyz` – readiness
- `GET /metrics` – Prometheus exposition
- `GET /api/v1/status` – version, commit, uptime, fault state
- `GET/POST/PATCH/DELETE /api/v1/tasks` – CRUD with in-memory store (capped at 200)
- `POST/GET /api/v1/demo/fault` – fault injection (latency/error, TTL 90s default, max 5m)

**Instrumentation**:
- RED metrics: `aurora_http_requests_total`, `aurora_http_request_duration_seconds`
- Fault state: `aurora_demo_fault_active{mode="latency|error"}`
- Task count: `aurora_tasks`
- Build info: `aurora_build_info{version,commit,go_version}`

**Image**: Multi-stage Dockerfile
- Build: `golang:1.27-alpine` with Go module cache
- Runtime: `gcr.io/distroless/static-debian12:nonroot` (no shell, no package manager)

### 8. Secret Management

**Terraform creates Key Vault secrets**:
- `grafana-admin-password` (random 24-char)
- `acr-pull-username` (repo-scoped token name)
- `acr-pull-password` (token password)

**Bootstrap script** reads from Key Vault and creates Kubernetes secrets:
- `monitoring/grafana-admin` → `admin-user`, `admin-password`
- `aurora/acr-pull` → docker-registry secret for ACR

**No secrets in Git**. GitHub Actions uses Azure OIDC federation for ACR push.

### 9. CI/CD Pipeline

**Trigger**: Push to `main` (PRs run validation only)

**Jobs**:
1. **App** – fmt, vet, test (race), Gosec SARIF
2. **Image** – Docker build, Trivy scan (SARIF)
3. **Infra** – Terraform fmt/validate, TFLint, Checkov
4. **GitOps** – Kustomize build + kubeconform
5. **Deploy** (main only) – OIDC login → ACR push → commit image tag → Argo CD sync

**OIDC Federation**: `repo:molktru13/auroraops:ref:refs/heads/main` → Managed Identity → `AcrPush` role on ACR.

### 10. Cost Guardrails

- **Budget**: R$ 240/month (~$44) with alerts at 50/75/90% actual + 100% forecasted
- **Scripts**: `pause.sh` (deallocate VM), `resume.sh` (start + wait), `destroy.sh` (Terraform destroy)
- **Credit runway**: ~37 days at full burn; `pause.sh` reduces to ~$0.36/day (disk + IP + ACR)

## Network Topology

```
Internet (80/443)
    │
    ▼
Azure NSG (admin IP → 22/6443; public → 80/443)
    │
    ▼
Static Public IP (20.43.8.52)
    │
    ▼
VM (10.42.1.4) ── Caddy (host) ──► NodePort 30080 (Grafana)
    │                              NodePort 30081 (Aurora API)
    │                              NodePort 30082 (Argo CD)
    │
    ▼
k3s (10.42.0.0/16) ── Services (ClusterIP/NodePort)
```

## Failure Domains & Recovery

| Failure | Detection | Recovery |
|---------|-----------|----------|
| VM host down | Azure health / missing heartbeat | `scripts/resume.sh` or Terraform re-apply |
| k3s API down | Prometheus `up{job="kubernetes"}` | VM reboot / k3s systemd restart |
| Argo CD out of sync | Application `Degraded` status | Auto-heal (selfHeal=true) or manual sync |
| ACR pull fails | Pod `ImagePullBackOff` | Check Key Vault secret + token expiry |
| Credit exhausted | Budget alert (90% actual) | `scripts/pause.sh` → `scripts/destroy.sh` |

## Future Improvements

- [ ] Add Loki compactor for longer retention
- [ ] Implement Alertmanager receivers (Slack/email/webhook)
- [ ] Add Kyverno/OPA policies for admission control
- [ ] Migrate to AKS when budget allows (HA control plane)
- [ ] Add distributed tracing (Tempo/Jaeger)
- [ ] Implement cluster-api for VM lifecycle management