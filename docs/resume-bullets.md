# Resume Bullets – AuroraOps

Tailored for **DevOps Engineer / Cloud Engineer / SRE** roles. Pick bullets matching the job description.

---

## Infrastructure & Cloud (Azure, Terraform)

- **Provisioned end-to-end Azure infrastructure** (VM, VNet/NSG, Static IP, ACR, Key Vault, Budget) using **Terraform 1.11** with remote state, `tflint`/`Checkov` gates in CI, and drift detection via `terraform plan` in pipeline.
- **Optimized VM SKU selection** after real-world measurement: downgraded from AKS to single-node **k3s on Standard_B2als_v2 (2 vCPU/4 GiB)** after 1 GiB burstable SKU thrashed (97% iowait, 700 MB swap, API timeouts); documented trade-offs in ADR.
- **Implemented Azure OIDC federation** for GitHub Actions → ACR pushes (no secrets in repo); configured repo-scoped pull token for k3s node (least privilege).
- **Designed Key Vault secret lifecycle**: Terraform generates Grafana password + ACR pull token; bootstrap script syncs to K8s secrets; purge protection + 7-day soft delete + network ACLs (admin IP only).
- **Built cost guardrails**: Monthly budget (R$ 240) with alerts at 50/75/90% actual + 100% forecasted; operational scripts (`pause.sh`/`resume.sh`/`destroy.sh`) to extend student credit runway (~37 days full burn → ~140 days paused).

---

## Kubernetes & GitOps (k3s, Argo CD, Kustomize)

