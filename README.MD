# Kagura's NixOS Config

## Targets
- gui 就是有用户界面的
- gui + dev 就是可以开发的
- headless 就是服务器

# Modules
## niri
niri = home + nixos

包括了 niri + 启动 waybar + swaylock

## DN42

The original DDNS connection remains primary. An optional public IPv4 relay
through `tencent-sh` and Tailscale supports peers with IPv6 connectivity problems.
See the [DN42 architecture README](docs/dn42/README.md).
