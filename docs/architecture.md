# Architecture Notes

## Why three tiers

**Presentation** (`web`, nginx) takes user traffic. **Application** (7 services)
holds the logic. **Data** (MongoDB, MySQL, Redis, RabbitMQ) persists state.

The value is the boundary. A change to `ratings` cannot break `payment`,
because they share no process and no database. In a monolith, any change means
regression-testing everything — which is the entire argument, and it is about
blast radius rather than elegance.

## Why five languages

Node.js, Java, Python, PHP, Go. Not a recommendation — a demonstration. The
point is that the platform does not care: each service is a container with a
port and a health check. That uniformity is what Kubernetes buys, and it is why
polyglot microservices are operationally tractable at all.

## Why each data store

| Store | Holds | Why this one |
|---|---|---|
| MongoDB | catalogue, users | Document shape fits product data with varying attributes |
| MySQL | ratings, shipping | Relational, and shipping does real joins on geography |
| Redis | cart contents | **Must survive a pod restart** — hence a data store, not an in-process cache |
| RabbitMQ | order queue | Decouples checkout from fulfilment; `dispatch` consumes asynchronously |

The Redis one is the interesting decision. An in-process cache is faster and
loses the cart when the pod restarts — for an e-commerce cart that is a lost
sale. So: a StatefulSet with a volume, and **CI proves it** by deleting the pod
and asserting the key came back.

## What is deliberately wrong for production

**The data tier should not be in this cluster.** MongoDB → DocumentDB, MySQL →
RDS, Redis → ElastiCache, RabbitMQ → Amazon MQ. Managed services give backups,
failover, patching and point-in-time recovery — none of which exist here.

They are in-cluster because the Kubernetes topology is what this project is
demonstrating. That is a legitimate reason for a demo and not a legitimate
reason for production, and the distinction should be stated rather than left
for an interviewer to find.

**Single-replica databases.** No HA. Real HA is an operator or a managed
service, not a higher replica count — replicating MySQL by scaling a Deployment
produces two independent databases, not a cluster.

## Failure modes this design handles

| Failure | What happens |
|---|---|
| A pod dies | Deployment reschedules; readiness keeps traffic off until Ready |
| A node dies | `topologySpreadConstraints` mean replicas are on different nodes |
| An AZ dies | Node group spans 2 AZs |
| Slow database | Liveness does not check dependencies, so pods are not restarted |
| Node drain during upgrade | PDBs hold minimum availability — and only where replicas ≥ 2 |
| Redis pod restart | Volume persists; cart survives |
| **Region failure** | **Not handled.** Single region. Would need cross-region replication and DNS failover |

## Where this came from

The validation-gate structure is how carrier network upgrades work, which is
what I did at Nokia on 5G core — health validation between waves, and a
rollback path tested rather than assumed. On a live carrier network a failed
cutover drops real calls, so "deploy and check the dashboard" is not a method.

That is why CI here asserts invariants instead of checking that `helm template`
exited zero.
