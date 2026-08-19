#!/usr/bin/env bash
set -Eeuo pipefail

# ============================================================
# AmneziaWG one-shot installer for Ubuntu/Debian
# ============================================================

AWG_IF="awg0"
AWG_PORT="51821"
AWG_NET="10.9.0.0/24"
SERVER_ADDR="10.9.0.1/24"
CLIENT_ADDR="10.9.0.5/32"

# AmneziaWG obfuscation parameters
JC="5"
JMIN="10"
JMAX="50"
S1="61"
S2="99"
H1="982689123"
H2="2000485206"
H3="2088980770"
H4="2146379452"

AWG_DIR="/etc/amnezia/amneziawg"
SERVER_CONF="${AWG_DIR}/${AWG_IF}.conf"
CLIENT_CONF="/root/${AWG_IF}-client.conf"

TOOLS_REPO="https://github.com/amnezia-vpn/amneziawg-tools.git"
GO_REPO="https://github.com/amnezia-vpn/amneziawg-go.git"
GO_VERSION="1.25.12"

log() {
  printf '\n\033[1;32m==> %s\033[0m\n' "$*"
}

warn() {
  printf '\n\033[1;33mWARNING: %s\033[0m\n' "$*" >&2
}

die() {
  printf '\n\033[1;31mERROR: %s\033[0m\n' "$*" >&2
  exit 1
}

cleanup() {
  ip link del awg-installer-test 2>/dev/null || true
}
trap cleanup EXIT

[[ $EUID -eq 0 ]] || die "Run this script as root."

export DEBIAN_FRONTEND=noninteractive

log "Installing dependencies"
apt-get update
apt-get install -y \
  git \
  build-essential \
  pkg-config \
  libmnl-dev \
  iproute2 \
  iptables \
  curl \
  ca-certificates \
  wget

log "Building and installing amneziawg-tools"
rm -rf /tmp/amneziawg-tools
git clone --depth=1 "$TOOLS_REPO" /tmp/amneziawg-tools

make -C /tmp/amneziawg-tools/src
make -C /tmp/amneziawg-tools/src install \
  WITH_WGQUICK=yes \
  WITH_SYSTEMDUNITS=yes

systemctl daemon-reload

command -v awg >/dev/null || die "awg was not installed"
command -v awg-quick >/dev/null || die "awg-quick was not installed"

if ! systemctl cat awg-quick@.service >/dev/null 2>&1; then
  die "awg-quick@.service was not installed"
fi

log "Checking native AmneziaWG kernel support"

NEED_USERSPACE=1
TEST_IF="awg-installer-test"

ip link del "$TEST_IF" 2>/dev/null || true

if ip link add "$TEST_IF" type amneziawg 2>/dev/null; then
  ip link del "$TEST_IF"
  NEED_USERSPACE=0
  log "Native AmneziaWG kernel support detected"
else
  warn "Native AmneziaWG kernel support not found"
fi

if [[ "$NEED_USERSPACE" -eq 1 ]]; then
  ARCH="$(dpkg --print-architecture)"

  case "$ARCH" in
    amd64)
      GO_ARCH="amd64"
      ;;
    arm64)
      GO_ARCH="arm64"
      ;;
    *)
      die "Unsupported architecture for automatic Go installation: $ARCH"
      ;;
  esac

  log "Installing Go ${GO_VERSION}"

  rm -rf /usr/local/go

  GO_TARBALL="/tmp/go${GO_VERSION}.linux-${GO_ARCH}.tar.gz"

  wget -q --show-progress \
    "https://go.dev/dl/go${GO_VERSION}.linux-${GO_ARCH}.tar.gz" \
    -O "$GO_TARBALL"

  tar -C /usr/local -xzf "$GO_TARBALL"

  export PATH="/usr/local/go/bin:$PATH"

  go version

  log "Building amneziawg-go"

  rm -rf /tmp/amneziawg-go
  git clone --depth=1 "$GO_REPO" /tmp/amneziawg-go

  make -C /tmp/amneziawg-go

  [[ -x /tmp/amneziawg-go/amneziawg-go ]] \
    || die "amneziawg-go build did not produce a binary"

  install -m 0755 \
    /tmp/amneziawg-go/amneziawg-go \
    /usr/bin/amneziawg-go

  command -v amneziawg-go >/dev/null \
    || die "amneziawg-go was not installed"
fi

log "Detecting external interface"

EXT_IF="$(
  ip -4 route show default |
  awk 'NR==1 {
    for (i=1; i<=NF; i++) {
      if ($i=="dev") {
        print $(i+1)
        exit
      }
    }
  }'
)"

[[ -n "$EXT_IF" ]] || die "Could not detect the default external interface"

echo "External interface: $EXT_IF"

log "Enabling IPv4 forwarding"

cat >/etc/sysctl.d/99-amneziawg.conf <<'EOF'
net.ipv4.ip_forward=1
EOF

