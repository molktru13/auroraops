# Security Model

## Threat Model

| Asset | Threat | Mitigation |
|-------|--------|------------|
| Azure credentials | Leak via Git | OIDC federation – no secrets in repo |
| Container images | Supply chain attack | Trivy scan in CI, distroless runtime, ACR repo-scoped pull token |
| Kubernetes API | Unauthorized access | NSG restricts 6443 to admin IP; k3s TLS + client certs |
| Application secrets | Exposure in logs/env | Key Vault → K8s secrets; never in Git/env vars |
| Network | MITM / eavesdropping | Caddy TLS 1.3 (Let's Encrypt); all public traffic HTTPS |
| Runtime | Container escape | Distroless non-root, read-only fs, dropped capabilities, seccomp |
| Data | Exfiltration | No persistent data (in-memory demo); logs to Loki only |

## Identity & Access

### Azure → GitHub OIDC Federation

```
GitHub Actions (repo:molktru13/auroraops:ref:refs/heads/main)
         │
         ▼
Azure AD Workload Identity Federation
         │
         ▼
Managed Identity: auroraops-github (client_id: 69d37591-9d3b-4615-857e-3c02f48954f9)
         │
         ▼
Role Assignment: AcrPush on ACR (scope: registry)
```

- **No client secrets**, **no service principal passwords** in GitHub
- Token lifetime: ~15-60 min (Azure AD default)
- Subject claim validated: `repo:molktru13/auroraops:ref:refs/heads/main`
- **Numeric subject also registered** (`repo:molktru13@284982221/auroraops@1520575646:ref:refs/heads/main`) for GitHub's alternative format

### ACR Access

| Principal | Permission | Scope |
|-----------|------------|-------|
| GitHub Actions (OIDC) | `AcrPush` | Entire registry |
| k3s node (repo-scoped token) | `repositories/aurora-api/content/read` | `aurora-api` only |
| Admin (Azure AD) | `AcrPush`, `AcrPull`, `AcrDelete` | Full |

- **Admin user disabled** (`admin_enabled = false`)
- **Repo-scoped pull token** – least privilege for k3s node
- Token stored in Key Vault → K8s `docker-registry` secret (`aurora/acr-pull`)

### Key Vault

| Secret | Purpose | Expiry |
|--------|---------|--------|
| `grafana-admin-password` | Grafana admin login | 2027-06-30 |
| `acr-pull-username` | ACR repo-scoped token name | 2027-06-30 |
| `acr-pull-password` | ACR token password | 2027-06-30 |

- **Soft delete**: 7 days
- **Purge protection**: Enabled
- **Network ACLs**: Default deny, bypass AzureServices, allow admin IP (`190.11.213.184/32`)
- **RBAC**: Not enabled (using access policies for bootstrap script)

## Network Security

```
Internet
    │
    ▼
Azure NSG (auroraops-nsg)
    ├── Inbound 22 (SSH)     → Source: 190.11.213.184/32 (admin IP)
    ├── Inbound 6443 (k3s)   → Source: 190.11.213.184/32 (admin IP)
    ├── Inbound 80 (HTTP)    → Source: * (Let's Encrypt HTTP-01)
    ├── Inbound 443 (HTTPS)  → Source: * (Application traffic)
    └── Outbound *           → Allow (Azure services, container registries)
```

- **No public access to 6443** except admin IP
- **Caddy on host** terminates TLS, proxies to NodePorts (30080/30081/30082)
- **NodePorts not exposed publicly** – only reachable via Caddy on host

## Kubernetes Hardening

### Pod Security Standards (Restricted)

All Deployments/DaemonSets enforce:
```yaml
securityContext:
  runAsNonRoot: true
  runAsUser: 65532/65534  # non-root
  runAsGroup: 65532/65534
  seccompProfile:
    type: RuntimeDefault
  fsGroup: 65534  # for PVCs
containers:
  securityContext:
    allowPrivilegeEscalation: false
    readOnlyRootFilesystem: true
    capabilities:
      drop: ["ALL"]
```

| Component | runAsUser | Notes |
|-----------|-----------|-------|
| Aurora API | 65532 | Non-root, distroless |
| Loadgen | 65534 | `curlimages/curl` |
| Prometheus | 65534 | |
| Alertmanager | 65534 | |
| Grafana | 472 | Official image default |
| Loki | 10001 | |
| Promtail | 0 | Needs host /var/log read |
| Node Exporter | 65534 | HostPath volumes |
| kube-state-metrics | 65534 | |
| Argo CD | 999 | Official Helm chart default |

**Promtail exception**: Runs as root (UID 0) to read `/var/log/pods` (owned by root:root, 750). Mitigated by read-only rootfs, dropped caps, seccomp.

### Network Policies

Not implemented (single-node, no CNI network policy enforcement). Future: add Calico/Cilium for pod-to-pod encryption and policy.

### Admission Control

Not implemented. Future: Kyverno/OPA for:
- Disallow privileged containers
- Require read-only rootfs
- Enforce resource limits
- Block latest tags

## Container Image Security

### Build Pipeline

```dockerfile
# Build stage
FROM golang:1.27-alpine AS build
# ... go build with -trimpath -ldflags="-s -w"

# Runtime stage
FROM gcr.io/distroless/static-debian12:nonroot
COPY --from=build /out/aurora-api /aurora-api
USER nonroot:nonroot
```

**Security properties**:
- **Distroless**: No shell, no package manager, minimal attack surface
- **Non-root**: `USER nonroot:nonroot` (UID 65532)
- **Static binary**: No dynamic linker dependencies
- **Build args**: `VERSION`, `COMMIT` embedded via `-ldflags`

### CI Scanning

| Tool | Stage | Scope | Output |
|------|-------|-------|--------|
| Gosec | CI (App job) | Source code (SAST) | SARIF → GitHub Code Scanning |
| Trivy | CI (Image job) | Container image (vuln) | SARIF → GitHub Code Scanning |
| Checkov | CI (Infra job) | Terraform (IaC) | CLI (suppressed via `.checkov.yaml`) |
| TFLint | CI (Infra job) | Terraform (lint) | CLI |

**Trivy config**: `severity: CRITICAL,HIGH`, `ignore-unfixed: true`, `scanners: vuln` (no secrets scan in image)

## Secrets in CI/CD

| Secret | Location | Access |
|--------|----------|--------|
| Azure OIDC | GitHub Actions (OIDC) | `id-token: write` permission |
| ACR credentials | Never in CI | OIDC → Managed Identity → ACR |
| Key Vault secrets | Never in CI | Bootstrap script reads via Azure CLI |
| GitHub Token | `GITHUB_TOKEN` (auto) | Push image tag commit (`[skip ci]`) |

## Compliance & Auditing

### Azure Activity Log

All control-plane operations logged to Azure Activity Log (retention 90 days):
- VM start/stop/deallocate
- ACR push/pull
- Key Vault secret access
- NSG rule changes
- Budget alert fires

### Kubernetes Audit

k3s audit logging not enabled (single-node, verbose). Future: enable audit policy to log:
- Secret access
- ConfigMap changes
- Pod exec/attach
- RBAC changes

### Git History

All infrastructure and application changes tracked in Git:
- Terraform plans/applies (manual, not in CI)
- Image tag updates (automated via CI `[skip ci]`)
- Manifest changes (PR review required)

## Incident Response

### Compromised GitHub Token

1. Revoke token in GitHub Settings → Developer settings
2. Rotate Azure Managed Identity credentials (not needed – OIDC uses federated cred)
3. Check ACR push logs for unauthorized images
4. Re-run CI to verify OIDC still works

### Compromised ACR Token

1. `az acr token delete --name auroraops-pull-token --registry auroraopsacrfcva4`
2. Terraform re-apply creates new token
3. Update Key Vault secret (`acr-pull-password`)
4. Re-run `scripts/bootstrap.sh` to update K8s secret

### Compromised Key Vault Secret

1. `az keyvault secret set --vault-name auroraops-kv-fcva4 --name grafana-admin-password --value $(openssl rand -base64 24)`
2. Re-run `scripts/bootstrap.sh` to update K8s secret
3. Grafana pods restart with new password

### Suspected Container Escape

1. `scripts/pause.sh` – immediately deallocate VM
2. `scripts/destroy.sh` – full teardown
3. Review Azure Activity Log for anomalous API calls
4. Rotate all credentials (GitHub, Azure, ACR)

## Security Checklist (Pre-Deploy)

- [ ] Admin IP updated in `terraform.tfvars` (`admin_source_ip`)
- [ ] Owner email valid for budget alerts (`owner_email`)
- [ ] GitHub repo matches `github_repository` variable
- [ ] SSH public key exists at `~/.ssh/auroraops.pub`
- [ ] No secrets in `infra/terraform.tfvars` (use `.tfvars.example`)
- [ ] `.checkov.yaml` suppressions reviewed and justified
- [ ] Trivy/Gosec baselines acceptable (no new CRITICAL/HIGH)
- [ ] Budget alerts email (`marcilio@workmail.com`) reachable
- [ ] `scripts/destroy.sh` tested in dry-run mode

## References

- [Azure Workload Identity Federation](https://learn.microsoft.com/en-us/entra/workload-id/workload-identity-federation)
- [ACR Repository-scoped Permissions](https://learn.microsoft.com/en-us/azure/container-registry/container-registry-repository-scoped-permissions)
- [k3s Hardening Guide](https://docs.k3s.io/security/hardening)
- [Pod Security Standards](https://kubernetes.io/docs/concepts/security/pod-security-standards/)
- [Distroless Images](https://github.com/GoogleContainerTools/distroless)