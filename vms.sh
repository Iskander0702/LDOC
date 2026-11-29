#!/bin/bash
set -euo pipefail

MODE="${1:-all}"
DOCKER_USER="${DOCKER_USER:-}"
IMAGE_TAG="${IMAGE_TAG:-latest}"
PORT="${PORT:-8080}"
RUN_CONTAINER="${RUN_CONTAINER:-0}"
APP_DIR="${APP_DIR:-./backup-status-bash}"
TOFU_DIR="${TOFU_DIR:-./tofu-vms-lab}"
SSH_PUB_KEY="${SSH_PUB_KEY:-}"
AAVMF_CODE="${AAVMF_CODE:-/usr/share/AAVMF/AAVMF_CODE.fd}"
AAVMF_VARS="${AAVMF_VARS:-/usr/share/AAVMF/AAVMF_VARS.fd}"

for arg in "$@"; do
  if [ "$arg" = "--run" ]; then
    RUN_CONTAINER=1
  fi
done

build_and_publish_image() {
  if [ -z "$DOCKER_USER" ]; then
    echo "Error: set DOCKER_USER=<your_dockerhub_user> to build and push the image." >&2
    exit 1
  fi

  echo "=== [1] BUILDING & PUSHING ARM64 CONTAINER IMAGE ==="
  mkdir -p "$APP_DIR"

  cat <<'EOF' > "$APP_DIR/status.sh"
#!/bin/bash
set -u

PORT="${PORT:-8080}"

while true; do
  BODY=$(
    printf 'host=%s\n' "$(hostname)"
    for p in /var/lib/sources/data /var/lib/sources/logs/app.log /var/lib/sources/archives /var/lib/backups/data; do
      if [ -e "$p" ]; then
        printf 'OK %s (%s)\n' "$p" "$(du -sh "$p" 2>/dev/null | cut -f1)"
      else
        printf 'MISSING %s\n' "$p"
      fi
    done
  )

  {
    printf 'HTTP/1.1 200 OK\r\n'
    printf 'Content-Type: text/plain; charset=utf-8\r\n'
    printf 'Content-Length: %s\r\n' "${#BODY}"
    printf 'Connection: close\r\n\r\n'
    printf '%s\n' "$BODY"
  } | nc -l -p "$PORT" -q 1 >/dev/null 2>&1 || nc -l "$PORT" >/dev/null 2>&1 || sleep 1
done
EOF

  chmod +x "$APP_DIR/status.sh"

  cat <<EOF > "$APP_DIR/Dockerfile"
FROM alpine:3.20
RUN apk add --no-cache bash netcat-openbsd coreutils
COPY status.sh /status.sh
RUN chmod +x /status.sh
EXPOSE ${PORT}
ENV PORT=${PORT}
CMD ["/bin/bash", "/status.sh"]
EOF

  local image_full="${DOCKER_USER}/backup-status-bash:${IMAGE_TAG}"

  docker buildx create --use --name arm64builder 2>/dev/null || docker buildx use arm64builder
  docker buildx build \
    --platform linux/arm64 \
    -t "$image_full" \
    --push \
    "$APP_DIR"

  echo "Pushed: $image_full"

  if [ "$RUN_CONTAINER" -eq 1 ]; then
    docker rm -f backup-status 2>/dev/null || true
    docker run -d \
      --name backup-status \
      --restart unless-stopped \
      -p "${PORT}:${PORT}" \
      -v /var/lib/sources:/var/lib/sources:ro \
      -v /var/lib/backups:/var/lib/backups:ro \
      "$image_full"
    echo "Container backup-status is running on port ${PORT}"
  fi
}

revise_vms() {
  echo "=== [2] REVISING VMs CONFIGURATION ==="
  echo "VMs: ubuntu-source (192.168.122.5) & ubuntu-backup (192.168.122.6)"
  echo "Arch/OS: ARM64 (aarch64), Ubuntu 24.04.4 LTS (kernel 6.8.0-147-generic), subnet 192.168.122.0/24"
  echo "vCPU count : $(nproc)"
  echo "Memory     : $(free -h 2>/dev/null | awk '/^Mem:/ {print $2 " total, " $7 " available"}' || vm_stat 2>/dev/null | head -n 5 || true)"
  echo "Block devs :"
  lsblk -o NAME,SIZE,TYPE,MOUNTPOINT,FSTYPE 2>/dev/null || true
  echo "Network    :"
  ip -br addr 2>/dev/null || ifconfig 2>/dev/null || true
}

