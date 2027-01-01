#!/usr/bin/env bash
set -euo pipefail
roaDirectory=/var/lib/dn42-roa
roaFile=$roaDirectory/dn42_roa_bird2_6.conf
pending="$roaDirectory/.reload-pending"
# Complete a reload if a previous update was interrupted after publication.
if [ -e "$pending" ]; then
  birdc configure
  rm -f "$pending"
fi

workdir=$(mktemp -d "$roaDirectory/.update.XXXXXXXX")
trap 'rm -rf "$workdir"' EXIT

curl --fail --silent --show-error --location \
  --proto '=https' --proto-redir '=https' \
  --connect-timeout 15 --max-time 120 --retry 2 \
  --output "$workdir/download" \
  https://dn42.burble.com/roa/dn42_roa_bird2_6.conf

# Accept only ROA entries. Ignore generator comments and ordering changes.
awk '
  /^[[:space:]]*(#|$)/ { next }
  /^[[:space:]]*route[[:space:]]+[0-9a-fA-F:]+\/[0-9]+[[:space:]]+max[[:space:]]+[0-9]+[[:space:]]+as[[:space:]]+[0-9]+;[[:space:]]*$/ {
    print $1, $2, $3, $4, $5, $6
    count++
    next
  }
  { invalid = 1; exit }
  END {
    if (invalid || count == 0) {
      print "Invalid or empty DN42 ROA download" > "/dev/stderr"
      exit 1
    }
  }
' "$workdir/download" | LC_ALL=C sort -u > "$workdir/roa.conf"

if cmp -s "$workdir/roa.conf" "$roaFile"; then
  exit 0
fi

# Check the complete BIRD configuration against the candidate file.
sed "s|$roaFile|$workdir/roa.conf|" /etc/bird/bird.conf > "$workdir/bird.conf"
bird -p -c "$workdir/bird.conf"

chmod 0644 "$workdir/roa.conf"
ln "$roaFile" "$workdir/previous"
touch "$pending"
mv -f "$workdir/roa.conf" "$roaFile"
if ! birdc configure; then
  mv -f "$workdir/previous" "$roaFile"
  if birdc configure; then
    rm -f "$pending"
  fi
  exit 1
fi
rm -f "$pending"
