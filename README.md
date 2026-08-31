# Three-Tier E-Commerce Microservices on AWS EKS

[![CI](https://github.com/sadvi11/eks-ecommerce-microservices/actions/workflows/ci.yml/badge.svg)](https://github.com/sadvi11/eks-ecommerce-microservices/actions/workflows/ci.yml)
![Kubernetes](https://img.shields.io/badge/Kubernetes-1.31-326CE5?logo=kubernetes&logoColor=white)
![Terraform](https://img.shields.io/badge/Terraform-EKS%20from%20scratch-7B42BC?logo=terraform&logoColor=white)
![Helm](https://img.shields.io/badge/Helm-one%20templated%20topology-0F1689?logo=helm&logoColor=white)
![Auth](https://img.shields.io/badge/IAM-IRSA%20·%20no%20node--role%20creds-3ecca0)
![Cost](https://img.shields.io/badge/teardown-verified%20clean-2ea44f)
![License](https://img.shields.io/badge/License-MIT-green)

**8 application services across 5 languages, 2 databases, a cache and a message
broker** — deployed to Amazon EKS with Terraform and Helm, and re-verified end
to end on every single commit without an AWS account.

The application is [IBM's Stan's Robot Shop](https://github.com/instana/robot-shop),
an e-commerce demo used to exercise APM tooling. The application code is theirs.
**The infrastructure, the chart, the verification and the cost controls are the
work here.**

---

## Well-Architected review

Reviewed against the six pillars of the
[AWS Well-Architected Framework](https://docs.aws.amazon.com/wellarchitected/latest/framework/the-pillars-of-the-framework.html).
A review is a conversation about trade-offs, not a scorecard, so the gaps are
listed with the same weight as what is addressed.

| Pillar | What is implemented | Where it falls short |
|---|---|---|
| **Operational excellence** | Everything is code — Terraform for the cluster, one Helm chart for all 12 workloads. 21-step CI deploys the whole stack to a throwaway cluster on every commit, then **breaks it on purpose** and asserts recovery. CloudWatch log groups for the cluster, VPC and KMS. | No runbooks in this repo; the incident practice lives in [sre-incident-practice](https://github.com/sadvi11/sre-incident-practice). No dashboards defined as code. |
| **Security** | IRSA per ServiceAccount, so the EBS CSI driver and ALB controller hold their own roles rather than the node role holding both. Default security group locked to deny-all. VPC flow logs. KMS keys for secrets at rest. NetworkPolicy generated from the declared `dependsOn` graph, so allowed paths cannot drift from documented ones. Checkov in CI. Private node group. | No secrets manager integration — Kubernetes Secrets are base64, not encrypted by a KMS-backed provider. No image signing or admission control. No pod security admission policy enforced cluster-wide. |
| **Reliability** | Two availability zones. Managed node group with min/max/desired sizing. PodDisruptionBudgets **only for services that actually have redundancy** — a PDB on a single-replica service blocks node drains rather than protecting anything. `Recreate` for the ReadWriteOnce databases, because a rolling update deadlocks on a volume that attaches to one node. | **Single region, and no disaster recovery.** No stated RTO or RPO. The databases are single-instance with no backup or restore path — this is a demonstration topology, not a durable one. |
| **Performance efficiency** | Horizontal Pod Autoscaler configured. Requests and limits set per workload, so the scheduler places on real numbers. Cache tier separated from the application tier. | **No load testing, so the autoscaler thresholds are reasoned rather than measured.** No right-sizing evidence — the resource values are estimates. |
| **Cost optimization** | An AWS Budget defined in Terraform (`budget.tf`). A **nightly teardown workflow**, because the expensive failure mode of a learning cluster is forgetting it exists. CI runs against `kind` rather than EKS, so the test loop costs nothing. Single NAT gateway, deliberately — per-AZ NAT is correct for production and unjustifiable here. | No Spot capacity, no Savings Plan modelling, no per-namespace cost allocation. |
| **Sustainability** | Scale-to-need through the HPA, and the teardown means nothing runs idle overnight. | **Nothing deliberate.** No Graviton, no region selection on carbon intensity, no measurement. Listing this as addressed would be dishonest. |

**The honest summary:** strong on operational excellence and security, adequate on
reliability for what it is, weakest on sustainability and disaster recovery. The
single-region, no-backup posture is a deliberate scope decision for a portfolio
workload — but it is the first thing that would have to change before anything
like this ran for real, and pretending otherwise would be the kind of claim this
repository exists to argue against.

---

## What is actually proven, and by what

This is the part worth reading, because "I deployed it" is a claim and a
screenshot is not evidence.

| Claim | How it is proven | Where |
|---|---|---|
| All 12 workloads start and reach Ready | kind cluster in CI, `rollout status` on every one | [`ci.yml`](.github/workflows/ci.yml) |
| The tiers can actually talk to each other | Cross-tier smoke tests — presentation→application→data | same |
| **The cart survives a pod restart** | CI writes a key, **deletes the Redis pod**, asserts the key came back | same |
| Every workload is non-root, no privilege escalation, caps dropped | Rendered manifests parsed and asserted, all 13 | same |
| No PDB can permanently block a node drain | Asserted: every PDB covers a workload with ≥2 replicas | same |
| The ALB cannot be orphaned | Asserted: deletion protection is off | same |
| Terraform is valid and not misconfigured | `validate` + Checkov, failing build on findings | same |

**None of this needs an AWS account.** It runs on free GitHub runners against a
throwaway kind cluster, on every push. That matters: the usual version of this
project is verified once, screenshotted, and the cluster is deleted the same
day — after which nothing re-checks that it still works.


## What the pipeline actually prints

Real output from the [latest CI run](https://github.com/sadvi11/eks-ecommerce-microservices/actions).
Every commit stands the whole stack up on a throwaway cluster:

```console
deployment "cart"       successfully rolled out
deployment "catalogue"  successfully rolled out
deployment "dispatch"   successfully rolled out
deployment "mongodb"    successfully rolled out
deployment "mysql"      successfully rolled out
deployment "payment"    successfully rolled out
deployment "rabbitmq"   successfully rolled out
deployment "ratings"    successfully rolled out
deployment "shipping"   successfully rolled out
deployment "user"       successfully rolled out
deployment "web"        successfully rolled out
statefulset "redis"     successfully rolled out
```

Then it crosses the tier boundaries, because a pod being Ready only proves a
TCP port is open - not that presentation can reach application, or application
can reach data:

```console
presentation tier:
  web serves the storefront              ok
application tier:
  catalogue lists products               ok
  catalogue reaches mongodb              ok
  shipping reaches mysql                 ok
presentation -> application via web proxy:
  web proxies to catalogue               ok
```

And then the part that is a test rather than an assertion — it **deletes the
Redis pod** and checks the cart came back:

```console
wrote cart key, deleting the pod
pod "redis-0" deleted
after restart, cart key = '2-robots'
PERSISTENCE CONFIRMED: cart survived pod deletion
```

**Why that matters:** the reason Redis is a StatefulSet with a volume rather
than an in-process cache is precisely that a cart must survive a restart. If
that is the claim, the test has to actually restart it.


---

## Architecture

```mermaid
flowchart TB
    User(["User"]) --> ALB["AWS ALB<br/>Ingress Controller"]

    subgraph EKS["Amazon EKS — private node group, 2 AZs"]
        ALB --> WEB["<b>web</b> · nginx<br/>presentation tier"]

        subgraph APP["Application tier — 7 services, 5 languages"]
            CAT["catalogue<br/>Node.js"]
            USR["user<br/>Node.js"]
            CRT["cart<br/>Node.js"]
            SHP["shipping<br/>Java"]
            PAY["payment<br/>Python"]
            RAT["ratings<br/>PHP"]
            DSP["dispatch<br/>Go · queue consumer"]
        end

        subgraph DATA["Data tier"]
            MDB[("MongoDB<br/>catalogue, users")]
            SQL[("MySQL<br/>ratings, shipping")]
            RDS[("Redis · StatefulSet<br/>cart state")]
            MQ{{"RabbitMQ<br/>order queue"}}
        end

        WEB --> CAT & USR & CRT & SHP & PAY & RAT
        CAT --> MDB
        USR --> MDB & RDS
        CRT --> RDS & CAT
        SHP --> SQL & CRT
        RAT --> SQL & CAT
        PAY --> MQ & CRT & USR
        MQ --> DSP
    end

    linkStyle default stroke:#64748b,stroke-width:1.5px
    classDef default fill:#f8fafc,stroke:#64748b,stroke-width:2px,color:#0f172a
    classDef aws   fill:#fff7ed,stroke:#c2410c,stroke-width:3px,color:#7c2d12
    classDef data  fill:#ecfdf5,stroke:#047857,stroke-width:3px,color:#064e3b
    classDef k8s   fill:#eef2ff,stroke:#1d4ed8,stroke-width:3px,color:#1e3a8a
    classDef warn  fill:#fef3c7,stroke:#b45309,stroke-width:3px,color:#78350f
    class ALB aws
    class WEB k8s
    class MDB,SQL,RDS data
    class MQ warn
    style EKS fill:#eef2ff,stroke:#1d4ed8,stroke-width:3px,color:#1e3a8a
    style APP fill:#f1f5f9,stroke:#475569,stroke-width:2px,color:#0f172a
    style DATA fill:#ecfdf5,stroke:#047857,stroke-width:3px,color:#064e3b
```

**Presentation** takes user traffic and proxies inward. **Application** holds
the logic, one service per business capability, each independently deployable.
**Data** persists state. A change to `ratings` cannot break `payment`, which is
the entire argument for microservices over a monolith.

---

## Six decisions that differ from the usual version of this project

Each of these is a place where the obvious approach is wrong, or wrong for a
reason that only shows up later.

### 1. One templated topology, not 24 copy-pasted manifests

The whole service graph is data in [`values.yaml`](helm/robot-shop/values.yaml).
`templates/deployments.yaml` renders every workload from it.

With a file per service, the probe convention and security context are
duplicated 24 times and drift the moment one is edited — and nothing tells you.
Here it is defined once, and **CI asserts it holds for all 13 rendered
workloads**. The network policies are generated from the same `dependsOn` map
that wires the environment variables, so the network path and the application
config cannot disagree.

### 2. `startupProbe` — without it the Java service never starts

`shipping` is a JVM app that takes up to three minutes to boot. A liveness
probe alone kills it mid-startup, forever, and the symptom is a
`CrashLoopBackOff` caused entirely by health checking.

Liveness deliberately does **not** check downstream dependencies. A liveness
probe that fails when the database is slow restarts every replica — turning a
database blip into a self-inflicted outage.

### 3. PodDisruptionBudgets only where there is real redundancy

A PDB of `minAvailable: 1` on a **single-replica** Deployment makes the node
permanently undrainable — eviction would breach the budget, so `kubectl drain`
hangs and node upgrades stall indefinitely. An outage caused by a safety
feature. [CI asserts this cannot happen.](.github/workflows/ci.yml)

### 4. IRSA, not permissions on the node role

The EBS CSI driver and the ALB controller each assume a role scoped to one
ServiceAccount. Attaching those permissions to the node role instead — the
common shortcut — grants them to *every pod on that node*, so a compromised
frontend container inherits the storage driver's rights.

Same OIDC federation idea as the rest of [my portfolio](https://github.com/sadvi11),
applied inside the cluster.

### 5. `Recreate`, not `RollingUpdate`, for the databases

A ReadWriteOnce EBS volume attaches to one node. A rolling update deadlocks:
the new pod cannot start until the old one releases the volume, and the old one
is not terminated until the new one is Ready.

### 6. Teardown that verifies, because `terraform destroy` is not enough

The ALB is created by the in-cluster controller — **Terraform does not know it
exists**. Destroy the cluster first and the load balancer and its security group
are stranded: nothing references them, nothing deletes them, and they bill
~$18/month until somebody notices.

[`scripts/teardown.sh`](scripts/teardown.sh) deletes the Ingress first, waits
for the ALB to actually disappear, removes the PVCs (which `helm uninstall`
leaves behind as live EBS volumes), then destroys — **and then checks** for
surviving clusters, load balancers, NAT gateways, unattached volumes and idle
elastic IPs. It exits non-zero if anything is still billing.

---

## Cost — read this before running anything

```
EKS control plane   $73/mo   fixed, charged even with zero nodes
2x t3.large SPOT   ~$36/mo   (~$120 on-demand)
NAT gateway        ~$32/mo   + data processing
ALB                ~$18/mo
EBS (4x gp3)        ~$3/mo
                   -------
                   ~$162/mo left running  ·  ~$0.22/hour
```

**Build it, demo it, tear it down the same day: about $0.20.**
A $5 budget is roughly 22 hours of uptime — about twenty demo cycles.

Four independent guardrails, because the real risk is forgetting rather than
overspending on purpose:

| Guardrail | What it does |
|---|---|
| **AWS budget** | $5 scoped to this project's tag; alerts at 50% actual, **80% forecast**, 100% actual. The forecast alert fires on run rate, before the money is spent |
| **[Nightly teardown](.github/workflows/nightly-teardown.yml)** | Destroys everything daily at 07:00 UTC. Runs in GitHub's cloud, so it works with your laptop shut — worst case is ~1 day (~$5), not a forgotten week (~$37). No-op when nothing is deployed |
| **`make down`** | Verifies rather than assumes — checks for surviving clusters, ALBs, NAT gateways, unattached volumes and idle IPs |
| **`make spend`** | Month-to-date cost, plus what is running right now |

`make up` prints the hourly rate and refuses until you type `yes`. Nodes
default to **SPOT**. Full breakdown in [docs/cost.md](docs/cost.md).

**Or spend nothing at all:** `make kind-up` runs the entire 13-workload stack
locally on kind, using the same chart. That is what CI does on every commit.

---

## Run it

**Free — the whole stack on your laptop:**
```bash
make check      # helm lint, terraform validate — no AWS account
make kind-up    # 12 workloads on a local kind cluster
kubectl port-forward -n robot-shop svc/web 8080:8080
make kind-down
```

**On EKS — costs money:**
```bash
make cost       # know the number first
make up         # terraform apply + ALB controller  (~15 min)
make deploy     # helm install                      (~5 min)
kubectl get ingress -n robot-shop -w
make down       # destroy AND verify nothing survives
```

Prerequisites: `terraform` ≥1.9, `kubectl`, `helm` ≥3.16, `aws` CLI, and for the
free path, `kind`.

---

## Honest limits

Stated because a portfolio project that claims production-readiness and isn't
falls apart under the first real question.

- **The databases belong in RDS, DocumentDB, ElastiCache and Amazon MQ.**
  They run in-cluster here because the Kubernetes topology is the point of the
  exercise. Running your own stateful data layer on Kubernetes needs a reason,
  and "the tutorial did it" is not one. Backups, failover and version upgrades
  are all things a managed service does and this does not.
- **Single-replica databases.** No HA. A real topology is an operator or a
  managed service, not a higher replica count.
- **MySQL data is ephemeral.** Not a shortcut — the upstream image cannot take
  a persistent volume at its datadir. `mysqld --initialize` *creates*
  `/data/mysql`, so mounting a volume there makes it already exist and init
  aborts with `Errcode: 17 - File exists`; mounting anywhere else means the
  real datadir stays on the container filesystem and nothing persists. It
  re-seeds from the image on restart, which is acceptable for reference data
  and is another argument for RDS. MongoDB and Redis do persist, and CI proves
  Redis survives a pod restart.
- **NetworkPolicies are rendered and schema-validated but not enforced in CI** —
  kind's default CNI ignores them. They are real on EKS, where the VPC CNI
  enforces them.
- **No CI/CD per service.** Twelve components properly done means twelve
  pipelines; this repo deploys the chart. That is a deliberate scope line.
- **No service mesh, no distributed tracing.** Both are the obvious next step
  and neither is here.

---

## Why I built it

I operated a cloud-native 5G core at Nokia — containerised network functions on
Kubernetes and OpenStack, in carrier production against a 99.9% SLA, on-call.
The discipline that mattered there was never the deployment; it was validation
gates before every cutover and a rollback path that had actually been tested.

That is the discipline in this repo. The chart is straightforward. What took the
work was making the pipeline **prove** the stack comes up, prove the cart
survives a restart, prove no safety feature blocks a node drain, and prove the
teardown leaves nothing behind that bills.
