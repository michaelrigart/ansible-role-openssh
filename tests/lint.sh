#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."

log=$(mktemp "${TMPDIR:-/tmp}/openssh-role.XXXXXX")
trap 'rm -f "$log"' EXIT

ansible-playbook -i tests/inventory --syntax-check tests/test.yml 2>&1 | tee "$log"
ansible-lint --offline 2>&1 | tee -a "$log"

if grep -F '[DEPRECATION WARNING]' "$log" >/dev/null; then
  echo "FAILED: deprecation warning" >&2
  exit 1
fi
