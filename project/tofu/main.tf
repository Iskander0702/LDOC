locals {
  ssh_pub_key = trimspace(file(pathexpand(var.ssh_public_key_path)))
}

resource "local_file" "cloud_init_source" {
  filename = "${path.module}/.generated/cloud-init-source.yaml"
  content = <<-EOT
    #cloud-config
    users:
      - name: ${var.source_vm.user}
        sudo: ALL=(ALL) NOPASSWD:ALL
        shell: /bin/bash
        ssh_authorized_keys:
          - ${local.ssh_pub_key}
    package_update: true
    packages:
      - python3
      - openssh-server
  EOT
}

resource "local_file" "cloud_init_backup" {
  filename = "${path.module}/.generated/cloud-init-backup.yaml"
  content = <<-EOT
    #cloud-config
    users:
      - name: ${var.backup_vm.user}
        sudo: ALL=(ALL) NOPASSWD:ALL
        shell: /bin/bash
        ssh_authorized_keys:
          - ${local.ssh_pub_key}
    package_update: true
    packages:
      - python3
      - openssh-server
  EOT
}

resource "null_resource" "multipass_source_vm" {
  triggers = {
    vm_name    = var.source_vm.name
    image      = var.source_vm.image
    cpus       = tostring(var.source_vm.cpus)
    memory     = var.source_vm.memory
    disk       = var.source_vm.disk
    cloud_init = local_file.cloud_init_source.content
  }

  provisioner "local-exec" {
    command = <<-EOT
      set -e
      if ! multipass info "${var.source_vm.name}" >/dev/null 2>&1; then
        multipass launch "${var.source_vm.image}" \
          --name "${var.source_vm.name}" \
          --cpus "${var.source_vm.cpus}" \
          --memory "${var.source_vm.memory}" \
          --disk "${var.source_vm.disk}" \
          --cloud-init "${local_file.cloud_init_source.filename}"
      else
        multipass start "${var.source_vm.name}"
      fi
    EOT
  }

  provisioner "local-exec" {
    when    = destroy
    command = "multipass delete --purge '${self.triggers.vm_name}' || true"
  }
}

resource "null_resource" "multipass_backup_vm" {
  triggers = {
    vm_name    = var.backup_vm.name
    image      = var.backup_vm.image
    cpus       = tostring(var.backup_vm.cpus)
    memory     = var.backup_vm.memory
    disk       = var.backup_vm.disk
    cloud_init = local_file.cloud_init_backup.content
  }

  provisioner "local-exec" {
    command = <<-EOT
      set -e
      if ! multipass info "${var.backup_vm.name}" >/dev/null 2>&1; then
        multipass launch "${var.backup_vm.image}" \
          --name "${var.backup_vm.name}" \
          --cpus "${var.backup_vm.cpus}" \
          --memory "${var.backup_vm.memory}" \
          --disk "${var.backup_vm.disk}" \
          --cloud-init "${local_file.cloud_init_backup.filename}"
      else
        multipass start "${var.backup_vm.name}"
      fi
    EOT
  }

  provisioner "local-exec" {
    when    = destroy
    command = "multipass delete --purge '${self.triggers.vm_name}' || true"
  }
}

data "external" "vm_ips" {
  program = [
    "bash",
    "-c",
    <<-EOT
      set -e
      SRC_IP=$(multipass info "${var.source_vm.name}" --format csv | awk -F',' -v n="${var.source_vm.name}" '$1 == n {print $5}' | grep -Eo '([0-9]{1,3}\.){3}[0-9]{1,3}' | head -n 1)
      BKP_IP=$(multipass info "${var.backup_vm.name}" --format csv | awk -F',' -v n="${var.backup_vm.name}" '$1 == n {print $5}' | grep -Eo '([0-9]{1,3}\.){3}[0-9]{1,3}' | head -n 1)
      test -n "$SRC_IP"
      test -n "$BKP_IP"
      jq -n --arg src "$SRC_IP" --arg bkp "$BKP_IP" '{"source_ip": $src, "backup_ip": $bkp}'
    EOT
  ]

  depends_on = [
    null_resource.multipass_source_vm,
    null_resource.multipass_backup_vm
  ]
}

resource "local_file" "ansible_inventory" {
  filename = "${path.module}/../ansible/inventory/hosts.ini"
  content = <<-EOT
    [source]
    ${var.source_vm.name} ansible_host=${data.external.vm_ips.result.source_ip} ansible_user=${var.source_vm.user} ansible_ssh_private_key_file=${var.ssh_private_key_path}

    [backup]
    ${var.backup_vm.name} ansible_host=${data.external.vm_ips.result.backup_ip} ansible_user=${var.backup_vm.user} ansible_ssh_private_key_file=${var.ssh_private_key_path}

    [all:vars]
    ansible_python_interpreter=/usr/bin/python3
    ansible_ssh_common_args='-o StrictHostKeyChecking=accept-new'
  EOT
}

resource "local_file" "ansible_group_vars" {
  filename = "${path.module}/../ansible/group_vars/all.yml"
  content = <<-EOT
    ---
    mac_ssh_cidr: "${var.mac_ssh_cidr}"
    source_ip: "${data.external.vm_ips.result.source_ip}"
    backup_ip: "${data.external.vm_ips.result.backup_ip}"
    backup_user: "automation_bot"
    backup_service_user: "backup-d"
    remote_backup_dir: "/var/lib/backups/data"
    retention_days: 7

    restic_repo_dir: "/var/lib/backups/data/restic-repo"
    restic_password: "${var.restic_password}"
    restic_keep_daily: ${var.restic_keep_daily}
    restic_keep_weekly: ${var.restic_keep_weekly}
  EOT
}

variable "restic_password" {
  description = "Password for restic repository"
  type        = string
  sensitive   = true
  default     = "1234"
}

variable "restic_keep_daily" {
  type    = number
  default = 7
}

variable "restic_keep_weekly" {
  type    = number
  default = 4
}
