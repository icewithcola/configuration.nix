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
