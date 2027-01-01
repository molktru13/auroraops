# Cost & Budget Management

## Azure for Students Credit

- **Initial credit**: $100 USD
- **Remaining**: $51.36 USD (as of 2027-01-01)
- **Expiration**: 2027-03-14T16:29:13Z
- **Billing currency**: BRL (R$ 5.38/USD average)

## Monthly Cost Breakdown

| Resource | SKU/Tier | Hourly (USD) | Monthly (USD) | Monthly (BRL) |
|----------|----------|--------------|---------------|---------------|
| Virtual Machine | Standard_B2als_v2 (2 vCPU/4 GiB) | $0.0418 | $30.50 | R$ 164.09 |
| Container Registry | Basic | – | $5.00 | R$ 26.90 |
| Static Public IP | Standard | $0.005 | $3.65 | R$ 19.64 |
| OS Disk | 30 GiB Premium SSD (P4) | $0.0033 | $2.40 | R$ 12.91 |
| Key Vault | Standard (operations) | – | <$1.00 | <R$ 5.38 |
| **Total** | | | **~$42.55** | **~R$ 228.92** |

> Prices are Azure on-demand rates for Canada Central (2027). Student credit covers 100% until exhaustion.

## Budget Configuration

```hcl
# Terraform: infra/budget.tf
resource "azurerm_consumption_budget_resource_group" "main" {
  amount     = 240  # BRL
  time_grain = "Monthly"

  notification { threshold = 50,  threshold_type = "Actual" }
  notification { threshold = 75,  threshold_type = "Actual" }
  notification { threshold = 90,  threshold_type = "Actual" }
  notification { threshold = 100, threshold_type = "Forecasted" }
}
```

**Alerts** sent to `marcilio@workmail.com` at:
- 50% (R$ 120) – heads up
- 75% (R$ 180) – action recommended
- 90% (R$ 216) – urgent
- 100% forecasted – imminent exhaustion

## Credit Runway

| Scenario | Daily Burn | Runway (from $51.36) |
|----------|------------|----------------------|
| VM running 24/7 | ~$1.40 | ~37 days (to ~2027-02-06) |
| VM paused (deallocated) | ~$0.36 | ~143 days |
| VM destroyed | $0 | Infinite |

**Recommendation**: Run `scripts/pause.sh` overnight/weekends. Use `scripts/cost-status.sh` daily.

## Cost Status Script

```bash
./scripts/cost-status.sh
```

Output includes:
- Remaining credit (from Consumption lots API)
- Estimated days to zero at current burn
- Month-to-date cost (Cost Management API, may lag)
- Budget consumption vs. R$ 240 limit
- VM power state

## Cost Optimization Log

| Date | Action | Savings |
|------|--------|---------|
| 2027-01-01 | Initial 1 GiB VM (Standard_B2ats_v2) | – |
| 2027-01-01 | Upgraded to 4 GiB (Standard_B2als_v2) | Stability > cost |
| 2027-01-01 | Disabled AKS, used k3s on VM | ~$73/mo saved vs AKS |
| 2027-01-01 | ACR Basic (not Premium) | ~$0.17/hr saved |
| 2027-01-01 | No Load Balancer (Caddy on host) | ~$18/mo saved |
| 2027-01-01 | Prometheus 12h/512MB retention | Disk + memory saved |
| 2027-01-01 | Loki 72h retention, TSDB filesystem | Disk saved vs boltdb |

## Emergency Procedures

### Credit at 90% (R$ 216)
1. Run `scripts/pause.sh` immediately
2. Review workload – can demo run on paused VM?
3. If demo window active, accept risk; otherwise `scripts/destroy.sh`

### Credit Exhausted
- Azure blocks new paid resources
- Existing resources may be stopped
- Run `scripts/destroy.sh` to clean up and avoid debt

### Unexpected Spike
```bash
# Check current burn
./scripts/cost-status.sh

# Pause immediately
./scripts/pause.sh

# Investigate: Azure Cost Management → Cost Analysis → Daily granularity
```

## Historical Burn Rate

| Period | Avg Daily (USD) | Notes |
|--------|-----------------|-------|
| Week 1 | $1.42 | Initial deployment, Argo CD sync loops |
| Projected | $1.35–1.40 | Steady state: VM + ACR + IP + Disk |

## Billing Currency Notes

- Subscription billing currency: **BRL**
- Credit denominated in **USD** ($100 initial)
- Conversion rate varies monthly (API returns `exchangeRate` and `exchangeRateMonth`)
- Budget set in BRL (R$ 240) to match billing currency
- `scripts/cost-status.sh` normalizes to USD for runway calculation

## Tags for Cost Allocation

All Terraform resources tagged:
```hcl
tags = {
  project     = "auroraops"
  environment = "demo"
  managed_by  = "terraform"
  repository  = "molktru13/auroraops"
  owner       = "marcilio@workmail.com"
}
```

Enables filtering in Azure Cost Management by `project:auroraops`.