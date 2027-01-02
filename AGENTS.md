# Repository status and contributor guide

Status is a configuration snapshot, not a statement about the live machines.
Last reviewed **2027-01-02** for rin nginx logging and default hosts.
Refresh this section
when the declared host topology, inputs, or pending work changes.

## Current repository state

The flake targets `x86_64-linux` and discovers all host directories, currently
producing `emilia`, `kagura-notebook`, and `rin` configurations. Shared NixOS
defaults are in `common.nix`; shared user configuration is managed by Home
Manager in `home/`.

Agenix secrets are explicitly selected per host in `secrets/default.nix`;
unknown hosts receive none by default. Emilia only receives `tailscale-emilia`
and `garage-env`, since its identity is not a recipient of the shared secrets. Nix includes the
GitHub token only where that secret is declared, and TLS secrets are restricted
to rin. Recipient declarations remain in `secrets/secrets.nix`.

| Input | Declared channel | Locked revision | Lock timestamp |
| --- | --- | --- | --- |
| `nixpkgs` | `nixos-unstable` | `02c087f3fe673c9e317f206a627cb6b910336dbe` | 2026-10-20 |
| `nixpkgs-stable` | `nixos-25.11` | `b6018f87da91d19d0ab4cf979885689b469cdd41` | 2026-06-30 |
| `home-manager-nixos` | `master`, follows `nixpkgs` | `ec80131710bffcdf3b8498cf41f3a0579833b023` | 2026-10-20 |
| `niri` | `sodiboo/niri-flake`, follows `nixpkgs` | `9ee3e13b60643448228353097880521658b2fe0e` | 2026-08-04 |
| `kagura-pkgs` | `icewithcola/nur-packages`, follows `nixpkgs` | `89c945a556915c18fa75d722d2c32f6bc75a5ae2` | 2026-07-16 |
| `agenix` | `ryantm/agenix` | `5e5b88a0c8e56f291a108c2fe9934054d9745b2e` | 2026-10-20 |

`pkgs` always refers to the rolling `nixos-unstable` input. `pkgs-stable` is
imported only for intentional compatibility pins; today it supplies
`telegram-desktop` on `kagura-notebook`. The notebook also pins
`kagura-pkgs.google-chrome-138`; do not replace either without testing the
reason the pin exists.

`nix flake check --no-build` passed for all three hosts at this snapshot. The
working tree was clean before the emilia disk-footprint reduction. This document
replaces the former `GEMINI.md`.

## Declared host topology

### `kagura-notebook`

- Btrfs root with separate `/.snapshots`, `/home`, and `/var/log` subvolumes;
  weekly Btrfs scrub and zram are enabled.
- Uses `linuxPackages_latest`, systemd-boot, NetworkManager, and the
  Qualcomm connectivity-check URL. Its global firewall is disabled.
- Is the GUI/development machine: SDDM on Wayland, Plasma 6, Niri, Fcitx5,
  PipeWire, Bluetooth, Steam, Docker, Incus, libvirt and virt-manager.
- Home Manager enables the GUI, development, and network package sets.
- Tailscale is a client in the `dace-teeth` tailnet. Its auth key comes from
  agenix.
- Fingerprint authentication (`hosts/kagura-notebook/host-specific/fingerprint.nix`)
  uses a host-local `buxel/libfprint` (`goodixtls511`) override for the Goodix
  GF511 (`27c6:5110`) sensor with `services.fprintd.enablePam = false`, plus
  audited patches under `hosts/kagura-notebook/host-specific/fingerprint-patches/`
  adding the pre-activation `0xd4` wake required by Huawei `NBLL-WXX9` after
  power-up/deep suspend/failed TLS (`buxel/libfprint#5`, hardened for cancel and
  `NO_DEVICE`), cancellation and TLS-failure completion (`buxel/libfprint#3` and
  `iHat3Microsoft/libfprint@ecec43c9`), and read-loop USB-error termination
  (`buxel/libfprint#1`).
  Fingerprint auth is enabled on Plasma 6 lockscreen (`kde-fingerprint`), Niri
  `swaylock` (password-first, empty Enter triggers fingerprint), `sudo`, and
  `polkit-1`, while SDDM/`login` stays password-only so KWallet and GNOME
  Keyring auto-unlock cleanly. `scripts/provision-goodix-5110.sh` (separate from
  the flake; read-only `--probe` by default, explicit `--apply` for provisioning)
  and `docs/fingerprint/README.md` cover one-time PSK/firmware provisioning and
  usage. One-time PSK provisioning and initial enrollment/`sudo` auth were
  verified on 2026-12-26; deploying the newly added `fingerprint-patches/` is
  pending.

### `rin`

- Intel server with an RDP-only XFCE desktop using systemd-boot and the
  regular kernel. `/` is ext4; `/mnt/ssd128` is Btrfs (`nofail`, `noatime`,
  `compress=zstd:3`) and is scrubbed weekly. `/tmp` is tmpfs and zram is disabled.
- xrdp listens on TCP 3389 and starts XFCE with a dedicated D-Bus session.
  The local X server and graphical login remain disabled. RDP uses existing
  system-account passwords; no credentials are declared here.
