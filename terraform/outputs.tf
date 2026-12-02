output "gateway_a_public_ip" {
  description = "Public IP of the Site A VPN gateway (SSH entry point for Site A)."
  value       = aws_eip.gateway_a.public_ip
}

output "gateway_b_public_ip" {
  description = "Public IP of the Site B VPN gateway (SSH entry point for Site B)."
  value       = aws_eip.gateway_b.public_ip
}

output "app_a_private_ip" {
  description = "Private IP of the FastAPI application server in Site A."
  value       = module.site_a.private_host_ip
}

output "mon_b_private_ip" {
  description = "Private IP of the Prometheus/Grafana server in Site B."
  value       = module.site_b.private_host_ip
}

output "next_steps" {
  description = "What to run after terraform apply."
  value       = "Inventory written to ansible/inventory/hosts.ini. Next: cd ../ansible && ansible-playbook site.yml"
}
