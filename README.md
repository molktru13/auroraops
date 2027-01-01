# AuroraOps

![Go](https://img.shields.io/badge/Go-1.27-00ADD8?logo=go)
![Kubernetes](https://img.shields.io/badge/k3s-v1.37-326CE5?logo=kubernetes)
![Argo CD](https://img.shields.io/badge/ArgoCD-v3.6-EF7B4D?logo=argocd)
![Prometheus](https://img.shields.io/badge/Prometheus-v3.17-E6522C?logo=prometheus)
![Grafana](https://img.shields.io/badge/Grafana-13.4-F46800?logo=grafana)
![Loki](https://img.shields.io/badge/Loki-3.7-00A3E0?logo=grafana)
![Terraform](https://img.shields.io/badge/Terraform-1.11-7B42BC?logo=terraform)
![Azure](https://img.shields.io/badge/Azure-Student_Credit-0078D4?logo=microsoftazure)
![License](https://img.shields.io/badge/License-MIT-green)

**AuroraOps** is a production-grade, single-node Kubernetes observability and GitOps platform running on Azure for Students credit. It demonstrates end-to-end DevOps/SRE practices: infrastructure as code, GitOps deployment, application instrumentation, SLO-based alerting, and cost guardrails.

## Live URLs

| Service | URL | Access |
|---------|-----|--------|
| **AuroraOps API** | https://app.20-43-8-52.sslip.io | Public (HTTPS) |
| **Grafana** | https://grafana.20-43-8-52.sslip.io | Anonymous Viewer / `admin` + Key Vault secret |
| **Argo CD** | https://argocd.20-43-8-52.sslip.io | Read-only anonymous |

> All endpoints are served via **Caddy** with automatic TLS (Let's Encrypt) on the host VM, proxying to Kubernetes NodePort services.

## Architecture

```mermaid
flowchart TB
    subgraph Azure[Azure canadacentral]
        VM[Standard_B2als_v2\n2 vCPU / 4 GiB\nUbuntu 24.04]
        ACR[Container Registry Basic]
        KV[Key Vault Standard\nsoft-delete 7d, purge protection]
        PIP[Static Public IP]
        NSG[NSG: 22/6443 admin IP only\n80/443 public]
    end

    subgraph Host[VM Host]
        Caddy[Caddy 2.6\nTLS termination]
        K3s[k3s v1.37\n--disable traefik/servicelb/metrics-server/helm-controller]
    end

    subgraph K8s[Kubernetes Namespaces]
        Monitoring[monitoring]
        Aurora[aurora]
        ArgoCDNS[argocd]
    end

    Monitoring --> Prometheus[Prometheus v3.17]
    Monitoring --> Alertmanager[Alertmanager v0.35]
    Monitoring --> Grafana[Grafana 13.4]
    Monitoring --> Loki[Loki 3.7]
    Monitoring --> Promtail[Promtail 3.6]
    Monitoring --> NodeExporter[Node Exporter 1.13]
    Monitoring --> KSM[Kube State Metrics 2.21]

    Aurora --> AuroraAPI[Aurora API\nGo 1.27 + client_golang]
    Aurora --> LoadGen[Load Generator\ncurl synthetic traffic]

    ArgoCDNS --> ArgoCD[Argo CD v3.6\nApp-of-Apps pattern]

    Caddy -->|:30080| Grafana
    Caddy -->|:30081| AuroraAPI
    Caddy -->|:30082| ArgoCD

    GitHub[GitHub Actions\nOIDC federation] -->|docker push| ACR
    ArgoCD -->|git pull| GitHub
    ArgoCD -->|kubectl apply| K3s

    Terraform[Terraform Cloud/local] -->|plan/apply| Azure
```

## Key Features

- **Infrastructure as Code**: Terraform provisions VM, ACR, Key Vault, OIDC identity, budget alerts
- **GitOps**: Argo CD app-of-apps manages platform (observability) + application (Aurora API) from Git
- **Observability Stack**: Prometheus, Alertmanager, Grafana, Loki, Promtail, Node Exporter, kube-state-metrics
- **Application**: Go stdlib HTTP API with Prometheus metrics, JSON structured logs, fault injection lab
- **SLOs**: 99.5% availability, 500ms p95 latency with burn-rate alerting (30s windows)
- **Security**: OIDC to Azure (no secrets in Git), ACR admin disabled, repo-scoped pull token, Key Vault secrets, distroless non-root image
- **Cost Guardrails**: Budget alerts at 50/75/90% actual + 100% forecasted; `scripts/pause.sh` / `resume.sh` / `destroy.sh`

## Quick Start

```bash
# Prereqs: Azure CLI, Terraform, kubectl, Helm, Git
git clone https://github.com/molktru13/auroraops.git
cd auroraops

# 1. Configure Terraform variables (copy example and edit)
cp infra/terraform.tfvars.example infra/terraform.tfvars
# edit admin_source_ip, owner_email, github_repository

# 2. Provision Azure resources
cd infra && terraform init && terraform apply

# 3. Bootstrap cluster (Argo CD, secrets, app-of-apps)
cd .. && ./scripts/bootstrap.sh

# 4. Verify
./scripts/smoke-test.sh
./scripts/cost-status.sh
```

## Operational Scripts

| Script | Purpose |
|--------|---------|
| `scripts/bootstrap.sh` | Fetch kubeconfig, create namespaces, sync Key Vault secrets, install Argo CD via Helm, apply app-of-apps |
| `scripts/smoke-test.sh` | HTTP health checks + Kubernetes resource validation |
| `scripts/cost-status.sh` | Credit remaining, burn runway, MTD cost, budget status, VM power state |
| `scripts/pause.sh` | Deallocate VM (stops compute billing ~$0.042/hr) |
| `scripts/resume.sh` | Start VM and wait for API readiness |
| `scripts/destroy.sh` | Terraform destroy all resources (irreversible) |

## CI/CD Pipeline

`.github/workflows/ci.yml` runs on every push to `main`:

1. **App** – `gofmt`, `go vet`, `go test -race`, Gosec SAST (SARIF upload)
2. **Image** – Docker build, Trivy vulnerability scan (SARIF upload)
3. **Infra** – `terraform fmt/validate`, TFLint, Checkov (with `.checkov.yaml` suppressions)
4. **GitOps** – `kubectl kustomize` + `kubeconform` validation
5. **Deploy** (main only) – Azure OIDC login, build/push image to ACR, commit updated image tag to Git so Argo CD syncs

## SLO & Alerting

| SLO | SLI | Target | Alert | Window |
|-----|-----|--------|-------|--------|
| Availability | `/api/v1/tasks` 5xx ratio | 99.5% | `AuroraApiHighErrorRate` (critical) | 30s |
| Latency | `/api/v1/tasks` p95 | ≤ 500ms | `AuroraApiHighLatency` (warning) | 30s |
| Node Memory | Available / Total | > 6% | `AuroraNodeMemoryHigh` (warning) | 5m |
| Disk Space | Root fs free | > 15% | `AuroraNodeDiskSpaceLow` (warning) | 5m |
| Pod Restarts | Container restarts | < 3/10m | `AuroraPodCrashLooping` (warning) | 5m |

Alerts route to Alertmanager (blackhole receiver for demo; add Slack/email via Secret).

## Fault Injection Lab

The landing page (`/`) includes a **Fault Lab** to trigger:
- **Latency fault** – adds 800ms to `/api/v1/tasks` handlers
- **Error fault** – returns 503 on `/api/v1/tasks` handlers

Both auto-expire (default 90s, max 5min). Metrics and alerts update in real time.

## Cost Summary (BRL/USD)

| Component | SKU/Tier | Monthly (USD) | Monthly (BRL @ 5.38) |
|-----------|----------|---------------|----------------------|
| VM | Standard_B2als_v2 (2 vCPU/4 GiB) | ~$30.50 | ~R$ 164 |
| ACR | Basic | $5.00 | R$ 27 |
| Static Public IP | Standard | $3.65 | R$ 20 |
| OS Disk | 30 GiB SSD | ~$2.40 | R$ 13 |
| Key Vault | Standard (operations) | <$1.00 | <R$ 6 |
| **Total** | | **~$42.55** | **~R$ 230** |

Budget: **R$ 240/month** with alerts at 50/75/90% actual + 100% forecasted to `marcilio@workmail.com`.

**Credit runway**: ~37 days at full burn (2027-02-06). Use `scripts/pause.sh` to extend.

## Lessons Learned

- **1 GiB VM (Standard_B2ats_v2) is insufficient** for k3s + Argo CD + Prometheus + Grafana + Loki. Swap thrash, API timeouts, OOM kills. Upgraded to 4 GiB (Standard_B2als_v2) – stable.
- **NodePort + Caddy on host** works better than in-cluster Ingress for single-node TLS.
- **Argo CD metrics** require `metrics.enabled: true` on controller/server/repoServer; Service ports 8082/8083/8084.
- **Promtail on k3s/containerd**: file-based log discovery needs correct glob (`/var/log/pods/*/*/*.log`) or journal source.
- **Azure for Students credit** burns ~$1.40/day on this stack. Budget alerts + pause/resume scripts are essential.

## Documentation

- [Architecture](docs/architecture.md)
- [Cost & Budget](docs/cost.md)
- [SLOs & Alerting](docs/slo.md)
- [Security Model](docs/security.md)
- [Runbooks](docs/runbooks/)
- [Resume Bullets](docs/resume-bullets.md)

## License

MIT License – see [LICENSE](LICENSE).