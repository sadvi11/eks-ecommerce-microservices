data "aws_availability_zones" "available" {
  state = "available"
}

locals {
  # Two AZs. One AZ means a single facility failure takes the cluster; three
  # means a third NAT gateway at ~$32/month for redundancy this workload does
  # not need. Two is the point where the marginal cost stops buying much.
  azs = slice(data.aws_availability_zones.available.names, 0, 2)
}

resource "aws_vpc" "main" {
  cidr_block           = var.vpc_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true # required for EKS private endpoint resolution
  tags                 = { Name = "${var.cluster_name}-vpc" }
}

# VPC flow logs to CloudWatch. Without them there is no record of what talked
# to what, which is the first thing anyone asks for after an incident.
resource "aws_flow_log" "main" {
  log_destination      = aws_cloudwatch_log_group.flow.arn
  log_destination_type = "cloud-watch-logs"
  iam_role_arn         = aws_iam_role.flow_log.arn
  traffic_type         = "ALL"
  vpc_id               = aws_vpc.main.id
}

resource "aws_cloudwatch_log_group" "flow" {
  name              = "/aws/vpc/${var.cluster_name}"
  retention_in_days = 7 # short on purpose: log retention is a real line item
  kms_key_id        = aws_kms_key.logs.arn
}

resource "aws_internet_gateway" "main" {
  vpc_id = aws_vpc.main.id
  tags   = { Name = "${var.cluster_name}-igw" }
}

resource "aws_subnet" "public" {
  count             = length(local.azs)
  vpc_id            = aws_vpc.main.id
  cidr_block        = cidrsubnet(var.vpc_cidr, 8, count.index)
  availability_zone = local.azs[count.index]
  # No auto-assigned public IPs. The only thing in these subnets is the ALB,
  # which gets its addresses from the load balancer service, not from the
  # subnet default. Anything launched here later has to ask for a public IP
  # explicitly rather than receiving one by accident.
  map_public_ip_on_launch = false

  tags = {
    Name = "${var.cluster_name}-public-${local.azs[count.index]}"
    # The AWS Load Balancer Controller discovers subnets by these tags. Without
    # them the ALB is never created and the Ingress sits without an address,
    # with no error explaining why.
    "kubernetes.io/role/elb"                    = "1"
    "kubernetes.io/cluster/${var.cluster_name}" = "shared"
  }
}

resource "aws_subnet" "private" {
  count             = length(local.azs)
  vpc_id            = aws_vpc.main.id
  cidr_block        = cidrsubnet(var.vpc_cidr, 8, count.index + 10)
  availability_zone = local.azs[count.index]

  tags = {
    Name                                        = "${var.cluster_name}-private-${local.azs[count.index]}"
    "kubernetes.io/role/internal-elb"           = "1"
    "kubernetes.io/cluster/${var.cluster_name}" = "shared"
  }
}

# One NAT gateway, not one per AZ. Each is ~$32/month plus data processing;
# per-AZ NAT is the right call for production and is a poor trade for a demo
# that is torn down after the screenshots. Stated so the choice is visible.
resource "aws_eip" "nat" {
  domain = "vpc"
  tags   = { Name = "${var.cluster_name}-nat" }
}

resource "aws_nat_gateway" "main" {
  allocation_id = aws_eip.nat.id
  subnet_id     = aws_subnet.public[0].id
  depends_on    = [aws_internet_gateway.main]
  tags          = { Name = "${var.cluster_name}-nat" }
}

resource "aws_route_table" "public" {
  vpc_id = aws_vpc.main.id
  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.main.id
  }
  tags = { Name = "${var.cluster_name}-public" }
}

resource "aws_route_table" "private" {
  vpc_id = aws_vpc.main.id
  route {
    cidr_block     = "0.0.0.0/0"
    nat_gateway_id = aws_nat_gateway.main.id
  }
  tags = { Name = "${var.cluster_name}-private" }
}

resource "aws_route_table_association" "public" {
  count          = length(aws_subnet.public)
  subnet_id      = aws_subnet.public[count.index].id
  route_table_id = aws_route_table.public.id
}

resource "aws_route_table_association" "private" {
  count          = length(aws_subnet.private)
  subnet_id      = aws_subnet.private[count.index].id
  route_table_id = aws_route_table.private.id
}

# The default security group of every VPC allows all traffic between anything
# attached to it. Nothing here uses it, but an unrestricted default is a
# resource waiting to be attached to by mistake. Declaring it with no rules
# empties it - AWS will not let it be deleted.
resource "aws_default_security_group" "main" {
  vpc_id = aws_vpc.main.id
  # No ingress, no egress blocks: everything is denied.
  tags = { Name = "${var.cluster_name}-default-DO-NOT-USE" }
}
