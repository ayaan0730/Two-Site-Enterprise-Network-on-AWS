variable "project" {
  description = "Name prefix used for all resources."
  type        = string
  default     = "two-site-enterprise"
}

variable "aws_region" {
  description = "AWS region for both simulated office sites."
  type        = string
  default     = "ap-south-1"
}

variable "instance_type" {
  description = "EC2 instance type for all servers (t3.micro is free-tier eligible in most regions)."
  type        = string
  default     = "t3.micro"
}

variable "admin_cidr" {
  description = "Your public IP in CIDR form (e.g. 203.0.113.25/32). Only this address can SSH into the gateways."
  type        = string

  validation {
    condition     = can(cidrhost(var.admin_cidr, 0)) && var.admin_cidr != "0.0.0.0/0"
    error_message = "admin_cidr must be a valid CIDR and must not be 0.0.0.0/0 (SSH must never be open to the whole internet)."
  }
}

variable "ssh_public_key_path" {
  description = "Path to the SSH public key that will be installed on every server."
  type        = string
  default     = "~/.ssh/id_ed25519.pub"
}

variable "ssh_private_key_path" {
  description = "Path to the matching SSH private key (written into the Ansible inventory, never uploaded)."
  type        = string
  default     = "~/.ssh/id_ed25519"
}

variable "site_a" {
  description = "Network layout of Site A (application office)."
  type = object({
    vpc_cidr            = string
    public_subnet_cidr  = string
    private_subnet_cidr = string
  })
  default = {
    vpc_cidr            = "10.10.0.0/16"
    public_subnet_cidr  = "10.10.1.0/24"
    private_subnet_cidr = "10.10.2.0/24"
  }
}

variable "site_b" {
  description = "Network layout of Site B (monitoring office)."
  type = object({
    vpc_cidr            = string
    public_subnet_cidr  = string
    private_subnet_cidr = string
  })
  default = {
    vpc_cidr            = "10.20.0.0/16"
    public_subnet_cidr  = "10.20.1.0/24"
    private_subnet_cidr = "10.20.2.0/24"
  }
}

variable "wireguard_port" {
  description = "UDP port used by the WireGuard site-to-site tunnel."
  type        = number
  default     = 51820
}
