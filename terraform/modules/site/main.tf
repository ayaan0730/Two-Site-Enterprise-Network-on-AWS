data "aws_availability_zones" "available" {
  #checkov:skip=CKV_AWS_394:Only the first zone is used, so new zones never change the deployment.
  state = "available"
}

locals {
  az                 = data.aws_availability_zones.available.names[0]
  gateway_private_ip = cidrhost(var.public_subnet_cidr, 10)
  private_host_ip    = cidrhost(var.private_subnet_cidr, 10)
}

# ---------------------------------------------------------------- network ---

resource "aws_vpc" "this" {
  cidr_block           = var.vpc_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true

  #checkov:skip=CKV2_AWS_11:VPC flow logs add CloudWatch cost; traffic is monitored with Prometheus instead.
  tags = { Name = "${var.name}-vpc" }
}

# Remove every rule from the default security group so nothing uses it by accident.
resource "aws_default_security_group" "this" {
  vpc_id = aws_vpc.this.id
  tags   = { Name = "${var.name}-default-sg-locked" }
}

resource "aws_internet_gateway" "this" {
  vpc_id = aws_vpc.this.id
  tags   = { Name = "${var.name}-igw" }
}

resource "aws_subnet" "public" {
  vpc_id                  = aws_vpc.this.id
  cidr_block              = var.public_subnet_cidr
  availability_zone       = local.az
  map_public_ip_on_launch = false # the gateway gets an Elastic IP instead
  tags                    = { Name = "${var.name}-public" }
}

resource "aws_subnet" "private" {
  vpc_id                  = aws_vpc.this.id
  cidr_block              = var.private_subnet_cidr
  availability_zone       = local.az
  map_public_ip_on_launch = false
  tags                    = { Name = "${var.name}-private" }
}

resource "aws_route_table" "public" {
  vpc_id = aws_vpc.this.id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.this.id
  }

  tags = { Name = "${var.name}-public-rt" }
}

resource "aws_route_table_association" "public" {
  subnet_id      = aws_subnet.public.id
  route_table_id = aws_route_table.public.id
}

resource "aws_route_table" "private" {
  vpc_id = aws_vpc.this.id
  tags   = { Name = "${var.name}-private-rt" }
}

# Private subnet -> internet goes through the gateway acting as a NAT instance.
resource "aws_route" "private_default" {
  route_table_id         = aws_route_table.private.id
  destination_cidr_block = "0.0.0.0/0"
  network_interface_id   = aws_instance.gateway.primary_network_interface_id
}

# Private subnet -> other site goes through the gateway and into the WireGuard tunnel.
resource "aws_route" "private_to_peer" {
  route_table_id         = aws_route_table.private.id
  destination_cidr_block = var.peer_vpc_cidr
  network_interface_id   = aws_instance.gateway.primary_network_interface_id
}

resource "aws_route_table_association" "private" {
  subnet_id      = aws_subnet.private.id
  route_table_id = aws_route_table.private.id
}

# --------------------------------------------------------------- firewalls ---

resource "aws_security_group" "gateway" {
  name        = "${var.name}-gateway-sg"
  description = "VPN and NAT gateway for ${var.name}"
  vpc_id      = aws_vpc.this.id

  ingress {
    description = "WireGuard tunnel from the other site's gateway only"
    from_port   = var.wireguard_port
    to_port     = var.wireguard_port
    protocol    = "udp"
    cidr_blocks = ["${var.peer_gateway_public_ip}/32"]
  }

  ingress {
    description = "SSH from the administrator's IP only"
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = [var.admin_cidr]
  }

  ingress {
    description = "Traffic from this site's own VPC (NAT, forwarding, monitoring)"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = [var.vpc_cidr]
  }

  # Least-privilege egress: only what the gateway and its NAT clients need.
  egress {
    description = "HTTPS (package repos, Docker registries) for itself and NAT clients"
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    description = "HTTP (Ubuntu package mirrors) for itself and NAT clients"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    description = "NTP time sync"
    from_port   = 123
    to_port     = 123
    protocol    = "udp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    description = "WireGuard tunnel to the other site's gateway only"
    from_port   = var.wireguard_port
    to_port     = var.wireguard_port
    protocol    = "udp"
    cidr_blocks = ["${var.peer_gateway_public_ip}/32"]
  }

  egress {
    description = "Forwarding into this site's own VPC (tunnel traffic, DNS resolver)"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = [var.vpc_cidr]
  }

  tags = { Name = "${var.name}-gateway-sg" }
}

