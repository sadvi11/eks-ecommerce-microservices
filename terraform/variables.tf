variable "region" {
  description = "AWS region. ca-central-1 keeps data in Canada."
  type        = string
  default     = "ca-central-1"
}

variable "environment" {
  type    = string
  default = "demo"
}

variable "cluster_name" {
  type    = string
  default = "robot-shop"
}

variable "cluster_version" {
  type    = string
  default = "1.31"
}

variable "vpc_cidr" {
  type    = string
  default = "10.0.0.0/16"
}

variable "node_instance_types" {
  description = <<-EOT
    Instance types for the managed node group. Multiple types are listed on
    purpose: with SPOT capacity, a single type means a single capacity pool,
    and one pool going unavailable takes the whole node group with it.
  EOT
  type        = list(string)
  default     = ["t3.large", "t3a.large", "t2.large"]
}

variable "capacity_type" {
  description = <<-EOT
    SPOT or ON_DEMAND. SPOT is roughly 70% cheaper and is correct for this
    workload - every service is stateless or backed by an EBS volume that
    survives the node. It is NOT correct for a production data tier, which is
    one of several reasons docs/architecture.md argues the databases belong in
    RDS rather than in-cluster.
  EOT
  type        = string
  default     = "SPOT"

  validation {
    condition     = contains(["SPOT", "ON_DEMAND"], var.capacity_type)
    error_message = "capacity_type must be SPOT or ON_DEMAND."
  }
}

variable "desired_nodes" {
  type    = number
  default = 2
}

variable "max_nodes" {
  type    = number
  default = 4
}

variable "admin_cidr" {
  description = <<-EOT
    CIDR allowed to reach the Kubernetes API. Defaults to 0.0.0.0/0 so a first
    apply works from anywhere, which is convenient and is not what you want
    long term. Set this to your own address; the API server is the cluster's
    front door.
  EOT
  type        = string
  default     = "0.0.0.0/0"
}
