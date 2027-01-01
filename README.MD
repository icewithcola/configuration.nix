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

The DN42 configuration supports independent WireGuard and BIRD2 sessions on
`rin` and `tencent-sh`, linked by iBGP over a direct CU WireGuard tunnel.
See the [DN42 deployment guide](docs/dn42/README.md) for migration status.