- NetworkManager declares `enp8s0` as the main LAN with the DN42 next hop
  and `enp7s0f1` as the sole physical port of `br-cm` (2026-12-24); do not alter those
  settings remotely without a confirmed recovery path. The global firewall is
  disabled; Tailscale enables nftables and trusts `tailscale0` when routing.
- Runs SSH, Docker (rootless support enabled), libvirt, Incus bridged to
  `br-cm`, qBittorrent Enhanced nox, nginx, Home Assistant, Tailscale, DDNS,
  DN42/BIRD2, the NVIDIA container toolkit, and daily Immich rsync backup from
  `/opt/immich-app/library/` to `/mnt/ssd128/immich/library`.
- Home Assistant's internal/default URL is `https://ha.home.lolicon.cyou`.
  nginx listens on `192.168.114.167:443` and proxies to the loopback-only
  backend at `127.0.0.1:18123`; Tailscale clients use the advertised LAN route.
- nginx logs the requested host, selected site and listener port. Each HTTPS
  listener rejects unknown or missing SNI. Keep default hosts aligned with
  any new listeners. Deployment is pending.
- Home Assistant 2026.8 ignores HTTP YAML after its one-time migration. The
  host module therefore manages `.storage/http` before service startup; keep
  listener and trusted-proxy changes in that generated storage record.
- Home Assistant includes Xiaomi's official `xiaomi_home` custom integration.
  Version 0.4.7 still hardcodes an OAuth callback to `homeassistant.local`,
  which is intentionally not exposed by the nginx configuration.
- The Nix-managed `Kagura's home` YAML dashboard is colocated with the host
  module in `hosts/rin/host-specific/home-assistant/`. The `机柜` section is
  monitoring-only and must never expose a power-off or other writable entity.
- The dashboard includes `阳台插座` for the clothes dryer (`2247114190`,
  `xiaomi.plug.04`), with controls, power, fault status, and monthly energy on
  the home/balcony views. Its power and energy properties use MIoT service 11;
  the monthly meter accepts source-counter resets. The balcony view exposes
  the plug's separate delayed-on and delayed-off timers from MIoT service 8,
  with delay settings, enable switches, and remaining time. Live entity
  verification and deployment are pending.
- The adjacent `openwrt-traffic.nix` module polls the router at `192.168.114.1`
  over certificate-pinned ubus HTTPS using a read-only RPC account. Its password
  is agenix-managed for `hass`, encrypted only to rin's existing `kagura-nas`
  recipient. The dashboard's `网络` view shows WAN rates and daily/monthly usage.
- Runs the local `clash_config/proxy-checker/run.sh` as `kagura` with a Home
  Manager user timer, every three hours and five minutes after user manager startup.
  Checks use `br-cm`; successful runs upload combined selections to Cloudflare
  KV using the checkout's runtime `.env`. User lingering keeps it running after
  logout.
- Zellij Web runs as kagura's lingering Home Manager user service on
  `127.0.0.1:8082`. nginx proxies `term.home.lolicon.cyou` with WebSockets.
  The shared Telegram and terminal HTTPS listener on `100.112.3.53:443`
  accepts ingress only on `tailscale0` via nftables. Keep terminal session
  sharing opt-in. Create per-device tokens as kagura with
  `zellij web --create-token --token-name <device>` and keep them out of Git.
  Web access was reported working. The web service sets `TERM=xterm-256color`
  and nginx serves MesloLGS NF for the browser. On touch screens nginx adds
  CSS to expose Zellij's native Mobile UI switch even in desktop mode.
  Deployment and iPad verification of the switch are pending.
- Is a Tailscale exit node and advertises `192.168.114.0/24` and `fd00::/8`.
  nginx includes Tailscale-only HTTPS listener(s), waits for `tailscale0`, and
  uses agenix TLS material. DN42 uses WireGuard peers and BIRD route filters.
- The DN42 IPv6 ROA updater runs hourly and five minutes after boot via a
  systemd timer. It validates downloads from Burble, atomically replaces the
  persistent BIRD include under `/var/lib/dn42-roa/`, and reloads BIRD.
  The repository snapshot seeds the file only on first activation. IPv6 BGP
  import tables allow automatic route revalidation. Deployment is pending.
- On rin, `host-specific/dn42-readonly.nix` provides kagura with a
  passwordless WireGuard status helper and a restricted BIRD socket via
  the dn42-monitor group. Activation and a fresh login are required.
  Keep administrative BIRD access and WireGuard secrets out of these paths.
- BIRD limits imports per DN42 peer to 3000 IPv4 and 9000 IPv6 routes.
- The asai DN42 peer (AS4242422790) uses UDP 22790. On 2026-12-30 rin
  showed the new import limits, a working tunnel, a BGP TCP connection and
  IPv6 routes via asai.
- The Debian `tencent-sh` node has a standalone deployment bundle
  (`nix build .#dn42-tencent`) for local WireGuard termination and BIRD2.
  It initially has no external peers. Both nodes share AS4242422323 and
  `dn42/bird.nix`. Only rin originates the aggregate. The direct backbone
  uses CU (`enp8s0`) to Tencent UDP 23230, with IPv6 iBGP inside WireGuard.
  The cloud public key is set in `dn42/topology.nix`. Preserve the LAN next hop.
