#!/usr/bin/env bash
set -euo pipefail

if [[ "${EUID}" -ne 0 ]]; then
  echo "Run as root (sudo)." >&2
  exit 1
fi

echo "=== swanctl --list-sas ==="
swanctl --list-sas || true

echo
echo "=== ip addr show ipsec0 ==="
ip addr show ipsec0 || true

echo
echo "=== ip route show | grep 10.50.0. ==="
ip route show | grep '10.50.0.' || true

echo
echo "=== Firewall ==="
if command -v nft >/dev/null 2>&1; then
  nft list ruleset || true
else
  iptables -t nat -S || true
fi