- **Deployed production-grade k3s** on Ubuntu 24.04 with hardened flags (`--disable traefik/servicelb/metrics-server/helm-controller`, `fail-swap-on=false`, eviction-hard tuning) via cloud-init.
- **Implemented Argo CD App-of-Apps** pattern: platform (observability stack) + application (Aurora API) managed declaratively from Git; anonymous read-only UI for recruiters; metrics enabled on controller/server/repoServer for Prometheus scraping.
- **Authored Kustomize bases/overlays** for all components (Prometheus, Grafana, Loki, Promtail, Node Exporter, kube-state-metrics, Alertmanager, Aurora API + load generator); validated via `kubeconform` in CI.
- **Configured NodePort services + host Caddy** for TLS termination (Let's Encrypt, automatic HTTPS) avoiding in-cluster Ingress controller overhead on single node.
- **Tuned resource requests/limits + `GOMEMLIMIT`** for all Go services (Prometheus, Loki, Grafana, Argo CD, Aurora API) to fit 4 GiB node; set `GOMEMLIMIT=0.8*limit` to prevent OOM.

---

## Observability & SRE (Prometheus, Grafana, Loki, Alertmanager)

- **Built full observability stack**: Prometheus v3.17 (12h/512MB retention), Alertmanager v0.35 (blackhole receiver), Grafana 13.4 (provisioned datasources + 2 dashboards), Loki 3.7 (TSDB, 72h retention), Promtail 3.6 (CRI log pipeline), Node Exporter, kube-state-metrics.
- **Defined SLOs with burn-rate alerting**: Availability 99.5% (5xx ratio), Latency p95 ≤ 500ms; alerts fire at 2% error rate / p95 > 500ms for 30s (multi-window, multi-burn-rate).
- **Created 2 Grafana dashboards** (API SRE + Platform/FinOps) with RED metrics, error budget remaining, fault injection state, Argo CD sync status, component RSS (FinOps), structured logs via Loki.
- **Implemented fault injection lab** in API (`/api/v1/demo/fault`): latency (+800ms) and error (503) modes with TTL; validates alerts end-to-end from landing page.

---

## Application Development (Go, Docker, Security)

- **Developed Aurora API in Go 1.27** (stdlib + `client_golang`): RESTful task CRUD, `/healthz`/`/readyz`, Prometheus metrics, JSON structured logs (slog), fault injection, embedded SPA landing page.
- **Built secure multi-stage Docker image**: `golang:1.27-alpine` build → `gcr.io/distroless/static-debian12:nonroot` runtime; non-root UID 65532, read-only rootfs, dropped capabilities, static binary.
- **Integrated security scanning in CI**: Gosec (SAST, SARIF), Trivy (image vuln scan, CRITICAL/HIGH only), Checkov (IaC), TFLint (Terraform); all gates block merge on findings.

---

## CI/CD & Automation (GitHub Actions)

- **Designed monorepo pipeline** (`.github/workflows/ci.yml`): parallel jobs for App, Image, Infra, GitOps validation; deploy job on `main` pushes (OIDC → ACR push → Git tag update → Argo CD sync).
- **Implemented GitOps deploy pattern**: CI commits updated image tag (`aurora-api:<sha>`) to `gitops/apps/aurora-api/deployment.yaml` with `[skip ci]`; Argo CD auto-syncs within 3 min.
- **Enforced policy-as-code**: `terraform fmt/validate`, `tflint --format compact`, `checkov --config-file .checkov.yaml`, `kubeconform -strict`, `gofmt/go vet/go test -race`, Trivy `CRITICAL,HIGH` gate.

---

## Cost & Operational Excellence

- **Built operational toolkit**: `bootstrap.sh` (cluster init), `smoke-test.sh` (HTTP + K8s validation), `cost-status.sh` (credit runway, MTD cost, budget, VM state), `pause.sh`/`resume.sh`/`destroy.sh` (lifecycle).
- **Measured real-world burn rate**: ~$1.35–1.40/day (VM + ACR Basic + Static IP + Disk) on Standard_B2als_v2; documented lessons from 1 GiB → 4 GiB upgrade.
- **Implemented budget alerts** via Azure Consumption API at 50/75/90% actual + 100% forecasted to email; `cost-status.sh` normalizes USD/BRL for runway calc.

---

## One-Liner Summary

> **Designed and operates AuroraOps** – a live, single-node k3s platform on Azure (Standard_B2als_v2) demonstrating Terraform IaC, Argo CD GitOps, Prometheus/Grafana/Loki observability, SLO-based alerting (99.5% availability, 500ms p95), Go API with fault injection, distroless containers, OIDC-secured CI/CD, and student-credit cost guardrails – all deployed from Git, visible at `https://app.20-43-8-52.sslip.io`.

---

## STAR Format Examples

### Situation: Student credit burning too fast on 1 GiB VM
**Task**: Stabilize platform within $44/mo budget
**Action**: Measured 1 GiB SKU thrashing (97% iowait, swap storms); upgraded to Standard_B2als_v2 (4 GiB); tuned `GOMEMLIMIT`/retention on all Go services; added budget alerts + pause/resume scripts
**Result**: Stable 24/7 operation at ~$1.40/day; 37-day credit runway; documented ADR for SKU decision

### Situation: No secrets allowed in GitHub repo
**Task**: Secure CI/CD to Azure without storing credentials
**Action**: Configured Azure AD Workload Identity Federation (OIDC) for GitHub Actions → Managed Identity → `AcrPush` role; repo-scoped ACR pull token for k3s node; Key Vault for runtime secrets; bootstrap script syncs at cluster init
**Result**: Zero secrets in Git; CI passes secret scanning; ACR admin disabled; least-privilege pull token

### Situation: Need SLO visibility for demo
**Task**: Show burn-rate alerting and error budgets to recruiters
**Action**: Defined 99.5% availability / 500ms p95 SLOs; created Prometheus recording rules + multi-window burn-rate alerts (30s fast burn); built 2 Grafana dashboards (API SRE + Platform/FinOps) with error budget remaining, fault injection state, component RSS; added fault injection lab on landing page
**Result**: Live demo validates alerts in real time; dashboards public at `grafana.20-43-8-52.sslip.io` (anonymous Viewer)

---

## Keywords for ATS

Azure, Terraform, Kubernetes, k3s, Argo CD, GitOps, Prometheus, Grafana, Loki, Alertmanager, Go, Docker, GitHub Actions, OIDC, Key Vault, ACR, SLO, SLI, Error Budget, Burn Rate, Distroless, Pod Security Standards, Cost Optimization, Infrastructure as Code, Observability, Site Reliability Engineering