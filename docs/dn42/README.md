# DN42 dual-router deployment

Both routers use AS4242422323. The original DDNS endpoint and existing peers
stay on rin. A peer can choose either node or negotiate two independent
WireGuard and eBGP sessions. Each node has its own key. Use distinct link
addresses for simultaneous sessions.

[Peer information template](peering.md) includes both public keys and the
per-peer port allocation convention.

On 2027-01-01 the Debian node was provisioned with the backbone only.
The old UFW relay was removed and a CU UDP probe reached the listener.
Rin activation and live WireGuard and BGP verification are pending.

```mermaid
flowchart LR
    A[Peer A] <-->|WireGuard and eBGP| R[rin]
    R <-->|CU direct WireGuard and iBGP| T[tencent-sh]
    T <-->|WireGuard and eBGP| B[Peer B]
```

## Read-only monitoring on rin

After activation, start a fresh login session as `kagura` to pick up the
`dn42-monitor` group and the Home Manager commands.

```sh
wg show
wg show all latest-handshakes
wg show dn42-asai transfer
birdc show protocols
birdc show route protocol backbone count
```

The WireGuard command invokes a fixed status helper via noninteractive sudo.
The helper hides private and preshared keys and rejects dump output.
The BIRD client connects to a separate server-restricted socket. Use
`sudo wg` or `sudo birdc` for administration with the usual authentication.

## Routing

- [Topology](../../dn42/topology.nix) defines the backbone and Tencent peers.
  [Rin peers](../../hosts/rin/host-specific/dn42.nix) retain their existing
  ports and endpoints. Rin initiates UDP 23230 over CU with a 25-second
  keepalive. A mark on the outer packets prevents fallback to the CM bridge.
  Keep Tailscale available for management.
- [BIRD policy](../../dn42/bird.nix) exchanges IPv6 routes with next-hop self.
  Rin originates the aggregate and retains the LAN next hop. Tencent learns
  the aggregate only over iBGP and withdraws it when that session fails.
  Its host route stays internal. Both nodes validate external IPv6 routes
  against local ROAs. Tencent peers can use public IPv4 or IPv6 for
  WireGuard. The CU backbone uses public IPv4. Both carry DN42 IPv6 routes.
- WireGuard automatic routes are disabled in dual-router mode. BIRD chooses
  the path for learned prefixes. Check for stale dummy and broad WireGuard
  routes after activation.

## First deployment

1. Keep independent management access and verify the CU path, unused
   addresses and Tencent endpoint. Allow UDP 23230 in the cloud security
   group. Keep BGP inside the tunnels.
2. Run `nix build .#dn42-tencent` and copy the contents of the result into
   a fresh root-owned directory on tencent-sh. On Debian install bird2,
   wireguard-tools, iproute2, iptables, ufw, python3, curl and gawk.
   Review any existing BIRD and UFW configuration.
3. Run `./setup --keygen` on Tencent as root. It reuses an existing key and
   prints only the public key. Set `tencent.publicKey` in the topology to
   that value. On rin obtain the existing public key using
   `sudo wg show dn42-asai public-key`.
4. On Tencent run `./setup --check "$RIN_PUBLIC_KEY"` with that public key.
   Inspect the rule diff. Explicit `./setup --apply "$RIN_PUBLIC_KEY"`
   installs the bundle, restarts WireGuard and BIRD, enables IPv6 forwarding,
   opens configured UDP ports and removes the managed relay blocks.
   Check the old entries are gone from `iptables-save -t nat`.
5. Evaluate and dry-build rin before activating the new generation.
   Check `wg show dn42-core`, `birdc show protocols all backbone` and
   `birdc show route protocol backbone` on both nodes. Verify reachability,
   MTU, CU egress and existing peers. Test withdrawal with
   `birdc disable backbone` on Tencent, inspect the aggregate, then restore
   with `birdc enable backbone`.
6. For rollback restore the preceding rin generation, stop the new cloud
   WireGuard units and timer, restore saved BIRD and UFW files and forwarding
   setting from the printed backup directory, remove the new sysctl override,
   reload UFW and restart prior services. Verify live NAT rules.

## Adding a Tencent peer

Add a `tencent.peers` entry following the rin peer fields. Omit the remote
hostname and port for a passive listener. Check the ASN-derived port and
security group, rebuild into a fresh directory and repeat check and apply.
Applying restarts all managed cloud tunnels. To retire a peer, disable its
wg-quick unit, remove its configuration and close its UFW and cloud ports
before applying the smaller bundle.

## ROA updates

`dn42-roa-update.timer` on each provisioned node fetches the IPv6 ROA list from Burble hourly,
with an additional run five minutes after boot. The updater validates the
download and candidate BIRD configuration before replacing the persistent
include file under `/var/lib/dn42-roa/` and reloading BIRD. Its BGP IPv6 import
tables allow automatic revalidation when the ROA table changes.

The checked-in ROA snapshot seeds the persistent file on first activation.
Later activations preserve the downloaded list, and failed updates retain the
previous list. Routine updates need no Git operation or system rebuild.

To request an immediate update and inspect the result, run on either node:

```sh
sudo systemctl start dn42-roa-update.service
journalctl -u dn42-roa-update.service -n 50
sudo birdc show route table dn42_roa count
```
