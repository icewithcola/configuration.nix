{
  lib,
  cfg,
  roaFile,
  cloud ? false,
  core ? true,
}:
let
  topology = import ./topology.nix;
  getIfName = name: "dn42-${name}";
  localLink = if cloud then topology.tencent.link else topology.rin.link;
  remoteLink = if cloud then topology.rin.link else topology.tencent.link;
  hostNet = "${topology.tencent.routerIp}/128";
  localNet = if cloud then hostNet else topology.subnet;
  remoteNet = if cloud then topology.subnet else hostNet;
in
''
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

  ${
    if cloud then
      "log syslog all;"
    else
      ''
        log syslog { warning, error, fatal };
        log "/var/log/bird/remote.log" { remote };
        log "/var/log/bird/bugs.log" { bug };
        log "/var/log/bird/trace.log" { trace };
        log "/var/log/bird/debug.log" { debug };
        log "/var/log/bird/info.log" { info };

      ''
  }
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
    return net ~ [fd00::/8{44,64}] && !(net ~ [fd7a:115c:a1e0::/48+]);
  }

  function is_valid_ipv4(prefix candidate) -> bool {
    return candidate ~ [ 172.20.0.0/14{21,32} ];
  }

  protocol kernel {
      scan time 20;

      ipv6 {
          import none;
          export filter {
              ${
                if core && !cloud then
                  "if source = RTS_STATIC then accept;"
                else
                  "if source = RTS_STATIC then reject;"
              }
              krt_prefsrc = OWNIP;
              accept;
          };
      };
  };

  protocol static origin {
      ${
        if cloud then "route ${cfg.routerIp}/128 via \"${topology.interface}\";" else "route OWNNET reject;"
      }

      ipv6 {
          import all;
          export none;
      };
  }

  template bgp dnpeers {
      local as OWNAS;
      path metric on;

      connect retry time 30;
      connect delay time 5;
      error wait time 60, 300;
      hold time 240;

      ${lib.optionalString (!cloud) ''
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

          import limit 3000 action block;
        };
      ''}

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
          export filter {
              if net = OWNNET then accept;
              if is_self_net() then reject;
              if is_valid_network() && source = RTS_BGP then accept;
              reject;
          };
          import limit 9000 action block;
      };
  }

  ${lib.optionalString core ''
    protocol bgp backbone {
        local ${localLink} as OWNAS;
        neighbor ${remoteLink} as OWNAS;
        interface "${topology.interface}";
        direct;
        hold time 30;
        ipv6 {
            gateway direct;
            next hop self;
            import table on;
            import filter {
                if net = ${remoteNet} then accept;
                if is_self_net() then reject;
                if is_valid_network() && roa_check(dn42_roa, net, bgp_path.last) = ROA_VALID then accept;
                reject;
            };
            export filter {
                if net = ${localNet} && source = RTS_STATIC then accept;
                if !is_self_net() && source = RTS_BGP && is_valid_network() then accept;
                reject;
            };
        };
    }
  ''}

  ${lib.concatLines (
    lib.mapAttrsToList (name: peer: ''
      protocol bgp dn42_${name} from dnpeers {
          neighbor ${lib.head (lib.splitString "/" peer.wireguard.EndPoint.PeerIP)} as ${builtins.toString peer.asn};
          interface "${getIfName name}";
      }
    '') cfg.peers
  )}
''
