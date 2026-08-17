#!/usr/bin/env bash
# Install the AWS Load Balancer Controller after `terraform apply`.
#
# Terraform creates the IAM role and the OIDC trust; this attaches the Helm
# release to it. Kept separate because a Helm release inside Terraform makes
# `terraform destroy` unreliable - it can remove the role while the controller
# is still trying to delete the ALB it owns, and the load balancer is orphaned
# and bills forever.
set -euo pipefail

CLUSTER="${CLUSTER_NAME:-robot-shop}"
REGION="${AWS_REGION:-ca-central-1}"

cd "$(dirname "$0")/.."
ROLE_ARN=$(terraform -chdir=terraform output -raw alb_controller_role_arn)
VPC_ID=$(terraform -chdir=terraform output -raw vpc_id)

echo "cluster : $CLUSTER"
echo "region  : $REGION"
echo "role    : $ROLE_ARN"

aws eks update-kubeconfig --region "$REGION" --name "$CLUSTER"

kubectl -n kube-system create serviceaccount aws-load-balancer-controller \
  --dry-run=client -o yaml | kubectl apply -f -
kubectl -n kube-system annotate serviceaccount aws-load-balancer-controller \
  "eks.amazonaws.com/role-arn=$ROLE_ARN" --overwrite

helm repo add eks https://aws.github.io/eks-charts >/dev/null 2>&1 || true
helm repo update >/dev/null

helm upgrade --install aws-load-balancer-controller eks/aws-load-balancer-controller \
  -n kube-system \
  --set "clusterName=$CLUSTER" \
  --set serviceAccount.create=false \
  --set serviceAccount.name=aws-load-balancer-controller \
  --set "region=$REGION" \
  --set "vpcId=$VPC_ID" \
  --wait

echo
echo "waiting for the controller to be ready - deploying the Ingress before"
echo "this is up produces an Ingress with no address and no explanation"
kubectl -n kube-system rollout status deploy/aws-load-balancer-controller --timeout=5m
echo "ready."