- On 2027-01-01 tencent-sh was provisioned with the backbone only. The old
  DN42 relay rules were removed. A UDP probe from rin reached the listener
  over CU. Rin activation, live handshake, routing and withdrawal tests are
  pending. Keep Tailscale management available. See `docs/dn42/README.md`
  and `docs/dn42/peering.md`. Keep IP addresses out of DN42 READMEs.
- Uses `nvidiaPackages.legacy_580`, a custom `memmap` boot parameter, and a
  oneshot service enabling C3/C6 CPU idle states. Treat kernel, driver, and
  boot changes as one compatibility unit.

### `emilia`

- Headless VPS using GRUB on `/dev/vda`, ext4 root, static IPv4/IPv6 on
  `ens18`, and no global firewall.
- Runs SSH, Garage v2 (`pkgs.garage_2`, currently 2.6.0), and Tailscale as a
  tagged global relay/exit node on port 32457.
- Garage serves the S3 API only on Tailscale (`100.79.31.14:3900`, region
  `garage`), with loopback-only RPC (`127.0.0.1:3901`) and admin
  (`127.0.0.1:3903`), `s3_web` disabled, LMDB (`replication_factor = 1`,
  `compression_level = "none"`), and storage under `/mnt/data/garage/{data,meta}`
  owned by a static `garage:garage` system user. Secrets (`GARAGE_RPC_SECRET`,
  `GARAGE_ADMIN_TOKEN`) come from agenix `garage-env` (`0400`). It guards on
  `/mnt/data` being mounted, orders after Tailscale autoconnect, and waits up
  to 120 seconds for `100.79.31.14` on `tailscale0`; `garage-prepare` creates
  `/mnt/data/garage/{meta,data}` only when `/mnt/data` is mounted.
- iSCSI has been removed from the configuration (deployment pending; the old
  `/mnt/data/iscsi.img` backing image on the server is left for manual cleanup).
- `/mnt/data` retains `nofail` so a missing data disk does not prevent boot.
- Uses the NixOS minimal profile and a host-specific Home Manager package list
  retaining terminal, monitoring, GnuPG, and network tools, without Kitty,
  fonts, Yazi, Hyfetch, or manuals. Other hosts retain the shared package sets.
- Nixpkgs remains pinned in the system registry by GitHub revision/hash rather
  than a store path, allowing unused source trees to be collected. Registry
  lookups may fetch the pinned source on demand.
- Collects garbage daily with seven-day generation retention, optimises the
  store daily, and triggers additional collection below 512 MiB free (aiming
  for 1 GiB). The persistent journal is capped at 100 MiB and stops growing
  below 512 MiB free; the runtime journal is capped at 32 MiB.
- Local builds before/after this change measured runtime closures of
  2.32 GiB / 1.57 GiB (32.6% smaller). This does not measure the live store;
  old generations and other GC roots retain paths until collected.

## Where to make changes

| Area | Location |
| --- | --- |
| Flake inputs, overlays, host generation | `flake.nix`, `flake.lock` |
| System defaults and baseline packages | `common.nix` |
| Host assembly and hardware/network/boot options | `hosts/<host>/` |
| Shared custom NixOS options | `nixosOptions/` |
| Shared NixOS services/programs | `services/`, `programs/` |
| Home Manager package groups and terminal config | `home/` |
| Niri, Waybar, and Fuzzel modules | `homeModules/`, `nixosModules/niri/` |
| Agenix declarations and encrypted secrets | `secrets/` |

Keep a change host-specific unless at least two hosts genuinely need the same
behaviour. Prefer native NixOS/Home Manager options and `lib.getExe` in unit
scripts over imperative setup.

## Safe workflow

Before modifying a host, inspect both its `default.nix` and
`configuration.nix`, along with any imported `host-specific` module. Do not
discard unrelated worktree changes. Format edited Nix files with `nix fmt`.

Use the narrowest suitable validation command:

```sh
nix flake check --no-build                    # evaluate all hosts
nix eval .#nixosConfigurations.<host>.config.system.build.toplevel
nixos-rebuild dry-build --flake .#<host>      # validate a target without activation
git diff --check
```

Never run `nixos-rebuild switch` or update the entire lock file unless the task
explicitly authorizes deployment or a full dependency refresh. For a deliberate
single-input upgrade, run `nix flake lock --update-input <input>`, inspect the
lock diff and release notes, then dry-build each affected host.

## Guardrails

- Never add decrypted credentials, Age private keys, API tokens, or TLS keys.
  Use the existing agenix flow and confirm every intended recipient.
- Treat changes to SSH, Tailscale, DN42, DDNS, nginx listeners, bridge
  topology, firewalls, boot loaders, filesystems, kernel parameters, NVIDIA,
  or storage mounts as outage-risking. Preserve an independent access path to
  a remote host before deployment.
- Build/test kernel, NVIDIA, Niri/Plasma, Incus/Docker, and package-set updates
  per host; their failures can be host-specific even though the flake evaluates.
