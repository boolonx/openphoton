#!/usr/bin/env bash
# Installs OpenPhoton as a service on an x86-64 Ubuntu/Debian VPS. Safe to run again to update or change settings.
#   sudo ./install.sh <domain-or-ip> [auth-url]
set -euo pipefail

HOST="${1:-}"; AUTH_URL="${2:-}"
die() { echo "error: $*" >&2; exit 1; }

[[ $EUID -eq 0 ]] || die "run this with sudo"
[[ -n "$HOST" ]] || die "usage: sudo ./install.sh <domain-or-ip> [auth-url]"
[[ "$HOST" =~ ^[A-Za-z0-9.-]+$ ]] || die "use a bare name like photon.example.com, without https:// or a port"
URL_RE='^https?://[^[:space:]"\\'"'"']+$'
[[ -z "$AUTH_URL" || "$AUTH_URL" =~ $URL_RE ]] || die "the auth URL must be a full address starting with https://"
[[ "$(uname -m)" == x86_64 ]] || die "this build needs an x86-64 VPS; this one is $(uname -m)"

HERE="$(cd "$(dirname "$0")" && pwd)"
SRC="$HERE"; [[ -f "$HERE/server/openphoton.dll" ]] && SRC="$HERE/server"
[[ -f "$SRC/openphoton.dll" && -f "$SRC/openphoton" ]] || die "put install.sh in the same folder as openphoton and openphoton.dll"
ARGS="--host $HOST"
if [[ -n "$AUTH_URL" ]]; then
    ESCAPED="${AUTH_URL//%/%%}"; ESCAPED="${ESCAPED//\$/\$\$}"   # % and $ are special in systemd units
    ARGS+=" --auth-url $ESCAPED --require-auth"
fi

export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq ufw ca-certificates openssl libstdc++6 >/dev/null

systemctl stop openphoton 2>/dev/null || true
pkill -x openphoton 2>/dev/null && sleep 1 || true   # a copy started by hand would hold the ports
mkdir -p /opt/openphoton
cp -r "$SRC/." /opt/openphoton/
rm -rf /opt/openphoton/.git
chown -R root:root /opt/openphoton
chmod -R u=rwX,go=rX /opt/openphoton
chmod 755 /opt/openphoton/openphoton

cat > /etc/systemd/system/openphoton.service <<UNIT
[Unit]
Description=OpenPhoton game server
Wants=network-online.target
After=network-online.target

[Service]
ExecStart=/opt/openphoton/openphoton $ARGS
WorkingDirectory=/opt/openphoton
DynamicUser=yes
Restart=always
RestartSec=3
KillSignal=SIGINT
TimeoutStopSec=10
NoNewPrivileges=yes
ProtectHome=yes

[Install]
WantedBy=multi-user.target
UNIT

# Keep SSH reachable before the firewall goes up, whatever port it is on.
SSH_PORTS="$( (sshd -T 2>/dev/null || /usr/sbin/sshd -T 2>/dev/null || true) | awk '$1=="port"{print $2}')"
for p in 22 $SSH_PORTS; do ufw allow "$p/tcp" >/dev/null; done
ufw allow 5055,5056,5058/udp >/dev/null
ufw allow 27000:27002/udp >/dev/null
ufw --force enable >/dev/null

systemctl daemon-reload
systemctl enable -q openphoton
systemctl restart openphoton
sleep 3
systemctl is-active -q openphoton || { journalctl -u openphoton -n 30 --no-pager; die "the server did not stay up; see the log above"; }

echo
echo "OpenPhoton is running and will start on boot."
echo "  Unity 'Server' field: $HOST   (port 0, UDP)"
echo "  Login check:          ${AUTH_URL:-off}"
echo "  Live log:             sudo journalctl -u openphoton -f"