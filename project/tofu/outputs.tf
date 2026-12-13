output "source_ip" {
  value = data.external.vm_ips.result.source_ip
}

output "backup_ip" {
  value = data.external.vm_ips.result.backup_ip
}
