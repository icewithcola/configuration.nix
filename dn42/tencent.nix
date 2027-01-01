{
  pkgs,
  peers ? (import ./topology.nix).tencent.peers,
}:
let
  inherit (pkgs) lib;
  topology = import ./topology.nix;
  inherit (topology) tencent interface;
  cfg = tencent // {
    inherit (topology) asn subnet;
    inherit peers;
  };
  bird = import ./bird.nix {
    inherit lib cfg;
    cloud = true;
    roaFile = "/var/lib/dn42-roa/dn42_roa_bird2_6.conf";
  };
  # wg-quick loads the local key from disk. No private material enters Nix.
  tunnel = port: address: mtu: ''
    [Interface]
    Address = ${address}
    ListenPort = ${toString port}
    MTU = ${toString mtu}
    Table = off
    PostUp = wg set %i private-key /etc/wireguard/dn42.key

    [Peer]
    AllowedIPs = fd00::/8, fe80::/10
  '';
  core = tunnel topology.port "${tencent.link}/64, ${tencent.routerIp}/128" 1380 + ''
    PublicKey = @RIN_PUBLIC_KEY@
  '';
  external = lib.mapAttrs' (
    name: peer:
    let
      wg = peer.wireguard;
      ep = wg.EndPoint;
      port = lib.toInt (lib.removePrefix "42424" (toString peer.asn));
    in
    assert builtins.match "[A-Za-z0-9_]{1,10}" name != null && name != "core";
    lib.nameValuePair "dn42-${name}" (
      tunnel port ep.MyIP (wg.mtu or 1380)
      + ''
        PublicKey = ${wg.PublicKey}
      ''
      + lib.optionalString (ep ? HostName) ''
        Endpoint = ${ep.HostName}:${ep.Port}
      ''
    )
  ) cfg.peers;
  files = external // {
    "${interface}" = core;
  };
in
pkgs.runCommand "dn42-tencent-sh" { nativeBuildInputs = [ pkgs.bird2 ]; } ''
  mkdir -p "$out"
  cp ${pkgs.writeText "bird.conf" bird} "$out/bird.conf"
  cp ${../assets/dn42/dn42_roa_bird2_6.conf} "$out/roa.conf"
  cp ${./update-roa.sh} "$out/update-roa.sh"
  install -m755 ${../scripts/setup-tencent-dn42.sh} "$out/setup"
  ${lib.concatStringsSep "\n" (
    lib.mapAttrsToList (name: content: ''
      cp ${pkgs.writeText name content} "$out/${name}.conf"
    '') files
  )}
  sed "s|/var/lib/dn42-roa/dn42_roa_bird2_6.conf|$out/roa.conf|" "$out/bird.conf" > test.conf
  bird -p -c "$PWD/test.conf"
''