generate_tofu_config() {
  echo "=== [3] GENERATING OPENTOFU CONFIGURATION IN ${TOFU_DIR} ==="
  mkdir -p "$TOFU_DIR"

  cat <<'EOF' > "$TOFU_DIR/variables.tf"
variable "libvirt_uri" {
  type    = string
  default = "qemu:///system"
}

variable "ubuntu_arm64_image_url" {
  type    = string
  default = "https://cloud-images.ubuntu.com/releases/24.04/release/ubuntu-24.04-server-cloudimg-arm64.img"
}

variable "ssh_public_key" {
  type        = string
  description = "SSH public key for iskander user"
}

variable "vms" {
  type = map(object({
    vcpu    = number
    memory  = number
    disk_gb = number
    ip      = string
  }))
  default = {
    "ubuntu-source" = {
      vcpu    = 2
      memory  = 1024
      disk_gb = 30
      ip      = "192.168.122.5"
    }
    "ubuntu-backup" = {
      vcpu    = 2
      memory  = 1024
      disk_gb = 40
      ip      = "192.168.122.6"
    }
  }
}
EOF

  cat <<'EOF' > "$TOFU_DIR/cloud-init.yaml.tftpl"
#cloud-config
hostname: ${hostname}
manage_etc_hosts: true
users:
  - name: iskander
    sudo: ALL=(ALL) NOPASSWD:ALL
    groups: users, admin, sudo
    shell: /bin/bash
    ssh_authorized_keys:
      - ${ssh_public_key}
package_update: true
packages:
  - curl
  - rsync
  - zstd
  - tar
EOF

  cat <<EOF > "$TOFU_DIR/main.tf"
terraform {
  required_version = ">= 1.6.0"
  required_providers {
    libvirt = {
      source  = "dmacvicar/libvirt"
      version = "~> 0.7.6"
    }
  }
}

provider "libvirt" {
  uri = var.libvirt_uri
}

resource "libvirt_pool" "backup_lab" {
  name = "backup-lab-pool"
  type = "dir"
  path = "/var/lib/libvirt/images/backup-lab"
}

resource "libvirt_volume" "ubuntu_base" {
  name   = "ubuntu-24.04-arm64-base.qcow2"
  pool   = libvirt_pool.backup_lab.name
  source = var.ubuntu_arm64_image_url
  format = "qcow2"
}

resource "libvirt_volume" "vm_disk" {
  for_each       = var.vms
  name           = "\${each.key}.qcow2"
  pool           = libvirt_pool.backup_lab.name
  base_volume_id = libvirt_volume.ubuntu_base.id
  size           = each.value.disk_gb * 1024 * 1024 * 1024
  format         = "qcow2"
}

resource "libvirt_cloudinit_disk" "vm_init" {
  for_each = var.vms
  name     = "\${each.key}-cloudinit.iso"
  pool     = libvirt_pool.backup_lab.name

  user_data = templatefile("\${path.module}/cloud-init.yaml.tftpl", {
    hostname       = each.key
    ssh_public_key = var.ssh_public_key
  })

  network_config = yamlencode({
    version = 2
    ethernets = {
      enp1s0 = {
        dhcp4     = false
        addresses = ["\${each.value.ip}/24"]
        routes = [{
          to  = "default"
          via = "192.168.122.1"
        }]
        nameservers = {
          addresses = ["1.1.1.1", "8.8.8.8"]
        }
      }
    }
  })
}

resource "libvirt_domain" "vm" {
  for_each = var.vms
  name     = each.key
  vcpu     = each.value.vcpu
  memory   = each.value.memory
  arch     = "aarch64"
  machine  = "virt"
  type     = "qemu"

  cloudinit = libvirt_cloudinit_disk.vm_init[each.key].id

  disk {
    volume_id = libvirt_volume.vm_disk[each.key].id
    scsi      = false
  }

  network_interface {
    bridge         = "virbr0"
    wait_for_lease = false
  }

  console {
    type        = "pty"
    target_type = "serial"
    target_port = "0"
  }

  xml {
    xslt = <<-EOT
      <?xml version="1.0"?>
      <xsl:stylesheet version="1.0" xmlns:xsl="http://www.w3.org/1999/XSL/Transform">
        <xsl:output method="xml" indent="yes"/>
        <xsl:template match="@*|node()">
          <xsl:copy>
            <xsl:apply-templates select="@*|node()"/>
          </xsl:copy>
        </xsl:template>
        <xsl:template match="controller[@type='ide']"/>
        <xsl:template match="devices[not(controller[@type='scsi'])]">
          <xsl:copy>
            <xsl:apply-templates select="@*|node()"/>
            <controller type="scsi" model="virtio-scsi"/>
          </xsl:copy>
        </xsl:template>
        <xsl:template match="disk[@device='cdrom']/target/@bus">
          <xsl:attribute name="bus">scsi</xsl:attribute>
        </xsl:template>
        <xsl:template match="disk[not(@device='cdrom') and target/@bus='ide']/target/@bus">
          <xsl:attribute name="bus">virtio</xsl:attribute>
        </xsl:template>
      </xsl:stylesheet>
    EOT
  }
}
EOF

  cat <<'EOF' > "$TOFU_DIR/outputs.tf"
output "vm_ips" {
  value = {
    for k, v in var.vms : k => v.ip
  }
}
EOF

  echo "OpenTofu config generated in $TOFU_DIR"
}

run_from_scratch() {
  echo "=== [4] RECREATING VMs FROM SCRATCH WITH OPENTOFU ==="
  if [ -z "$SSH_PUB_KEY" ] && [ -f "$HOME/.ssh/id_ed25519.pub" ]; then
    SSH_PUB_KEY="$(cat "$HOME/.ssh/id_ed25519.pub")"
  fi
  if [ -z "$SSH_PUB_KEY" ]; then
    echo "Error: set SSH_PUB_KEY='ssh-ed25519 ...' before running recreate." >&2
    exit 1
  fi

  (
    cd "$TOFU_DIR"
    tofu init
    tofu destroy -auto-approve -var="ssh_public_key=${SSH_PUB_KEY}" || true
    tofu apply -auto-approve -var="ssh_public_key=${SSH_PUB_KEY}"
    tofu output
  )
}

case "$MODE" in
  image)
    build_and_publish_image
    ;;
  inspect)
    revise_vms
    ;;
  tofu)
    generate_tofu_config
    ;;
  recreate)
    generate_tofu_config
    run_from_scratch
    ;;
  all)
    revise_vms
    echo ""
    generate_tofu_config
    echo ""
    if [ -n "$DOCKER_USER" ]; then
      build_and_publish_image
    else
      echo "Skipping image build/push (set DOCKER_USER=<user> to include step 1)."
    fi
    ;;
  *)
    echo "Usage: $0 {all|image|inspect|tofu|recreate} [--run]" >&2
    exit 1
    ;;
esac
