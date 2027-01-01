{ config, ... }:
let
  topology = import ../../../dn42/topology.nix;
in
{
  kagura.dn42 = {
    enable = true;
    inherit (topology) asn subnet;
    inherit (topology.rin) routerId routerIp;
    corePublicKey = topology.tencent.publicKey;

    wireguard.PrivateKey = config.age.secrets.wireguard-dn42.path;

    peers = {
      "cryolitia" = {
        asn = 4242420994;
        wireguard = {
          PublicKey = "IGgMsGR/mzAMYj6VNivzDyk+x4iJf5HcXMACmX846XU=";
          EndPoint = {
            HostName = "cryolitia.loli.it.eu.org";
            Port = "22323";
            MyIP = "fdd2:4372:796f:fff0::2323:1/127";
            PeerIP = "fdd2:4372:796f:fff0::2323:0/127";
          };
        };
      };

      "asai" = {
        asn = 4242422790;
        wireguard = {
          PublicKey = "VnwnNOegbthY36PkitS24AtwN/t6BXcRfYCkogJLqQg=";
          mtu = 1420;
          EndPoint = {
            HostName = "sh01.dn42.asai.network";
            Port = "54001";
            MyIP = "fe80::2323:2791/127";
            PeerIP = "fe80::2323:2790/127";
          };
        };
      };

      "ggh" = {
        asn = 4242423310;
        wireguard = {
          PublicKey = "U6hJSU1yhVF2i3HV7PLzauMDaznNEA9uc98zggZTPTE=";
          mtu = 1420;
          EndPoint = {
            HostName = "47.117.69.0";
            Port = "22323";
            MyIP = "fe80::2323:3311/127";
            PeerIP = "fe80::2323:3310/127";
          };
        };
      };
    };
  };
}
