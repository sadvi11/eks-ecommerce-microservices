# IRSA - IAM Roles for Service Accounts.
#
# This is the same idea as the OIDC federation used elsewhere in this
# portfolio, applied inside the cluster: a pod's ServiceAccount presents a
# projected token, AWS validates it against this provider, and returns
# short-lived credentials scoped to one role.
#
# The alternative is attaching permissions to the node role, which grants them
# to *every pod on that node* - so a compromised frontend container inherits
# whatever the EBS driver was allowed to do.

data "tls_certificate" "oidc" {
  url = aws_eks_cluster.main.identity[0].oidc[0].issuer
}

resource "aws_iam_openid_connect_provider" "eks" {
  url             = aws_eks_cluster.main.identity[0].oidc[0].issuer
  client_id_list  = ["sts.amazonaws.com"]
  thumbprint_list = [data.tls_certificate.oidc.certificates[0].sha1_fingerprint]
}

locals {
  oidc_arn  = aws_iam_openid_connect_provider.eks.arn
  oidc_host = replace(aws_eks_cluster.main.identity[0].oidc[0].issuer, "https://", "")
}

# Reusable trust policy: only the named ServiceAccount in the named namespace
# may assume the role. The sub condition is the part that matters - widen it
# and any pod in the cluster can assume it.
data "aws_iam_policy_document" "irsa_assume" {
  for_each = {
    ebs_csi = { ns = "kube-system", sa = "ebs-csi-controller-sa" }
    alb     = { ns = "kube-system", sa = "aws-load-balancer-controller" }
  }

  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]
    effect  = "Allow"
    principals {
      type        = "Federated"
      identifiers = [local.oidc_arn]
    }
    condition {
      test     = "StringEquals"
      variable = "${local.oidc_host}:sub"
      values   = ["system:serviceaccount:${each.value.ns}:${each.value.sa}"]
    }
    condition {
      test     = "StringEquals"
      variable = "${local.oidc_host}:aud"
      values   = ["sts.amazonaws.com"]
    }
  }
}

# --- EBS CSI driver --------------------------------------------------------
# Without this, a PersistentVolumeClaim stays Pending forever with no error
# that names the cause: there is nothing in the cluster able to create the
# EBS volume. Redis and the databases never start.
resource "aws_iam_role" "ebs_csi" {
  name               = "${var.cluster_name}-ebs-csi"
  assume_role_policy = data.aws_iam_policy_document.irsa_assume["ebs_csi"].json
}

resource "aws_iam_role_policy_attachment" "ebs_csi" {
  role       = aws_iam_role.ebs_csi.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonEBSCSIDriverPolicy"
}

resource "aws_eks_addon" "ebs_csi" {
  cluster_name                = aws_eks_cluster.main.name
  addon_name                  = "aws-ebs-csi-driver"
  service_account_role_arn    = aws_iam_role.ebs_csi.arn
  resolve_conflicts_on_create = "OVERWRITE"
  resolve_conflicts_on_update = "OVERWRITE"
  depends_on                  = [aws_eks_node_group.main]
}

resource "aws_eks_addon" "coredns" {
  cluster_name                = aws_eks_cluster.main.name
  addon_name                  = "coredns"
  resolve_conflicts_on_create = "OVERWRITE"
  depends_on                  = [aws_eks_node_group.main]
}

resource "aws_eks_addon" "kube_proxy" {
  cluster_name                = aws_eks_cluster.main.name
  addon_name                  = "kube-proxy"
  resolve_conflicts_on_create = "OVERWRITE"
}

resource "aws_eks_addon" "vpc_cni" {
  cluster_name                = aws_eks_cluster.main.name
  addon_name                  = "vpc-cni"
  resolve_conflicts_on_create = "OVERWRITE"
}

# --- AWS Load Balancer Controller ------------------------------------------
resource "aws_iam_role" "alb" {
  name               = "${var.cluster_name}-alb-controller"
  assume_role_policy = data.aws_iam_policy_document.irsa_assume["alb"].json
}

# The controller's policy is large and AWS publishes it; it is fetched by the
# bootstrap script rather than vendored here, so it does not silently go stale
# against a newer controller version. See scripts/bootstrap-addons.sh.
resource "aws_iam_policy" "alb" {
  name        = "${var.cluster_name}-alb-controller"
  description = "AWS Load Balancer Controller - see scripts/bootstrap-addons.sh"
  policy      = file("${path.module}/policies/alb-controller.json")
}

resource "aws_iam_role_policy_attachment" "alb" {
  role       = aws_iam_role.alb.name
  policy_arn = aws_iam_policy.alb.arn
}

# gp3 as the default StorageClass. The EKS default is gp2, which costs more
# per GB and whose throughput scales with volume size - so a small volume is
# slow for reasons unrelated to what it is doing.
resource "kubernetes_storage_class_v1" "gp3" {
  metadata {
    name = "gp3"
    annotations = {
      "storageclass.kubernetes.io/is-default-class" = "true"
    }
  }
  storage_provisioner    = "ebs.csi.aws.com"
  volume_binding_mode    = "WaitForFirstConsumer"
  allow_volume_expansion = true
  parameters = {
    type      = "gp3"
    encrypted = "true"
  }
  depends_on = [aws_eks_addon.ebs_csi]
}
