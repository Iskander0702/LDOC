#!/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TOFU_DIR="${SCRIPT_DIR}/tofu"
ANSIBLE_DIR="${SCRIPT_DIR}/ansible"
INVENTORY="${ANSIBLE_DIR}/inventory/hosts.ini"
VAULT_PASS="${ANSIBLE_VAULT_PASSWORD_FILE:-${ANSIBLE_DIR}/.vault_pass}"

tofu -chdir="$TOFU_DIR" apply -auto-approve

if [[ ! -f "$VAULT_PASS" ]]; then
  echo "Vault password file not found: $VAULT_PASS" >&2
  exit 1
fi

ansible-playbook -i "$INVENTORY" "${ANSIBLE_DIR}/site.yml" --vault-password-file "$VAULT_PASS"
