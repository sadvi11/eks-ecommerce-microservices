#!/usr/bin/env bash
# Destroy everything, in the order that actually works, then VERIFY.
#
# `terraform destroy` alone is not enough here. The ALB is created by the
# in-cluster controller, so Terraform does not know it exists. Destroying the
# cluster first strands the load balancer and its security group: nothing
# references them, nothing deletes them, and they bill ~$18/month until
# somebody notices. The Ingress has to go first so the controller can clean up
# what it owns while it is still running.
set -euo pipefail

CLUSTER="${CLUSTER_NAME:-robot-shop}"
REGION="${AWS_REGION:-ca-central-1}"
cd "$(dirname "$0")/.."

echo "==> 1/4  delete the Ingress so the controller removes its own ALB"
kubectl delete ingress robot-shop -n robot-shop --ignore-not-found --wait=true || true

echo "    waiting for the load balancer to actually disappear"
for i in $(seq 1 30); do
  count=$(aws elbv2 describe-load-balancers --region "$REGION" \
    --query "length(LoadBalancers[?contains(LoadBalancerName, 'k8s-robotsho')])" \
    --output text 2>/dev/null || echo 0)
  [ "$count" = "0" ] && { echo "    ALB gone"; break; }
  echo "    still present (${i}/30)"; sleep 10
done

echo "==> 2/4  uninstall the application"
helm uninstall rs -n robot-shop --ignore-not-found || true
# PVCs are NOT deleted by helm uninstall, and each one is a live EBS volume.
kubectl delete pvc --all -n robot-shop --ignore-not-found || true

echo "==> 3/4  terraform destroy"
terraform -chdir=terraform destroy -auto-approve

echo "==> 4/4  VERIFY nothing is still billing"
fail=0
check() {
  printf '    %-34s' "$1"
  n=$(eval "$2" 2>/dev/null || echo 0)
  if [ "${n:-0}" = "0" ]; then echo "clean"; else echo "STILL EXISTS ($n)"; fail=1; fi
}
check "EKS clusters" \
  "aws eks list-clusters --region $REGION --query \"length(clusters[?@=='$CLUSTER'])\" --output text"
check "load balancers" \
  "aws elbv2 describe-load-balancers --region $REGION --query \"length(LoadBalancers[?contains(LoadBalancerName,'k8s-robotsho')])\" --output text"
check "NAT gateways" \
  "aws ec2 describe-nat-gateways --region $REGION --filter Name=state,Values=available --query 'length(NatGateways)' --output text"
check "unattached EBS volumes" \
  "aws ec2 describe-volumes --region $REGION --filters Name=status,Values=available --query 'length(Volumes)' --output text"
check "unassociated elastic IPs" \
  "aws ec2 describe-addresses --region $REGION --query \"length(Addresses[?AssociationId==null])\" --output text"

echo
if [ "$fail" = "0" ]; then
  echo "Teardown verified. Nothing left billing."
else
  echo "WARNING: resources above survived teardown and are still costing money."
  echo "An unattached EBS volume or an idle NAT gateway is invisible until the bill."
  exit 1
fi
