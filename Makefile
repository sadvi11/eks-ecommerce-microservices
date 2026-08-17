# Local and CI workflow. `make check` is everything that costs nothing.
SHELL := /bin/bash
CHART := helm/robot-shop
REGION ?= ca-central-1

.PHONY: help
help:
	@grep -E '^[a-zA-Z_-]+:.*?## .*$$' $(MAKEFILE_LIST) \
	  | awk 'BEGIN{FS=":.*?## "}{printf "  \033[36m%-22s\033[0m %s\n",$$1,$$2}'

# --- free -------------------------------------------------------------------
.PHONY: lint
lint: ## helm lint + terraform fmt/validate (no AWS account needed)
	helm lint $(CHART)
	terraform -chdir=terraform fmt -check -recursive
	terraform -chdir=terraform init -backend=false >/dev/null && \
	terraform -chdir=terraform validate

.PHONY: template
template: ## Render manifests for both value sets
	@helm template rs $(CHART) --set eks.enabled=true

.PHONY: kind-up
kind-up: ## Full stack on a local kind cluster - free
	kind create cluster --name robot-shop --image kindest/node:v1.31.0
	kubectl create namespace robot-shop
	helm install rs $(CHART) -n robot-shop -f $(CHART)/values-ci.yaml --wait --timeout 20m
	@echo "port-forward with: kubectl port-forward -n robot-shop svc/web 8080:8080"

.PHONY: kind-down
kind-down: ## Delete the kind cluster
	kind delete cluster --name robot-shop

.PHONY: check
check: lint ## Everything that can be verified without spending money

# --- costs money ------------------------------------------------------------
.PHONY: cost
cost: ## Print the run-rate before you build anything
	@echo "EKS control plane   \$$73/mo  (fixed, charged even with zero nodes)"
	@echo "2x t3.large SPOT    ~\$$36/mo  (~\$$120 on-demand)"
	@echo "NAT gateway         ~\$$32/mo  + data processing"
	@echo "ALB                 ~\$$18/mo"
	@echo "EBS (4x gp3)        ~\$$3/mo"
	@echo "                    ---------"
	@echo "                    ~\$$162/mo left running, ~\$$0.22/hour"
	@echo ""
	@echo "Build it, demo it, tear it down the same day: about \$$2."
	@echo "See docs/cost.md."

.PHONY: up
up: ## Create the EKS cluster (COSTS MONEY - read docs/cost.md)
	@echo "This provisions billable AWS infrastructure (~\$$0.22/hour)."
	@read -p "Type yes to continue: " ok && [ "$$ok" = "yes" ]
	terraform -chdir=terraform init
	terraform -chdir=terraform apply -auto-approve
	./scripts/bootstrap-addons.sh

.PHONY: deploy
deploy: ## Deploy the app to EKS
	kubectl create namespace robot-shop --dry-run=client -o yaml | kubectl apply -f -
	helm upgrade --install rs $(CHART) -n robot-shop --set eks.enabled=true --wait --timeout 20m
	@echo "ALB takes 2-3 minutes to become active:"
	@echo "  kubectl get ingress -n robot-shop -w"

.PHONY: down
down: ## Tear everything down AND verify nothing is still billing
	./scripts/teardown.sh
