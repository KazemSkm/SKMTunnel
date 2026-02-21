#!/usr/bin/env bash
set -euo pipefail

log() {
  printf '[uninstall] %s\n' "$*"
}

if [[ "${EUID}" -ne 0 ]]; then
  echo "Run as root (sudo)." >&2
  exit 1
fi

if [[ -f /etc/skm-tunnel/tunnel.env ]]; then
  # shellcheck source=/dev/null
  source /etc/skm-tunnel/tunnel.env
fi

IPSEC_IFACE="${IPSEC_IFACE:-ipsec0}"
STRONGSWAN_SERVICE="${STRONGSWAN_SERVICE:-strongswan-swanctl.service}"

log "Stopping health-check units..."
systemctl disable --now tunnel-health.timer 2>/dev/null || true
systemctl stop tunnel-health.service 2>/dev/null || true
rm -rf /etc/systemd/system/tunnel-health.timer.d 2>/dev/null || true

log "Stopping xfrm unit..."
systemctl disable --now "ipsec-xfrm@${IPSEC_IFACE}.service" 2>/dev/null || true
ip link del "${IPSEC_IFACE}" 2>/dev/null || true

log "Stopping strongSwan service..."
systemctl disable --now "${STRONGSWAN_SERVICE}" 2>/dev/null || true

if command -v nft >/dev/null 2>&1; then
  nft delete table inet skm_tunnel 2>/dev/null || true
  rm -f /etc/nftables.d/skm-tunnel.nft
  if [[ -f /etc/nftables.conf ]]; then
    sed -i '/include "\/etc\/nftables\.d\/\*\.nft"/d' /etc/nftables.conf || true
  fi
fi

if command -v iptables >/dev/null 2>&1; then
  iptables -t nat -F || true
  iptables -F FORWARD || true
fi

log "Removing managed files..."
rm -f /etc/swanctl/swanctl.conf
rm -f /etc/swanctl/conf.d/psk.conf
rm -f /etc/systemd/system/ipsec-xfrm@.service
rm -f /etc/systemd/system/tunnel-health.service
rm -f /etc/systemd/system/tunnel-health.timer
rm -rf /etc/skm-tunnel

systemctl daemon-reload
log "Uninstall completed (best effort)."
