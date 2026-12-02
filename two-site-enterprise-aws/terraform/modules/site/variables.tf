variable "name" {
  description = "Name prefix for this site's resources."
  type        = string
}

variable "vpc_cidr" {
  description = "CIDR block of this site's VPC."
  type        = string
}

variable "public_subnet_cidr" {
  description = "CIDR of the public subnet that holds the VPN/NAT gateway."
  type        = string
}

variable "private_subnet_cidr" {
  description = "CIDR of the private subnet that holds the internal server."
  type        = string
}

variable "peer_vpc_cidr" {
  description = "CIDR of the other site, reachable only through the VPN tunnel."
  type        = string
}

variable "gateway_eip_allocation_id" {
  description = "Allocation ID of the Elastic IP attached to this site's gateway."
  type        = string
}

variable "peer_gateway_public_ip" {
  description = "Public IP of the other site's gateway (only source allowed to reach the WireGuard port)."
  type        = string
}

variable "wireguard_port" {
  description = "UDP port for WireGuard."
  type        = number
}

variable "private_host_name" {
  description = "Short name of the internal server in this site (e.g. app-a, mon-b)."
  type        = string
}

variable "private_service_ports" {
  description = "TCP ports the internal server exposes to both sites."
  type        = list(number)
}

variable "ami_id" {
  description = "AMI used for all instances."
  type        = string
}

variable "instance_type" {
  description = "EC2 instance type."
  type        = string
}

variable "key_name" {
  description = "Name of the EC2 key pair for SSH."
  type        = string
}

variable "admin_cidr" {
  description = "Only this CIDR may SSH into the gateway."
  type        = string
}
