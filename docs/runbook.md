# Runbook

## Remote state bootstrap (once per account)

State holds the cluster endpoint and OIDC issuer. It belongs in an encrypted,
locked backend — and the bucket must exist before it can hold its own state.

```bash
REGION=ca-central-1
BUCKET=robot-shop-tfstate-$(aws sts get-caller-identity --query Account --output text)

aws s3api create-bucket --bucket "$BUCKET" --region "$REGION" \
  --create-bucket-configuration LocationConstraint="$REGION"
aws s3api put-bucket-versioning --bucket "$BUCKET" \
  --versioning-configuration Status=Enabled
aws s3api put-bucket-encryption --bucket "$BUCKET" \
  --server-side-encryption-configuration \
  '{"Rules":[{"ApplyServerSideEncryptionByDefault":{"SSEAlgorithm":"AES256"}}]}'
aws s3api put-public-access-block --bucket "$BUCKET" \
  --public-access-block-configuration \
  BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true
```

Then add to `terraform/versions.tf`:

```hcl
backend "s3" {
  bucket       = "<the bucket above>"
  key          = "robot-shop/terraform.tfstate"
  region       = "ca-central-1"
  encrypt      = true
  use_lockfile = true   # S3 native locking; no DynamoDB table needed
}
```

## Common failures

### Pods `Pending`, PVCs `Pending`

The EBS CSI driver is missing or its IRSA role is wrong. Nothing in the cluster
can create the volume, and the error does not say so.

```bash
kubectl get pvc -n robot-shop
kubectl -n kube-system get pods -l app.kubernetes.io/name=aws-ebs-csi-driver
kubectl describe pvc <name> -n robot-shop   # events name the real cause
```

### Ingress has no ADDRESS

The ALB controller is not running, or subnets lack discovery tags.

```bash
kubectl -n kube-system logs deploy/aws-load-balancer-controller --tail=50
aws ec2 describe-subnets --filters "Name=vpc-id,Values=<vpc>" \
  --query 'Subnets[].{id:SubnetId,tags:Tags}'
```
Public subnets need `kubernetes.io/role/elb=1`. Terraform sets this; if the VPC
was made by hand, it is the usual cause.

### `shipping` in CrashLoopBackOff

Almost always the startup gate. The JVM needs up to three minutes; if
`startupSeconds` is too low the liveness probe kills it mid-boot forever.

```bash
kubectl logs deploy/shipping -n robot-shop --previous
```

### `kubectl drain` hangs

A PDB is blocking eviction — usually `minAvailable: 1` over a single replica.
CI asserts this cannot happen in this chart.

```bash
kubectl get pdb -n robot-shop
```

## Verifying a deploy

```bash
kubectl get pods -n robot-shop
kubectl run smoke -n robot-shop --rm -i --restart=Never \
  --image=curlimages/curl:8.10.1 -- \
  curl -sf http://catalogue:8080/products
```

Measure **after** the rollout completes, not during. Measuring mid-rollout
measures the old revision, which has previously made a correct fix look broken.

## Emergency: stop the bleeding

```bash
make down        # full teardown + verification
```

If that fails, the manual order matters — Ingress first, or the ALB is orphaned:

```bash
kubectl delete ingress robot-shop -n robot-shop
kubectl delete pvc --all -n robot-shop
terraform -chdir=terraform destroy -auto-approve
```
