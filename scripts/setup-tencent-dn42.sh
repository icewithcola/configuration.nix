#!/usr/bin/env bash
# Run from the generated Debian bundle. Never send the private key to rin.
set -euo pipefail
cd "$(dirname "$0")"
action=${1:---check}
[[ $EUID == 0 && $(hostname -s) == tencent-sh && $# -le 2 ]]
[[ $(tailscale ip -4) == 100.82.71.15 ]]
[[ $(ufw status) == 'Status: active'* ]]
grep -qx IPV6=yes /etc/default/ufw
ip -4 addr show ens5 | grep -q 'inet 10.0.0.12/'
key=/etc/wireguard/dn42.key
case "$action" in
  --keygen)
    umask 077
    install -d -m700 /etc/wireguard
    if [[ ! -e $key ]]; then
      (set -C; wg genkey > "$key")
    fi
    wg pubkey < "$key"
    exit ;;
  --check|--apply) ;;
  *) echo "Usage: $0 --keygen | [--check | --apply] RIN_PUBLIC_KEY" >&2; exit 2 ;;
esac
[[ ${2:-} =~ ^[A-Za-z0-9+/]{43}=$ ]] || { echo "Pass rin's WG public key as argument 2" >&2; exit 2; }
[[ -s $key && $(stat -c '%u:%a' "$key") == 0:600 ]]
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
roa=/var/lib/dn42-roa/dn42_roa_bird2_6.conf
candidate=roa.conf
if [[ -s $roa ]]; then candidate=$roa; fi
sed "s|$roa|$(realpath "$candidate")|" bird.conf > "$work/bird.conf"
bird -p -c "$work/bird.conf"

# Remove only blocks owned by the retired relay installer.
python3 - "$work" <<'PY'
import pathlib, re, sys
target = pathlib.Path(sys.argv[1])
rules = pathlib.Path('/etc/ufw/before.rules').read_text()
for block in ['FILTER', 'NAT']:
    rules = re.sub(rf'(?ms)^# BEGIN DN42 {block}\n.*?^# END DN42 {block}\n', '', rules)
if 'BEGIN DN42' in rules or 'END DN42' in rules:
    raise SystemExit('Malformed relay rules')
(target / 'before.rules').write_text(rules)
PY
iptables-restore --test --noflush < "$work/before.rules"
diff -u /etc/ufw/before.rules "$work/before.rules" || [[ $? == 1 ]]
declare -A ports=()
for file in dn42-*.conf; do
  sed "s|@RIN_PUBLIC_KEY@|$2|" "$file" > "$work/$file"
  chmod 600 "$work/$file"
  wg-quick strip "$work/$file" >/dev/null
  port=$(awk '/^ListenPort/ {print $3}' "$file")
  [[ $port =~ ^[0-9]+$ && $port -le 65535 && $port -gt 0 && ! -v ports[$port] ]]
  ports[$port]=1
  echo "${file%.conf} will listen on UDP $port"
done
for file in /etc/wireguard/dn42-*.conf; do
  [[ ! -e $file || -f $work/${file##*/} ]] || { echo "Retire $file before applying" >&2; exit 1; }
done
[[ $action == --apply ]] || exit 0
backup=$(mktemp -d /var/backups/dn42.XXXXXXXX)
echo "Pre-change files saved under $backup"
cp -a /etc/ufw /etc/bird "$backup/"
for file in /etc/wireguard/dn42-*.conf; do
  if [[ -f $file ]]; then cp -p "$file" "$backup/"; fi
done
sysctl -n net.ipv6.conf.all.forwarding > "$backup/forwarding"
install -d -m755 /var/lib/dn42-roa
if [[ ! -s $roa ]]; then install -m644 roa.conf "$roa"; fi
install -m644 bird.conf /etc/bird/bird.conf
install -m755 update-roa.sh /usr/local/sbin/dn42-roa-update
cat > /etc/systemd/system/dn42-roa-update.service <<'UNIT'
[Service]
Type=oneshot
ExecStart=/usr/local/sbin/dn42-roa-update
ProtectSystem=strict
ReadWritePaths=/var/lib/dn42-roa
PrivateTmp=yes
UNIT
cat > /etc/systemd/system/dn42-roa-update.timer <<'UNIT'
[Timer]
OnBootSec=5min
OnCalendar=hourly
Persistent=yes
[Install]
WantedBy=timers.target
UNIT
systemctl daemon-reload
for file in dn42-*.conf; do
  unit="wg-quick@${file%.conf}"
  install -m600 "$work/$file" "/etc/wireguard/$file"
  systemctl enable "$unit"
  systemctl restart "$unit"
done
systemctl enable bird
systemctl restart bird
systemctl enable --now dn42-roa-update.timer
printf 'net.ipv6.conf.all.forwarding=1\n' > /etc/sysctl.d/90-dn42.conf
sysctl -p /etc/sysctl.d/90-dn42.conf
for port in "${!ports[@]}"; do
  ufw allow in on ens5 proto udp to any port "$port" comment 'DN42 WireGuard'
done
ufw allow in on dn42+ proto tcp from fe80::/10 to any port 179
ufw allow in on dn42+ proto tcp from fd00::/8 to any port 179
ufw route allow in on dn42+ out on dn42+ from fd00::/8 to fd00::/8
cat "$work/before.rules" > /etc/ufw/before.rules
if ! ufw reload; then
  cp "$backup/ufw/before.rules" /etc/ufw/before.rules
  ufw reload
  exit 1
fi
# UFW reload can leave the former NAT entries in the live table.
while read -r op chain args; do
  [[ $op == -A ]] || continue
  read -ra fields <<< "$args"
  while iptables -w -t nat -C "$chain" "${fields[@]}" 2>/dev/null; do
    iptables -w -t nat -D "$chain" "${fields[@]}"
  done
done < <(sed -n '/^# BEGIN DN42 NAT$/,/^# END DN42 NAT$/p' "$backup/ufw/before.rules")
birdc show protocols
