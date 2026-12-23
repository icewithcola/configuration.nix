# https://github.com/AsterisMono/flake/blob/main/nixosModules/services/dn42.nix
{
  lib,
  pkgs,
  config,
  ...
}:
let
  cfg = config.kagura.dn42;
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
      };

    networking.networkmanager.ensureProfiles.profiles."dn42-dummy" =
      let
        subnet = lib.last (lib.splitString "/" cfg.subnet);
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
      config = ''
        ################################################
        #               Variable header                #
        ################################################

        define OWNAS = ${builtins.toString cfg.asn};
        define OWNIP = ${cfg.routerIp};
        define OWNNET = ${cfg.subnet};
        define OWNNETSET = [${cfg.subnet}+];

        ################################################
        #                 Header end                   #
        ################################################

        log syslog { warning, error, fatal };
        log "/var/log/bird/remote.log" { remote };
        log "/var/log/bird/bugs.log" { bug };
        log "/var/log/bird/trace.log" { trace };
        log "/var/log/bird/debug.log" { debug };
        log "/var/log/bird/info.log" { info };

        router id ${cfg.routerId};

        protocol device {
            scan time 10;
        }

        function is_self_net() -> bool {
          return net ~ OWNNETSET;
        }

        roa6 table dn42_roa;

        protocol static {
            roa6 { table dn42_roa; };
            include "${roaFile}";
        };

        function is_valid_network() -> bool {
          return net ~ [
            fd00::/8{44,64}
          ];
        }

        function is_valid_ipv4(prefix net) -> bool {
          return net ~ [ 172.20.0.0/14{21,32} ];
        }

        protocol kernel {
            scan time 20;

            ipv6 {
                import none;
                export filter {
                    if source = RTS_STATIC then reject;
                    krt_prefsrc = OWNIP;
                    accept;
                };
            };
        };

        protocol static {
            route OWNNET reject;

            ipv6 {
                import all;
                export none;
            };
        }

        template bgp dnpeers {
            local as OWNAS;
            path metric 1;

            connect retry time 30;
            connect delay time 5;
            error wait time 60, 300;
            hold time 240;

            ipv4 {
              extended next hop on;
              import filter {
                  if is_valid_ipv4(net) then accept;
                  reject;
              };
              export filter {
                  if source ~ [RTS_STATIC, RTS_BGP] then accept;
                  reject;
              };

              import limit 1000 action block;
            };

            ipv6 {
                import table on;
                import filter {
                  if is_valid_network() && !is_self_net() then {
                    if (roa_check(dn42_roa, net, bgp_path.last) != ROA_VALID) then {
                      print "[dn42] ROA check failed for ", net, " ASN ", bgp_path.last;
                      reject;
                    } else accept;
                  } else reject;
                };
                export filter { if is_valid_network() && source ~ [RTS_STATIC, RTS_BGP] then accept; else reject; };
                import limit 9000 action block;
            };
        }

        ${lib.concatLines (
          lib.mapAttrsToList (name: peer: ''
            protocol bgp dn42_${name} from dnpeers {
                neighbor ${lib.head (lib.splitString "/" peer.wireguard.EndPoint.PeerIP)} as ${builtins.toString peer.asn};
                interface "${getIfName name}";
            }
          '') cfg.peers
        )}
      '';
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
      ];
      serviceConfig = {
        Type = "oneshot";
        ProtectSystem = "strict";
        ReadWritePaths = [ roaDirectory ];
        PrivateTmp = true;
      };
      script = ''
        set -euo pipefail
        birdc=${lib.getExe' config.services.bird.package "birdc"}
        pending="${roaDirectory}/.reload-pending"
        # Complete a reload if a previous update was interrupted after publication.
        if [ -e "$pending" ]; then
          "$birdc" configure
          rm -f "$pending"
        fi

        workdir=$(mktemp -d "${roaDirectory}/.update.XXXXXXXX")
        trap 'rm -rf "$workdir"' EXIT

        ${lib.getExe pkgs.curl} --fail --silent --show-error --location \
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

        if cmp -s "$workdir/roa.conf" "${roaFile}"; then
          exit 0
        fi

        # Check the complete BIRD configuration against the candidate file.
        sed "s|${roaFile}|$workdir/roa.conf|" /etc/bird/bird.conf > "$workdir/bird.conf"
        ${lib.getExe' config.services.bird.package "bird"} -p -c "$workdir/bird.conf"

        chmod 0644 "$workdir/roa.conf"
        ln "${roaFile}" "$workdir/previous"
        touch "$pending"
        mv -f "$workdir/roa.conf" "${roaFile}"
        if ! "$birdc" configure; then
          mv -f "$workdir/previous" "${roaFile}"
          if "$birdc" configure; then
            rm -f "$pending"
          fi
          exit 1
        fi
        rm -f "$pending"
      '';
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
