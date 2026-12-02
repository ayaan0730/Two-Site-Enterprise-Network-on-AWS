output "vpc_id" {
  description = "ID of this site's VPC."
  value       = aws_vpc.this.id
}

output "gateway_private_ip" {
  description = "Private IP of the VPN/NAT gateway."
  value       = aws_instance.gateway.private_ip
}

output "private_host_ip" {
  description = "Private IP of the internal server."
  value       = aws_instance.private.private_ip
}
