#!/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TOFU_DIR="${SCRIPT_DIR}/tofu"
ANSIBLE_DIR="${SCRIPT_DIR}/ansible"

tofu -chdir="$TOFU_DIR" apply -auto-approve
ansible-playbook -i "${ANSIBLE_DIR}/inventory/hosts.ini" "${ANSIBLE_DIR}/site.yml"