resource "aws_security_group" "private" {
  name        = "${var.name}-${var.private_host_name}-sg"
  description = "Internal server ${var.private_host_name}"
  vpc_id      = aws_vpc.this.id

  ingress {
    description = "SSH only via this site's gateway (jump host)"
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = [var.public_subnet_cidr]
  }

  ingress {
    description = "Node exporter metrics from both sites"
    from_port   = 9100
    to_port     = 9100
    protocol    = "tcp"
    cidr_blocks = [var.vpc_cidr, var.peer_vpc_cidr]
  }

  ingress {
    description = "Ping from both sites (connectivity tests)"
    from_port   = -1
    to_port     = -1
    protocol    = "icmp"
    cidr_blocks = [var.vpc_cidr, var.peer_vpc_cidr]
  }

  dynamic "ingress" {
    for_each = var.private_service_ports
    content {
      description = "Service port ${ingress.value} from both sites"
      from_port   = ingress.value
      to_port     = ingress.value
      protocol    = "tcp"
      cidr_blocks = [var.vpc_cidr, var.peer_vpc_cidr]
    }
  }

  egress {
    description = "HTTPS via the NAT gateway (package repos, Docker registries)"
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    description = "HTTP via the NAT gateway (Ubuntu package mirrors)"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    description = "NTP time sync"
    from_port   = 123
    to_port     = 123
    protocol    = "udp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    description = "Both office networks (monitoring scrapes, API calls, DNS resolver)"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = [var.vpc_cidr, var.peer_vpc_cidr]
  }

  tags = { Name = "${var.name}-${var.private_host_name}-sg" }
}

# ---------------------------------------------------------------- servers ---

resource "aws_instance" "gateway" {
  #checkov:skip=CKV_AWS_126:Detailed CloudWatch monitoring costs extra; Prometheus node_exporter is used.
  #checkov:skip=CKV2_AWS_41:No AWS API access is needed from the instance, so no IAM role is attached.
  ami                    = var.ami_id
  instance_type          = var.instance_type
  subnet_id              = aws_subnet.public.id
  private_ip             = local.gateway_private_ip
  key_name               = var.key_name
  vpc_security_group_ids = [aws_security_group.gateway.id]
  source_dest_check      = false # required so it can route/NAT traffic for other hosts
  ebs_optimized          = true

  metadata_options {
    http_endpoint = "enabled"
    http_tokens   = "required" # IMDSv2 only
  }

  root_block_device {
    volume_type = "gp3"
    volume_size = 8
    encrypted   = true
  }

  tags = { Name = "${var.name}-gateway", Role = "vpn-nat-gateway" }
}

resource "aws_eip_association" "gateway" {
  instance_id   = aws_instance.gateway.id
  allocation_id = var.gateway_eip_allocation_id
}

resource "aws_instance" "private" {
  #checkov:skip=CKV_AWS_126:Detailed CloudWatch monitoring costs extra; Prometheus node_exporter is used.
  #checkov:skip=CKV2_AWS_41:No AWS API access is needed from the instance, so no IAM role is attached.
  ami                    = var.ami_id
  instance_type          = var.instance_type
  subnet_id              = aws_subnet.private.id
  private_ip             = local.private_host_ip
  key_name               = var.key_name
  vpc_security_group_ids = [aws_security_group.private.id]
  ebs_optimized          = true

  metadata_options {
    http_endpoint = "enabled"
    http_tokens   = "required"
  }

  root_block_device {
    volume_type = "gp3"
    volume_size = 12 # room for Docker images
    encrypted   = true
  }

  tags = { Name = "${var.name}-${var.private_host_name}", Role = var.private_host_name }

  depends_on = [aws_route.private_default]
}
