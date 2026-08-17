terraform {
  required_version = ">= 1.9"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.70"
    }
    tls = {
      source  = "hashicorp/tls"
      version = "~> 4.0"
    }
    kubernetes = {
      source  = "hashicorp/kubernetes"
      version = "~> 2.33"
    }
  }
  # Remote state is deliberately not configured here. State for this stack
  # contains the cluster endpoint and the OIDC issuer; it belongs in an
  # encrypted, locked backend, and the bucket has to exist before it can hold
  # its own state. docs/runbook.md has the bootstrap. Committing a backend
  # block pointing at a bucket that does not exist just makes `init` fail.
}

provider "aws" {
  region = var.region
  default_tags {
    tags = {
      Project     = "robot-shop"
      ManagedBy   = "terraform"
      Environment = var.environment
      # Cost allocation is not optional on a stack that can bill $150/month.
      # Untagged spend cannot be attributed, and unattributable spend does not
      # get cleaned up.
      CostCenter = "portfolio"
      Owner      = "sadvi11"
    }
  }
}

# The Kubernetes provider authenticates with a token minted by the AWS CLI at
# apply time rather than a static kubeconfig, so there is no credential file
# to keep in sync or leak.
provider "kubernetes" {
  host                   = aws_eks_cluster.main.endpoint
  cluster_ca_certificate = base64decode(aws_eks_cluster.main.certificate_authority[0].data)
  exec {
    api_version = "client.authentication.k8s.io/v1beta1"
    command     = "aws"
    args        = ["eks", "get-token", "--cluster-name", aws_eks_cluster.main.name, "--region", var.region]
  }
}
