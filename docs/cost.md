# Cost

The number nobody puts in the README, which is why people leave these clusters
running and find out at month end.

## Run rate

| Component | Monthly | Hourly | Note |
|---|---:|---:|---|
| EKS control plane | $73.00 | $0.10 | Fixed. Charged with **zero** nodes running |
| 2x t3.large SPOT | ~$36 | ~$0.05 | On-demand is ~$120/mo |
| NAT gateway | ~$32 | ~$0.045 | Plus $0.045/GB processed |
| ALB | ~$18 | ~$0.025 | Plus LCU charges |
| EBS 4x gp3 | ~$3 | — | 6 GB total |
| CloudWatch logs | ~$2 | — | 7-day retention |
| **Total** | **~$164** | **~$0.22** | |

**Same-day build, demo and teardown: about $2.**

## The four things that actually cost money

**1. The control plane is unavoidable.** $73/month whether or not a single pod
runs. Scaling nodes to zero does not help. The only lever is not having the
cluster — which is why teardown is automated rather than left to discipline.

**2. SPOT is a 70% saving and is correct here.** Every workload is stateless or
backed by an EBS volume that outlives the node. Multiple instance types are
listed so one capacity pool going unavailable doesn't take the node group.
SPOT would be wrong for a production data tier — one more reason the databases
belong in RDS.

**3. NAT is the quiet one.** $32/month plus per-GB processing, and image pulls
go through it. One NAT gateway, not one per AZ: per-AZ is right for production
and a poor trade for a demo. A VPC endpoint for ECR would cut the data charge
if this ran continuously.

**4. Orphans outlive everything.** An unattached EBS volume, an idle NAT, an
ALB the controller never deleted — each bills indefinitely and none appear in
`terraform state`. `make down` checks for all five categories and exits
non-zero if any survived.

## Cutting it further

| Change | Saves | Cost of the change |
|---|---:|---|
| Single node instead of two | ~$18/mo | No redundancy at all |
| `NodePort` instead of ALB | ~$18/mo | No TLS, no path routing |
| Public subnets, no NAT | ~$32/mo | Nodes directly internet-reachable — **don't** |
| Scale nodes to 0 overnight | ~$18/mo | Control plane still bills |
| **Tear it down** | **~$164/mo** | Rebuild takes ~20 minutes |

The last row is the only one that matters for a portfolio project. Everything
here is codified — `make up` rebuilds it in about twenty minutes.

## Staying under $5

$5 is roughly **22 hours** of cluster uptime. That is about twenty full
build-demo-teardown cycles, or one forgotten weekend. The budget is not the
constraint; forgetting is.

| | |
|---|---|
| Build, look around, tear down | **~$0.20** |
| Left up overnight (12h) | **~$2.60** |
| Left up one full day | **~$5.30 - the whole budget** |
| Left up a week | **~$37** |

Four layers, so no single one has to work:

**1. AWS budget alert.** Set `budget_alert_email` and Terraform creates a $5
budget scoped to `CostCenter=portfolio`, alerting at 50% actual, **80%
forecast** and 100% actual. The forecast alert is the one that matters - it
fires on run rate, so a cluster still up on day two triggers it before the
money is gone rather than after.

**2. Nightly teardown.** `.github/workflows/nightly-teardown.yml` destroys
everything at 07:00 UTC daily. It runs in GitHub's cloud, so it works with
your laptop shut. Worst case exposure becomes about one day (~$5) instead of
however long until somebody notices. It is a no-op when nothing is deployed,
so leaving it on costs nothing. Set repository variable `KEEP_ALIVE=true` to
pause it for a demo - and unset it afterwards, because it warns but obeys.

**3. `make down` verifies.** It does not trust `terraform destroy`. It checks
for surviving clusters, ALBs, NAT gateways, unattached volumes and idle IPs,
and exits non-zero if any remain.

**4. `make spend`.** Month-to-date cost for this project's tag, plus whether
anything is running right now.

### The honest risk

The one thing none of this prevents is deploying and then losing internet
access for a week. If that worries you, do not run `make up` at all - `make
kind-up` runs the entire stack locally for free, and it is the same chart.

## Guardrails in this repo

- `make cost` prints the run rate before anything is provisioned
- `make up` requires typing `yes`
- SPOT is the default
- Log retention is 7 days, not the default forever
- `estimated_monthly_cost_usd` is a Terraform output, visible at plan time
- Everything is tagged `CostCenter=portfolio` — unattributable spend never gets
  cleaned up
- `make down` verifies rather than assumes
