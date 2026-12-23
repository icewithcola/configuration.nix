# DN42 architecture

`rin` is our DN42 router. It terminates WireGuard tunnels and runs BIRD for
BGP peering and route filtering. The original DDNS endpoint remains the
primary way for peers to connect.

For peers with unreliable or unavailable public IPv6 connectivity,
`tencent-sh` provides an optional public IPv4 endpoint. It forwards encrypted
WireGuard UDP over Tailscale to the same router.

## Connection paths

```mermaid
flowchart LR
    peer[DN42 peer] -->|Primary: original DDNS endpoint|rin[rin: WireGuard and BIRD]
    peer -->|Optional: public IPv4 UDP|relay[tencent-sh: UDP relay]
    relay -->|Encrypted WireGuard UDP over Tailscale|rin
```

| Component | Role |
| --- | --- |
| `rin` | Owns the WireGuard tunnels, keys, BGP sessions, and DN42 routing policy. |
| Original DDNS endpoint | Provides the normal direct connection to `rin`. |
| `tencent-sh` | Relays UDP for peers that need an IPv4 alternative. |
| Tailscale | Connects the relay to `rin` over the private tailnet. |

The relay uses destination and source NAT so replies return through it.
WireGuard remains encrypted between the DN42 peer and `rin`; the relay does
not need WireGuard private keys and does not run BGP. Each peer has a dedicated
WireGuard interface and relay port.

Public IPv4 is only the transport for the alternative path. DN42 IPv6 traffic
still travels inside the WireGuard tunnel.

## Choosing a path

- Keep using the original DDNS endpoint when direct connectivity works.
- If a peer has IPv6 connectivity problems, that peer can select its assigned
  IPv4 relay endpoint and initiate a WireGuard handshake. The same tunnel keys,
  tunnel addresses, and BGP settings apply on either path.

The relay is an additional connection option. Existing peer configurations
remain unchanged, and there is no automatic endpoint failover. After a peer
connects through the relay, `rin` learns that path from authenticated WireGuard
packets and returns traffic through it. Its configured direct peer endpoints
remain available at interface startup.

## Configuration locations

- [Router and peer configuration](../../hosts/rin/host-specific/dn42.nix)
- [Shared WireGuard and BIRD service](../../services/dn42.nix)
- [DN42 options](../../nixosOptions/dn42/default.nix)
- [External relay installer](../../scripts/setup-tencent-dn42-relay.sh)

The router is managed by the NixOS flake. The external relay runs Debian with
UFW and is managed separately by the installer. Its default `--check` mode
validates the proposed rules; `--apply` installs them with backups. Cloud
firewall rules and tailnet policy must permit the relay traffic.

## ROA updates

`dn42-roa-update.timer` on `rin` fetches the IPv6 ROA list from Burble hourly,
with an additional run five minutes after boot. The updater validates the
download and candidate BIRD configuration before replacing the persistent
include file under `/var/lib/dn42-roa/` and reloading BIRD. Its BGP IPv6 import
tables allow automatic revalidation when the ROA table changes.

The checked-in ROA snapshot seeds the persistent file on first activation.
Later activations preserve the downloaded list, and failed updates retain the
previous list. Routine updates need no Git operation or system rebuild.

To request an immediate update and inspect the result, run on `rin`:

```sh
sudo systemctl start dn42-roa-update.service
journalctl -u dn42-roa-update.service -n 50
sudo birdc show route table dn42_roa count
```
