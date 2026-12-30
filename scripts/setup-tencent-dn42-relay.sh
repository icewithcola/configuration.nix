#!/usr/bin/env bash
# Run on tencent-sh: bash setup-tencent-dn42-relay.sh --check (default) or --apply.
# Relays encrypted WireGuard UDP to rin; no tunnel keys or BGP run here.
# Optional IPv4 alternative; retain the original DDNS endpoint as primary.
set -euo pipefail

action=${1:---check}
case "$action" in
  --check|--apply) ;;
  *) echo "Usage: $0 [--check|--apply]" >&2; exit 2 ;;
esac
[[ $# -le 1 && $EUID -eq 0 && $(hostname -s) == tencent-sh ]] || {
  echo "Run as root on tencent-sh with at most one argument." >&2
  exit 1
}

[[ $(ufw status) == 'Status: active'* ]]
[[ $(tailscale ip -4) == 100.82.71.15 ]]
[[ $(ip -4 route get 100.112.3.53) == *'dev tailscale0'* ]]
ip -4 address show dev ens5 | grep -q 'inet 10.0.0.12/'

candidate_dir=$(mktemp -d)
trap 'rm -rf -- "$candidate_dir"' EXIT

python3 - "$candidate_dir" <<'PY'
from pathlib import Path
import re
import sys

target = Path(sys.argv[1])
rules = Path('/etc/ufw/before.rules').read_text()

def remove_block(text, name):
    return re.sub(
        rf'(?m)^# BEGIN DN42 {name}\n.*?^# END DN42 {name}\n',
        '', text, flags=re.S,
    )

rules = remove_block(remove_block(rules, 'FILTER'), 'NAT')
if re.search(r'^\*nat\s*$', rules, re.M):
    raise SystemExit('An unmanaged NAT table exists in before.rules; merge it manually.')

forward = '''# BEGIN DN42 FILTER
-A ufw-before-forward -i ens5 -o tailscale0 -d 100.112.3.53/32 -p udp -m multiport --dports 20994,22790,23310 -m conntrack --ctstate DNAT -j ACCEPT
# END DN42 FILTER
'''
filter_start = rules.index('*filter\n')
filter_end = filter_start + re.search(r'^COMMIT$', rules[filter_start:], re.M).start()
rules = rules[:filter_end] + forward + rules[filter_end:]
rules = rules.rstrip() + '''
# BEGIN DN42 NAT
*nat
:PREROUTING ACCEPT [0:0]
:POSTROUTING ACCEPT [0:0]
-A PREROUTING -i ens5 -d 10.0.0.12/32 -p udp -m multiport --dports 20994,22790,23310 -j DNAT --to-destination 100.112.3.53
-A POSTROUTING -o tailscale0 -d 100.112.3.53/32 -p udp -m multiport --dports 20994,22790,23310 -m conntrack --ctstate DNAT --ctorigdst 10.0.0.12 -j SNAT --to-source 100.82.71.15
COMMIT
# END DN42 NAT
'''
(target / 'before.rules').write_text(rules)

sysctl = Path('/etc/ufw/sysctl.conf').read_text()
sysctl, count = re.subn(
    r'(?m)^#?net/ipv4/ip_forward=.*$', 'net/ipv4/ip_forward=1', sysctl,
)
if count != 1:
    raise SystemExit('Expected one IPv4 forwarding setting in /etc/ufw/sysctl.conf.')
(target / 'sysctl.conf').write_text(sysctl)
PY

# --test validates against the live kernel without committing any rules.
iptables-restore --test --noflush < "$candidate_dir/before.rules"
for file in before.rules sysctl.conf; do
  diff -u "/etc/ufw/$file" "$candidate_dir/$file" || [[ $? -eq 1 ]]
done

if [[ $action == --check ]]; then
  echo 'Validation passed. No configuration changed; use --apply to install.'
  exit 0
fi

backup_dir=$(mktemp -d /var/backups/dn42-relay.XXXXXXXX)
for file in before.rules sysctl.conf; do
  cp -p "/etc/ufw/$file" "$backup_dir/$file"
done
sysctl -n net.ipv4.ip_forward > "$backup_dir/ip_forward"

for file in before.rules sysctl.conf; do
  cat "$candidate_dir/$file" > "/etc/ufw/$file"
done
if ! ufw reload; then
  for file in before.rules sysctl.conf; do
    cp -p "$backup_dir/$file" "/etc/ufw/$file"
  done
  ufw reload
  sysctl -w "net.ipv4.ip_forward=$(cat "$backup_dir/ip_forward")"
  echo "Reload failed; restored configuration from $backup_dir." >&2
  exit 1
fi

echo "Installed. Backup: $backup_dir"
echo 'Ensure Tencent permits inbound UDP 20994, 22790 and 23310.'
echo 'Keep original DDNS endpoints as primary; use these if direct IPv6 is unreliable.'
echo 'Optional IPv4 endpoints: cryolitia=43.142.121.166:20994; asai=43.142.121.166:22790; ggh=43.142.121.166:23310.'
