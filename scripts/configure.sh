#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

ROLE=""
ENV_FILE=""

usage() {
  cat <<USAGE
Usage: $0 --role {ir|out} [--env /path/to/.env]
USAGE
}

log() {
  printf '[configure] %s\n' "$*"
}

die() {
  printf '[configure][error] %s\n' "$*" >&2
  exit 1
}

require_root() {
  if [[ "${EUID}" -ne 0 ]]; then
    die "Run as root (use sudo)."
  fi
}

escape_sed() {
  printf '%s' "$1" | sed -e 's/[\\&|]/\\&/g'
}

prompt_if_empty() {
  local var_name="$1"
  local prompt_text="$2"
  local secret="${3:-false}"
  if [[ -z "${!var_name:-}" ]]; then
    if [[ "${secret}" == "true" ]]; then
      read -r -s -p "${prompt_text}: " "$var_name"
      printf '\n'
    else
      read -r -p "${prompt_text}: " "$var_name"
    fi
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

render_template() {
  local template_file="$1"
  local output_file="$2"

  local local_public_esc remote_public_esc local_id_esc remote_id_esc if_id_esc psk_esc
  local_public_esc="$(escape_sed "${LOCAL_PUBLIC}")"
  remote_public_esc="$(escape_sed "${REMOTE_PUBLIC}")"
  local_id_esc="$(escape_sed "${LOCAL_ID}")"
  remote_id_esc="$(escape_sed "${REMOTE_ID}")"
  if_id_esc="$(escape_sed "${IF_ID}")"
  psk_esc="$(escape_sed "${PSK}")"

  sed \
    -e "s|__LOCAL_PUBLIC__|${local_public_esc}|g" \
    -e "s|__REMOTE_PUBLIC__|${remote_public_esc}|g" \
    -e "s|__LOCAL_ID__|${local_id_esc}|g" \
    -e "s|__REMOTE_ID__|${remote_id_esc}|g" \
    -e "s|__IF_ID__|${if_id_esc}|g" \
    -e "s|__PSK__|${psk_esc}|g" \
    "${template_file}" > "${output_file}"
}

build_firewall_fragments() {
  NFT_PREROUTING_RULES=""
  NFT_FORWARD_RULES=""
  NFT_POSTROUTING_RULES=""
  IPTABLES_NAT_RULES=""
  IPTABLES_FORWARD_RULES=""

  if [[ -z "${FORWARD_RULES}" ]]; then
    return
  fi

  IFS=',' read -r -a mappings <<< "${FORWARD_RULES}"
  for mapping in "${mappings[@]}"; do
    mapping="${mapping// /}"
    [[ -z "${mapping}" ]] && continue

    if [[ ! "${mapping}" =~ ^(tcp|udp):([0-9]+)->([0-9.]+):([0-9]+)$ ]]; then
      die "Invalid FORWARD_RULES entry: ${mapping}"
    fi

    proto="${BASH_REMATCH[1]}"
    public_port="${BASH_REMATCH[2]}"
    dst_ip="${BASH_REMATCH[3]}"
    dst_port="${BASH_REMATCH[4]}"

    NFT_PREROUTING_RULES+="    iifname \"${DEV_IFACE}\" ${proto} dport ${public_port} dnat to ${dst_ip}:${dst_port}"$'\n'
    NFT_FORWARD_RULES+="    iifname \"${DEV_IFACE}\" oifname \"${IPSEC_IFACE}\" ip daddr ${dst_ip} ${proto} dport ${dst_port} accept"$'\n'
    NFT_FORWARD_RULES+="    iifname \"${IPSEC_IFACE}\" oifname \"${DEV_IFACE}\" ip saddr ${dst_ip} ${proto} sport ${dst_port} accept"$'\n'
    NFT_POSTROUTING_RULES+="    oifname \"${IPSEC_IFACE}\" ip daddr ${dst_ip} ${proto} dport ${dst_port} masquerade"$'\n'

    IPTABLES_NAT_RULES+="-A PREROUTING -i ${DEV_IFACE} -p ${proto} --dport ${public_port} -j DNAT --to-destination ${dst_ip}:${dst_port}"$'\n'
    IPTABLES_NAT_RULES+="-A POSTROUTING -o ${IPSEC_IFACE} -p ${proto} -d ${dst_ip} --dport ${dst_port} -j MASQUERADE"$'\n'
    IPTABLES_FORWARD_RULES+="-A FORWARD -i ${DEV_IFACE} -o ${IPSEC_IFACE} -p ${proto} -d ${dst_ip} --dport ${dst_port} -j ACCEPT"$'\n'
    IPTABLES_FORWARD_RULES+="-A FORWARD -i ${IPSEC_IFACE} -o ${DEV_IFACE} -p ${proto} -s ${dst_ip} --sport ${dst_port} -j ACCEPT"$'\n'
  done
}

render_firewall_templates() {
  local nft_template ipt_template nft_output ipt_output
  nft_template="${REPO_ROOT}/firewall/nftables.conf.template"
  ipt_template="${REPO_ROOT}/firewall/iptables.rules.template"

  nft_output="/etc/skm-tunnel/nftables.conf"
  ipt_output="/etc/skm-tunnel/iptables.rules"

  local dev_iface_esc prerouting_esc forward_esc postrouting_esc nat_esc ipt_fwd_esc
  dev_iface_esc="$(escape_sed "${DEV_IFACE}")"
  prerouting_esc="$(escape_sed "${NFT_PREROUTING_RULES}")"
  forward_esc="$(escape_sed "${NFT_FORWARD_RULES}")"
  postrouting_esc="$(escape_sed "${NFT_POSTROUTING_RULES}")"
  nat_esc="$(escape_sed "${IPTABLES_NAT_RULES}")"
  ipt_fwd_esc="$(escape_sed "${IPTABLES_FORWARD_RULES}")"

  sed \
    -e "s|__DEV_IFACE__|${dev_iface_esc}|g" \
    -e "s|__NFT_PREROUTING_RULES__|${prerouting_esc}|g" \
    -e "s|__NFT_FORWARD_RULES__|${forward_esc}|g" \
    -e "s|__NFT_POSTROUTING_RULES__|${postrouting_esc}|g" \
    "${nft_template}" > "${nft_output}"

  sed \
    -e "s|__IPTABLES_NAT_RULES__|${nat_esc}|g" \
    -e "s|__IPTABLES_FORWARD_RULES__|${ipt_fwd_esc}|g" \
    "${ipt_template}" > "${ipt_output}"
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

require_root

if [[ -n "${ENV_FILE}" ]]; then
  [[ -f "${ENV_FILE}" ]] || die "Env file not found: ${ENV_FILE}"
  # shellcheck source=/dev/null
  set -a
  source "${ENV_FILE}"
  set +a
fi

IF_ID="${IF_ID:-42}"
IR_TUN_IP="${IR_TUN_IP:-10.50.0.1/30}"
OUT_TUN_IP="${OUT_TUN_IP:-10.50.0.2/30}"
IPSEC_IFACE="${IPSEC_IFACE:-ipsec0}"
HEALTHCHECK_ENABLE="${HEALTHCHECK_ENABLE:-true}"
HEALTHCHECK_INTERVAL="${HEALTHCHECK_INTERVAL:-60}"
FORWARD_RULES="${FORWARD_RULES:-}"

prompt_if_empty IR_PUBLIC "IR public IP"
prompt_if_empty OUT_PUBLIC "OUT public IP"
prompt_if_empty DEV_IFACE "Server network interface (e.g. eth0 or ens3)"
prompt_if_empty PSK "PSK secret" true

[[ -n "${IR_PUBLIC}" ]] || die "IR_PUBLIC is required"
[[ -n "${OUT_PUBLIC}" ]] || die "OUT_PUBLIC is required"
[[ -n "${DEV_IFACE}" ]] || die "DEV_IFACE is required"
[[ -n "${PSK}" ]] || die "PSK is required"

if [[ "${ROLE}" == "ir" ]]; then
  LOCAL_PUBLIC="${IR_PUBLIC}"
  REMOTE_PUBLIC="${OUT_PUBLIC}"
  LOCAL_TUN_IP="${IR_TUN_IP}"
  REMOTE_TUN_IP="${OUT_TUN_IP}"
else
  LOCAL_PUBLIC="${OUT_PUBLIC}"
  REMOTE_PUBLIC="${IR_PUBLIC}"
  LOCAL_TUN_IP="${OUT_TUN_IP}"
  REMOTE_TUN_IP="${IR_TUN_IP}"
fi

LOCAL_TUN_IP_HOST="${LOCAL_TUN_IP%%/*}"
REMOTE_TUN_IP_HOST="${REMOTE_TUN_IP%%/*}"
LOCAL_ID="${LOCAL_PUBLIC}"
REMOTE_ID="${REMOTE_PUBLIC}"
STRONGSWAN_SERVICE="$(detect_strongswan_service)"

log "Writing rendered configuration files..."
install -d -m 0750 /etc/skm-tunnel
install -d -m 0755 /etc/swanctl/conf.d

template="${REPO_ROOT}/config/swanctl/swanctl.${ROLE}.conf.template"
[[ -f "${template}" ]] || die "Template not found: ${template}"
render_template "${template}" /etc/swanctl/swanctl.conf
render_template "${REPO_ROOT}/config/swanctl/psk.conf.template" /etc/swanctl/conf.d/psk.conf
chmod 0640 /etc/swanctl/swanctl.conf /etc/swanctl/conf.d/psk.conf

build_firewall_fragments
render_firewall_templates
chmod 0640 /etc/skm-tunnel/nftables.conf /etc/skm-tunnel/iptables.rules

cat > /etc/skm-tunnel/tunnel.env <<ENV
ROLE=${ROLE}
IR_PUBLIC=${IR_PUBLIC}
OUT_PUBLIC=${OUT_PUBLIC}
LOCAL_PUBLIC=${LOCAL_PUBLIC}
REMOTE_PUBLIC=${REMOTE_PUBLIC}
DEV_IFACE=${DEV_IFACE}
IF_ID=${IF_ID}
IPSEC_IFACE=${IPSEC_IFACE}
LOCAL_TUN_IP=${LOCAL_TUN_IP}
REMOTE_TUN_IP=${REMOTE_TUN_IP}
LOCAL_TUN_IP_HOST=${LOCAL_TUN_IP_HOST}
REMOTE_TUN_IP_HOST=${REMOTE_TUN_IP_HOST}
FORWARD_RULES=${FORWARD_RULES}
STRONGSWAN_SERVICE=${STRONGSWAN_SERVICE}
HEALTHCHECK_ENABLE=${HEALTHCHECK_ENABLE}
HEALTHCHECK_INTERVAL=${HEALTHCHECK_INTERVAL}
ENV
chmod 0600 /etc/skm-tunnel/tunnel.env

install -m 0644 "${REPO_ROOT}/systemd/ipsec-xfrm@.service" /etc/systemd/system/ipsec-xfrm@.service
install -m 0644 "${REPO_ROOT}/systemd/tunnel-health.service" /etc/systemd/system/tunnel-health.service
install -m 0644 "${REPO_ROOT}/systemd/tunnel-health.timer" /etc/systemd/system/tunnel-health.timer

log "Configuration render complete."
