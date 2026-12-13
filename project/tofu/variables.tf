variable "mac_ssh_cidr" {
  description = "CIDR or IP address of your Mac allowed to connect via SSH"
  type        = string
  default     = "0.0.0.0/0"
}

variable "source_vm" {
  description = "Source VM configuration"
  type = object({
    name   = string
    image  = string
    user   = string
    cpus   = number
    memory = string
    disk   = string
  })
  default = {
    name   = "ubuntu-source"
    image  = "24.04"
    user   = "sysadmin"
    cpus   = 2
    memory = "2G"
    disk   = "15G"
  }
}

variable "backup_vm" {
  description = "Backup VM configuration"
  type = object({
    name   = string
    image  = string
    user   = string
    cpus   = number
    memory = string
    disk   = string
  })
  default = {
    name   = "ubuntu-backup"
    image  = "24.04"
    user   = "sysadmin"
    cpus   = 2
    memory = "2G"
    disk   = "20G"
  }
}

variable "ssh_public_key_path" {
  description = "Path to the public SSH key on your Mac"
  type        = string
  default     = "~/.ssh/id_ed25519.pub"
}

variable "ssh_private_key_path" {
  description = "Path to the private SSH key on your Mac"
  type        = string
  default     = "~/.ssh/id_ed25519"
}
