# Política de Segurança

## Versões Suportadas

| Versão | Suportada |
|--------|-----------|
| main   | ✅        |

## Reportando uma Vulnerabilidade

Se você descobrir uma vulnerabilidade de segurança, **não abra uma issue pública**.

Em vez disso, reporte privadamente para: **marcilio@workmail.com**

Inclua o máximo de detalhes possível:
- Descrição da vulnerabilidade
- Passos para reproduzir
- Impacto potencial
- Qualquer proof-of-concept (se seguro compartilhar)

Comprometemo-nos a:
- Confirmar recebimento em até 48 horas
- Fornecer atualização de status em até 7 dias
- Corrigir vulnerabilidades críticas em até 30 dias
- Creditar o reporter (se desejado) no changelog

## Medidas de Segurança Implementadas

### Infraestrutura (Azure)
- **OIDC Federation** (GitHub Actions → Azure): Sem segredos no repositório
- **ACR**: Admin desabilitado, token pull repo-scoped (`aurora-api` apenas)
- **Key Vault**: Purge protection, soft-delete 7d, network ACLs (apenas IP admin)
- **NSG**: SSH (22) e K8s API (6443) restritos a IP admin; 80/443 públicos

### Kubernetes (k3s)
- **Pod Security Standards: Restricted** em todos workloads
- **Non-root containers** (UID 65532/65534/472)
- **Read-only root filesystem** + `allowPrivilegeEscalation: false`
- **Capabilities dropped: ALL** + seccomp `RuntimeDefault`
- **Network policies** não implementadas (single-node, futuro: Calico/Cilium)

### Container Images
- **Multi-stage build**: `golang:1.27-alpine` → `gcr.io/distroless/static-debian12:nonroot`
- **Distroless**: Sem shell, sem package manager, superfície de ataque mínima
- **Non-root**: USER 65532
- **Build args**: `VERSION`, `COMMIT` embutidos via `-ldflags`

### CI/CD Security Gates
| Tool | Stage | Scope |
|------|-------|-------|
| Gosec | App job | SAST código Go (SARIF → GitHub Code Scanning) |
| Trivy | Image job | Vuln scan imagem (CRITICAL/HIGH apenas) |
| Checkov | Infra job | IaC Terraform (com `.checkov.yaml` suppressions) |
| TFLint | Infra job | Lint Terraform |
| kubeconform | GitOps job | Valida manifests K8s |

### Secrets Management
- **Zero segredos no Git**: OIDC para Azure, Key Vault para runtime
- **Bootstrap script**: Lê Key Vault → cria K8s secrets (`grafana-admin`, `acr-pull`)
- **Rotação**: `az keyvault secret set` + re-run `scripts/bootstrap.sh`

## Threat Model Resumo

| Ativo | Ameaça | Mitigação |
|-------|--------|-----------|
| Credenciais Azure | Vazamento via Git | OIDC Federation (sem secrets no repo) |
| Imagens container | Supply chain attack | Trivy CI, distroless runtime, ACR token scoped |
| K8s API | Acesso não autorizado | NSG restringe 6443 a IP admin; k3s TLS + client certs |
| Segredos app | Exposição logs/env | Key Vault → K8s secrets; nunca no Git/env vars |
| Rede | MITM / escuta | Caddy TLS 1.3 (Let's Encrypt); todo tráfego público HTTPS |
| Runtime | Container escape | Distroless non-root, read-only fs, caps dropped, seccomp |

## Contato

**Security Team**: marcilio@workmail.com

Para questões gerais de segurança (não vulnerabilidades), abra uma issue ou discussion no repositório.