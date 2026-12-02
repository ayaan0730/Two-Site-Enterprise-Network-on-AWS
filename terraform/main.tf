# Two simulated office networks ("sites"), each in its own VPC:
#   Site A -> WireGuard gateway + application server (FastAPI in Docker)
#   Site B -> WireGuard gateway + monitoring server (Prometheus + Grafana)
# The gateways build an encrypted site-to-site tunnel and also act as NAT
# instances, so no paid AWS NAT Gateway is needed.

data "aws_ami" "ubuntu" {
  most_recent = true
  owners      = ["099720109477"] # Canonical

  filter {
    name   = "name"
    values = ["ubuntu/images/hvm-ssd/ubuntu-jammy-22.04-amd64-server-*"]
  }

  filter {
    name   = "virtualization-type"
    values = ["hvm"]
  }
}

resource "aws_key_pair" "admin" {
  key_name   = "${var.project}-admin"
  public_key = file(pathexpand(var.ssh_public_key_path))
}

# Elastic IPs are created first (outside the sites) so each site's firewall
# can allow the other site's gateway without a circular dependency.
resource "aws_eip" "gateway_a" {
  domain = "vpc"
  tags   = { Name = "${var.project}-site-a-gw-eip" }
}

resource "aws_eip" "gateway_b" {
  domain = "vpc"
  tags   = { Name = "${var.project}-site-b-gw-eip" }
}

module "site_a" {
  source = "./modules/site"

  name                = "${var.project}-site-a"
  vpc_cidr            = var.site_a.vpc_cidr
  public_subnet_cidr  = var.site_a.public_subnet_cidr
  private_subnet_cidr = var.site_a.private_subnet_cidr
  peer_vpc_cidr       = var.site_b.vpc_cidr

  gateway_eip_allocation_id = aws_eip.gateway_a.id
  peer_gateway_public_ip    = aws_eip.gateway_b.public_ip
  wireguard_port            = var.wireguard_port

  private_host_name     = "app-a"
  private_service_ports = [8000] # FastAPI service

  ami_id        = data.aws_ami.ubuntu.id
  instance_type = var.instance_type
  key_name      = aws_key_pair.admin.key_name
  admin_cidr    = var.admin_cidr
}

module "site_b" {
  source = "./modules/site"

  name                = "${var.project}-site-b"
  vpc_cidr            = var.site_b.vpc_cidr
  public_subnet_cidr  = var.site_b.public_subnet_cidr
  private_subnet_cidr = var.site_b.private_subnet_cidr
  peer_vpc_cidr       = var.site_a.vpc_cidr

  gateway_eip_allocation_id = aws_eip.gateway_b.id
  peer_gateway_public_ip    = aws_eip.gateway_a.public_ip
  wireguard_port            = var.wireguard_port

  private_host_name     = "mon-b"
  private_service_ports = [9090, 3000] # Prometheus, Grafana

  ami_id        = data.aws_ami.ubuntu.id
  instance_type = var.instance_type
  key_name      = aws_key_pair.admin.key_name
  admin_cidr    = var.admin_cidr
}

# Hand the real IP addresses straight to Ansible.
resource "local_file" "ansible_inventory" {
  filename        = "${path.module}/../ansible/inventory/hosts.ini"
  file_permission = "0644"
  content = templatefile("${path.module}/templates/hosts.ini.tftpl", {
    gw_a_public_ip   = aws_eip.gateway_a.public_ip
    gw_b_public_ip   = aws_eip.gateway_b.public_ip
    gw_a_private_ip  = module.site_a.gateway_private_ip
    gw_b_private_ip  = module.site_b.gateway_private_ip
    app_a_private_ip = module.site_a.private_host_ip
    mon_b_private_ip = module.site_b.private_host_ip
    site_a_cidr      = var.site_a.vpc_cidr
    site_b_cidr      = var.site_b.vpc_cidr
    ssh_key_path     = pathexpand(var.ssh_private_key_path)
  })
}
