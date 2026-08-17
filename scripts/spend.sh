#!/usr/bin/env bash
# What has this project actually cost, month to date?
#
# Cost Explorer data lags by up to 24 hours, so this answers "what have I been
# billed" and not "what is running right now". `make down` answers the second
# question, which is the one that stops the meter.
set -euo pipefail

REGION="${AWS_REGION:-ca-central-1}"
START=$(date -u +%Y-%m-01)
END=$(date -u +%Y-%m-%d)

echo "Spend for tag CostCenter=portfolio, ${START} to ${END}"
echo

# ce is only available in us-east-1 regardless of where resources live.
aws ce get-cost-and-usage \
  --region us-east-1 \
  --time-period "Start=${START},End=${END}" \
  --granularity MONTHLY \
  --metrics UnblendedCost \
  --filter '{"Tags":{"Key":"CostCenter","Values":["portfolio"]}}' \
  --query 'ResultsByTime[0].Total.UnblendedCost.Amount' \
  --output text 2>/dev/null \
  | awk '{printf "  month to date: $%.2f\n", $1}' \
  || echo "  (Cost Explorer unavailable - it must be enabled once in the console,
   and it can take 24h to populate after first use)"

echo
echo "Running right now:"
eks=$(aws eks list-clusters --region "$REGION" --query 'length(clusters)' --output text 2>/dev/null || echo 0)
if [ "$eks" = "0" ]; then
  echo "  no EKS cluster - the \$0.10/hour control plane charge is not running"
else
  echo "  $eks EKS cluster(s) - billing at ~\$0.22/hour all in"
  echo "  run 'make down' to stop it"
fi