sysctl --system >/dev/null

mkdir -p "$AWG_DIR"
chmod 700 "$AWG_DIR"

# ------------------------------------------------------------
# Reuse existing server config if it already exists.
# This prevents server keys from changing on every rerun.
# ------------------------------------------------------------

if [[ -f "$SERVER_CONF" ]]; then
  log "Existing server configuration found"
  warn "Keeping existing ${SERVER_CONF}; server keys will NOT be regenerated"

  chmod 600 "$SERVER_CONF"

  if [[ -f "$CLIENT_CONF" ]]; then
    chmod 600 "$CLIENT_CONF"
  fi

else
  log "Generating server and client keys"

  SERVER_PRIVATE="$(awg genkey)"
  SERVER_PUBLIC="$(printf '%s' "$SERVER_PRIVATE" | awg pubkey)"

  CLIENT_PRIVATE="$(awg genkey)"
  CLIENT_PUBLIC="$(printf '%s' "$CLIENT_PRIVATE" | awg pubkey)"

  log "Detecting public IPv4 address"

  PUBLIC_IP="$(curl -4fsS --max-time 10 https://api.ipify.org || true)"

  if [[ -z "$PUBLIC_IP" ]]; then
    warn "Public IPv4 address could not be detected automatically"
    PUBLIC_IP="SERVER_PUBLIC_IP"
  fi

  log "Creating server configuration"

  cat >"$SERVER_CONF" <<EOF
[Interface]
Address = ${SERVER_ADDR}
ListenPort = ${AWG_PORT}
PrivateKey = ${SERVER_PRIVATE}

Jc = ${JC}
Jmin = ${JMIN}
Jmax = ${JMAX}
S1 = ${S1}
S2 = ${S2}
H1 = ${H1}
H2 = ${H2}
H3 = ${H3}
H4 = ${H4}

PostUp = iptables -A FORWARD -i ${AWG_IF} -j ACCEPT; iptables -A FORWARD -o ${AWG_IF} -j ACCEPT; iptables -t nat -A POSTROUTING -s ${AWG_NET} -o ${EXT_IF} -j MASQUERADE
PostDown = iptables -D FORWARD -i ${AWG_IF} -j ACCEPT; iptables -D FORWARD -o ${AWG_IF} -j ACCEPT; iptables -t nat -D POSTROUTING -s ${AWG_NET} -o ${EXT_IF} -j MASQUERADE

[Peer]
PublicKey = ${CLIENT_PUBLIC}
AllowedIPs = ${CLIENT_ADDR}
EOF

  chmod 600 "$SERVER_CONF"

  log "Creating client configuration"

  cat >"$CLIENT_CONF" <<EOF
[Interface]
Address = ${CLIENT_ADDR}
PrivateKey = ${CLIENT_PRIVATE}
DNS = 1.1.1.1, 1.0.0.1

Jc = ${JC}
Jmin = ${JMIN}
Jmax = ${JMAX}
S1 = ${S1}
S2 = ${S2}
H1 = ${H1}
H2 = ${H2}
H3 = ${H3}
H4 = ${H4}

[Peer]
PublicKey = ${SERVER_PUBLIC}
AllowedIPs = 0.0.0.0/0, ::/0
Endpoint = ${PUBLIC_IP}:${AWG_PORT}
PersistentKeepalive = 25
EOF

  chmod 600 "$CLIENT_CONF"
fi

log "Stopping existing ${AWG_IF} interface if necessary"

if ip link show "$AWG_IF" >/dev/null 2>&1; then
  awg-quick down "$AWG_IF" || ip link del "$AWG_IF" || true
fi

log "Enabling and starting systemd service"

systemctl daemon-reload
systemctl enable --now "awg-quick@${AWG_IF}"

log "Verification"

echo
echo "systemd:"
systemctl is-enabled "awg-quick@${AWG_IF}"
systemctl is-active "awg-quick@${AWG_IF}"

echo
echo "AmneziaWG:"
awg show "$AWG_IF"

echo
echo "============================================================"
echo "AmneziaWG installation completed"
echo
echo "Server interface:   ${AWG_IF}"
echo "Server address:     ${SERVER_ADDR}"
echo "UDP port:           ${AWG_PORT}"
echo "External interface: ${EXT_IF}"
echo
echo "Server config:"
echo "  ${SERVER_CONF}"
echo
echo "Client config:"
echo "  ${CLIENT_CONF}"
echo
echo "Useful commands:"
echo "  awg show"
echo "  systemctl status awg-quick@${AWG_IF}"
echo "  systemctl restart awg-quick@${AWG_IF}"
echo "============================================================"
echo

if [[ -f "$CLIENT_CONF" ]]; then
  echo "Client configuration:"
  echo "------------------------------------------------------------"
  cat "$CLIENT_CONF"
  echo
fi