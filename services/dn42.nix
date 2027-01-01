# https://github.com/AsterisMono/flake/blob/main/nixosModules/services/dn42.nix
{
  lib,
  pkgs,
  config,
  ...
}:
let
  cfg = config.kagura.dn42;
  topology = import ../dn42/topology.nix;
  core = cfg.corePublicKey != null;
  initialRoa = ../assets/dn42/dn42_roa_bird2_6.conf;
  roaDirectory = "/var/lib/dn42-roa";
  roaFile = "${roaDirectory}/dn42_roa_bird2_6.conf";
  getIfName = name: "dn42-${name}";
  getPort = asn: lib.strings.toInt (lib.removePrefix "42424" (builtins.toString asn));

  generateWireguardConfig =
    name: peer:
    let
      ifname = getIfName name;
    in
    {
      interfaces."${ifname}" = {
        type = "wireguard";
        privateKeyFile = cfg.wireguard.PrivateKey;
        listenPort = getPort peer.asn;
        ips = [ peer.wireguard.EndPoint.MyIP ];
        allowedIPsAsRoutes = !core;
        mtu = peer.wireguard.mtu;
        peers = [
          {
            name = name;
            publicKey = peer.wireguard.PublicKey;
            endpoint = "${peer.wireguard.EndPoint.HostName}:${peer.wireguard.EndPoint.Port}";
            allowedIPs = [
              "fd00::/8"
              "fe80::/10"
              peer.wireguard.EndPoint.MyIP
              peer.wireguard.EndPoint.PeerIP
            ];
          }
        ];
      };
    };
in
{
  config = lib.mkIf (cfg.enable && cfg.peers != { }) {
    assertions =
      lib.mapAttrsToList (name: _: {
        assertion = !(lib.strings.hasInfix "-" name);
        message = "DN42 peer name '${name}' contains '-', which is a bird reserved symbol";
      }) cfg.peers
      ++ lib.mapAttrsToList (name: _: {
        assertion = builtins.stringLength (getIfName name) <= 15;
        message = "DN42 peer interface name '${getIfName name}' is longer than 15 characters, which exceeds Linux kernel's restriction";
      }) cfg.peers;

    boot.kernel.sysctl = {
      "net.ipv4.ip_forward" = 1;
      "net.ipv6.conf.default.forwarding" = 1;
      "net.ipv6.conf.all.forwarding" = 1;
      "net.ipv4.conf.default.rp_filter" = 0;
      "net.ipv4.conf.all.rp_filter" = 0;
    };

    networking.wireguard =
      let
        peersConfigList = lib.attrsets.mapAttrsToList generateWireguardConfig cfg.peers;
        peersConfig = builtins.foldl' lib.recursiveUpdate { } peersConfigList;
      in
      lib.recursiveUpdate peersConfig {
        enable = true;
        interfaces = lib.optionalAttrs core {
          "${topology.interface}" = {
            privateKeyFile = cfg.wireguard.PrivateKey;
            ips = [ "${topology.rin.link}/64" ];
            allowedIPsAsRoutes = false;
            mtu = 1380;
            # Use the normal CU default route. Never fail over to br-cm.
            fwMark = "0x2323";
            postSetup = ''
              ${pkgs.iptables}/bin/iptables -w -I OUTPUT -m mark --mark 0x2323 ! -o ${topology.rin.cu} -j REJECT
            '';
            postShutdown = ''
              ${pkgs.iptables}/bin/iptables -w -D OUTPUT -m mark --mark 0x2323 ! -o ${topology.rin.cu} -j REJECT
            '';
            peers = [
              {
                publicKey = cfg.corePublicKey;
                endpoint = "${topology.tencent.endpoint}:${toString topology.port}";
                persistentKeepalive = 25;
                allowedIPs = [
                  "fd00::/8"
                  "${topology.tencent.link}/128"
                ];
              }
            ];
          };
        };
      };

    networking.networkmanager.ensureProfiles.profiles."dn42-dummy" =
      let
        subnet = if core then "128" else lib.last (lib.splitString "/" cfg.subnet);
      in
      {
        connection = {
          autoconnect = "true";
          id = "dn42-dummy";
          interface-name = "dn42-dummy";
          type = "dummy";
        };
        ipv4.method = "disabled";
        ipv6 = {
          addr-gen-mode = "default";
          address1 = "${cfg.routerIp}/${subnet}";
          method = "manual";
        };
      };

    services.bird = {
      enable = true;
      package = pkgs.bird2;
      preCheckConfig = ''
        sed -i 's|${roaFile}|${initialRoa}|' bird.conf
      '';
      config = import ../dn42/bird.nix {
        inherit
          lib
          cfg
          roaFile
          core
          ;
      };
    };

    systemd.services.dn42-roa-update = {
      description = "Update DN42 IPv6 ROAs";
      wants = [ "network-online.target" ];
      requisite = [ "bird.service" ];
      after = [
        "network-online.target"
        "bird.service"
      ];
      path = [
        pkgs.coreutils
        pkgs.gawk
        pkgs.gnused
        pkgs.curl
        config.services.bird.package
      ];
      serviceConfig = {
        Type = "oneshot";
        ProtectSystem = "strict";
        ReadWritePaths = [ roaDirectory ];
        PrivateTmp = true;
      };
      script = builtins.readFile ../dn42/update-roa.sh;
    };

    systemd.timers.dn42-roa-update = {
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnBootSec = "5min";
        OnCalendar = "hourly";
        Persistent = true;
      };
    };

    systemd.tmpfiles.settings = {
      "10-dn42-roa" = {
        "${roaDirectory}".d = {
          user = "root";
          group = "root";
          mode = "0755";
        };
        "${roaFile}".C = {
          user = "root";
          group = "root";
          mode = "0644";
          argument = "${initialRoa}";
        };
      };
      "10-birdlogs" = {
        "/var/log/bird".d = {
          user = "bird";
          group = "bird";
          mode = "0755";
        };
      };
    };

    environment.systemPackages = [ pkgs.wireguard-tools ];
  };
}
