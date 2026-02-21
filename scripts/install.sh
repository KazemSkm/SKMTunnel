#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

ROLE=""
ENV_FILE=""
FIREWALL_BACKEND="auto"

usage() {
  cat <<USAGE
Usage: $0 --role {ir|out} [--env /path/to/.env] [--firewall auto|nft|iptables]
USAGE
}

log() {
  printf '[install] %s\n' "$*"
}

die() {
  printf '[install][error] %s\n' "$*" >&2
  exit 1
}

require_root() {
  if [[ "${EUID}" -ne 0 ]]; then
    die "Run as root (use sudo)."
  fi
}

detect_strongswan_service() {
  local svc
  for svc in strongswan-swanctl.service strongswan.service charon-systemd.service; do
    if systemctl list-unit-files --type=service --no-legend | awk '{print $1}' | grep -qx "${svc}"; then
      printf '%s' "${svc}"
      return
    fi
  done
  printf '%s' "strongswan-swanctl.service"
}

install_first_available() {
  local package
  for package in "$@"; do
    if apt-cache show "${package}" >/dev/null 2>&1; then
      apt-get install -y "${package}"
      return 0
    fi
  done
  return 1
}

apply_nft() {
  [[ -f /etc/skm-tunnel/nftables.conf ]] || die "Missing /etc/skm-tunnel/nftables.conf"
  install -d -m 0755 /etc/nftables.d
  install -m 0644 /etc/skm-tunnel/nftables.conf /etc/nftables.d/skm-tunnel.nft

  if [[ ! -f /etc/nftables.conf ]]; then
    cat > /etc/nftables.conf <<'CONF'
#!/usr/sbin/nft -f
flush ruleset
include "/etc/nftables.d/*.nft"
CONF
  elif ! grep -q 'include "/etc/nftables.d/\*\.nft"' /etc/nftables.conf; then
    printf '\ninclude "/etc/nftables.d/*.nft"\n' >> /etc/nftables.conf
  fi

  nft -f /etc/nftables.conf
  systemctl enable --now nftables.service
  log "nftables rules applied and nftables.service enabled."
}

apply_iptables() {
  [[ -f /etc/skm-tunnel/iptables.rules ]] || die "Missing /etc/skm-tunnel/iptables.rules"
  iptables-restore < /etc/skm-tunnel/iptables.rules
  log "iptables rules applied (runtime)."
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --role)
      ROLE="${2:-}"
      shift 2
      ;;
    --env)
      ENV_FILE="${2:-}"
      shift 2
      ;;
    --firewall)
      FIREWALL_BACKEND="${2:-auto}"
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      die "Unknown argument: $1"
      ;;
  esac
done

[[ "${ROLE}" == "ir" || "${ROLE}" == "out" ]] || {
  usage
  die "--role must be ir or out"
}

case "${FIREWALL_BACKEND}" in
  auto|nft|iptables) ;;
  *) die "--firewall must be auto|nft|iptables" ;;
esac

require_root
export DEBIAN_FRONTEND=noninteractive

log "Installing dependencies..."
apt-get update -y
apt-get install -y nftables iptables iproute2 ca-certificates

if ! install_first_available strongswan-swanctl strongswan; then
  die "Unable to find a strongSwan package (tried: strongswan-swanctl, strongswan)."
fi

if ! install_first_available charon-systemd strongswan-charon strongswan-charon-systemd; then
  die "Unable to find a charon package (tried: charon-systemd, strongswan-charon, strongswan-charon-systemd)."
fi

install_first_available libcharon-extra-plugins libstrongswan-extra-plugins >/dev/null 2>&1 || true

log "Rendering configuration..."
cmd=("${REPO_ROOT}/scripts/configure.sh" --role "${ROLE}")
if [[ -n "${ENV_FILE}" ]]; then
  cmd+=(--env "${ENV_FILE}")
fi
"${cmd[@]}"

log "Reloading systemd..."
systemctl daemon-reload

STRONGSWAN_SERVICE="$(detect_strongswan_service)"
log "Enabling ${STRONGSWAN_SERVICE}"
systemctl enable --now "${STRONGSWAN_SERVICE}"

IPSEC_IFACE="ipsec0"
if [[ -f /etc/skm-tunnel/tunnel.env ]]; then
  # shellcheck source=/dev/null
  source /etc/skm-tunnel/tunnel.env
fi

log "Enabling XFRM interface service on ${IPSEC_IFACE}"
systemctl enable --now "ipsec-xfrm@${IPSEC_IFACE}.service"

if [[ "${HEALTHCHECK_ENABLE:-true}" == "true" ]]; then
  case "${HEALTHCHECK_INTERVAL:-60}" in
    ''|*[!0-9]*) die "HEALTHCHECK_INTERVAL must be integer seconds" ;;
    *) ;;
  esac
  mkdir -p /etc/systemd/system/tunnel-health.timer.d
  cat > /etc/systemd/system/tunnel-health.timer.d/override.conf <<OVR
[Timer]
OnUnitActiveSec=${HEALTHCHECK_INTERVAL}s
OVR
  systemctl daemon-reload
  systemctl enable --now tunnel-health.timer
fi

if [[ "${FIREWALL_BACKEND}" == "auto" ]]; then
  if command -v nft >/dev/null 2>&1; then
    FIREWALL_BACKEND="nft"
  else
    FIREWALL_BACKEND="iptables"
  fi
fi

if [[ "${FIREWALL_BACKEND}" == "nft" ]]; then
  apply_nft
else
  apply_iptables
fi

log "Loading and initiating IPsec..."
swanctl --load-all
swanctl --initiate --child net || true

log "Done. Use scripts/status.sh to verify tunnel state."
