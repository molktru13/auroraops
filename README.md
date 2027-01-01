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

**AuroraOps** é uma plataforma de observabilidade e GitOps Kubernetes single-node, nível produção, rodando no crédito Azure for Students. Demonstra práticas DevOps/SRE ponta-a-ponta: infraestrutura como código, deploy GitOps, instrumentação de aplicação, alertas baseados em SLO e guardrails de custo.

## URLs ao Vivo

| Serviço | URL | Acesso |
|---------|-----|--------|
| **AuroraOps API** | https://app.20-43-8-52.sslip.io | Público (HTTPS) |
| **Grafana (API SRE)** | https://grafana.20-43-8-52.sslip.io/d/aurora-api-sre/auroraops-c2b7-api-sre | Anônimo Viewer |
| **Grafana (Plataforma)** | https://grafana.20-43-8-52.sslip.io/d/aurora-platform/auroraops-c2b7-plataforma-and-finops | Anônimo Viewer |
| **Argo CD** | https://argocd.20-43-8-52.sslip.io | Somente leitura anônimo |

> Todos os endpoints são servidos via **Caddy** com TLS automático (Let's Encrypt) no host VM, fazendo proxy para serviços NodePort do Kubernetes.

## Arquitetura

```mermaid
flowchart TB
    subgraph Azure[Azure canadacentral]
        VM[Standard_B2als_v2\n2 vCPU / 4 GiB\nUbuntu 24.04]
        ACR[Container Registry Basic]
        KV[Key Vault Standard\nsoft-delete 7d, purge protection]
        PIP[IP Público Estático]
        NSG[NSG: 22/6443 apenas IP admin\n80/443 público]
    end

    subgraph Host[Host VM]
        Caddy[Caddy 2.6\nTLS termination]
        K3s[k3s v1.37\n--disable traefik/servicelb/metrics-server/helm-controller]
    end

    subgraph K8s[Namespaces Kubernetes]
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
    Aurora --> LoadGen[Load Generator\ncurl tráfego sintético]

    ArgoCDNS --> ArgoCD[Argo CD v3.6\nApp-of-Apps pattern]

    Caddy -->|:30080| Grafana
    Caddy -->|:30081| AuroraAPI
    Caddy -->|:30082| ArgoCD

    GitHub[GitHub Actions\nOIDC federation] -->|docker push| ACR
    ArgoCD -->|git pull| GitHub
    ArgoCD -->|kubectl apply| K3s

    Terraform[Terraform Cloud/local] -->|plan/apply| Azure
```

## Principais Funcionalidades

- **Infraestrutura como Código**: Terraform provisiona VM, ACR, Key Vault, identidade OIDC, alertas de orçamento
- **GitOps**: Argo CD app-of-apps gerencia plataforma (observabilidade) + aplicação (Aurora API) a partir do Git
- **Stack de Observabilidade**: Prometheus, Alertmanager, Grafana, Loki, Promtail, Node Exporter, kube-state-metrics
- **Aplicação**: API HTTP Go stdlib com métricas Prometheus, logs JSON estruturados, laboratório de injeção de falhas
- **SLOs**: 99.5% disponibilidade, 500ms p95 latência com alertas burn-rate (janelas de 30s)
- **Segurança**: OIDC para Azure (sem segredos no Git), ACR admin desabilitado, token pull repo-scoped, segredos Key Vault, imagem distroless non-root
- **Guardrails de Custo**: Alertas de orçamento em 50/75/90% real + 100% previsto; `scripts/pause.sh` / `resume.sh` / `destroy.sh`

## Início Rápido

```bash
# Pré-reqs: Azure CLI, Terraform, kubectl, Helm, Git
git clone https://github.com/molktru13/auroraops.git
cd auroraops

# 1. Configure variáveis Terraform (copie exemplo e edite)
cp infra/terraform.tfvars.example infra/terraform.tfvars
# edite admin_source_ip, owner_email, github_repository

# 2. Provisione recursos Azure
cd infra && terraform init && terraform apply

# 3. Bootstrap cluster (Argo CD, segredos, app-of-apps)
cd .. && ./scripts/bootstrap.sh

# 4. Verifique
./scripts/smoke-test.sh
./scripts/cost-status.sh
```

## Scripts Operacionais

| Script | Propósito |
|--------|-----------|
| `scripts/bootstrap.sh` | Baixa kubeconfig, cria namespaces, sincroniza segredos Key Vault, instala Argo CD via Helm, aplica app-of-apps |
| `scripts/smoke-test.sh` | Health checks HTTP + validação recursos Kubernetes |
| `scripts/cost-status.sh` | Crédito restante, runway de burn, custo MTD, status orçamento, estado VM |
| `scripts/pause.sh` | Desaloca VM (para billing compute ~$0.042/hr) |
| `scripts/resume.sh` | Inicia VM e aguarda API pronta |
| `scripts/destroy.sh` | Terraform destroy todos recursos (irreversível) |

## Pipeline CI/CD

`.github/workflows/ci.yml` roda a cada push na `main`:

1. **App** – `gofmt`, `go vet`, `go test -race`, Gosec SAST (upload SARIF)
2. **Imagem** – Docker build, Trivy vulnerability scan (upload SARIF)
3. **Infra** – `terraform fmt/validate`, TFLint, Checkov (com `.checkov.yaml` suppressions)
4. **GitOps** – `kubectl kustomize` + `kubeconform` validação
5. **Deploy** (apenas main) – Azure OIDC login, build/push imagem para ACR, commit tag de imagem atualizada no Git para Argo CD sincronizar

## SLO & Alerting

| SLO | SLI | Alvo | Alerta | Janela |
|-----|-----|------|--------|--------|
| Disponibilidade | `/api/v1/tasks` razão 5xx | 99.5% | `AuroraApiHighErrorRate` (critical) | 30s |
| Latência | `/api/v1/tasks` p95 | ≤ 500ms | `AuroraApiHighLatency` (warning) | 30s |
| Memória Nó | Disponível / Total | > 6% | `AuroraNodeMemoryHigh` (warning) | 5m |
| Espaço Disco | Root fs livre | > 15% | `AuroraNodeDiskSpaceLow` (warning) | 5m |
| Reinícios Pod | Reinícios container | < 3/10m | `AuroraPodCrashLooping` (warning) | 5m |

Alertas roteiam para Alertmanager (receiver blackhole para demo; adicione Slack/email via Secret).

## Laboratório de Injeção de Falhas

A landing page (`/`) inclui um **Fault Lab** para disparar:
- **Falha de latência** – adiciona 800ms aos handlers `/api/v1/tasks`
- **Falha de erro** – retorna 503 nos handlers `/api/v1/tasks`

Ambas auto-expiram (padrão 90s, máx 5min). Métricas e alertas atualizam em tempo real.

## Resumo de Custos (BRL/USD)

| Componente | SKU/Tier | Mensal (USD) | Mensal (BRL @ 5.38) |
|------------|----------|--------------|---------------------|
| VM | Standard_B2als_v2 (2 vCPU/4 GiB) | ~$30.50 | ~R$ 164 |
| ACR | Basic | $5.00 | R$ 27 |
| IP Público Estático | Standard | $3.65 | R$ 20 |
| Disco OS | 30 GiB SSD | ~$2.40 | R$ 13 |
| Key Vault | Standard (operações) | <$1.00 | <R$ 6 |
| **Total** | | **~$42.55** | **~R$ 230** |

Orçamento: **R$ 240/mês** com alertas em 50/75/90% real + 100% previsto para `marcilio@workmail.com`.

**Runway do crédito**: ~37 dias no burn total (2027-02-06). Use `scripts/pause.sh` para estender.

## Lições Aprendidas

- **VM 1 GiB (Standard_B2ats_v2) é insuficiente** para k3s + Argo CD + Prometheus + Grafana + Loki. Swap thrash, API timeouts, OOM kills. Upgrade para 4 GiB (Standard_B2als_v2) – estável.
- **NodePort + Caddy no host** funciona melhor que Ingress in-cluster para TLS single-node.
- **Métricas Argo CD** requerem `metrics.enabled: true` no controller/server/repoServer; portas Service 8082/8083/8084.
- **Promtail no k3s/containerd**: descoberta de logs baseada em arquivo precisa glob correto (`/var/log/pods/*/*/*.log`) ou source journal.
- **Crédito Azure for Students** gasta ~$1.40/dia nessa stack. Alertas de orçamento + scripts pause/resume são essenciais.

## Documentação

- [Arquitetura](docs/architecture.md)
- [Custos & Orçamento](docs/cost.md)
- [SLOs & Alerting](docs/slo.md)
- [Modelo de Segurança](docs/security.md)
- [Runbooks](docs/runbooks/)
- [Bullets para Currículo](docs/resume-bullets.md)

## Licença

Licença MIT – veja [LICENSE](LICENSE).