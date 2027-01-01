{
  asn = 4242422323;
  subnet = "fdcb:dded:cbcc::/48";
  port = 23230;
  interface = "dn42-core";
  rin = {
    routerIp = "fdcb:dded:cbcc::1";
    routerId = "192.168.149.167";
    link = "fe80::1";
    cu = "enp8s0";
  };
  tencent = {
    routerIp = "fdcb:dded:cbcc:2::1";
    routerId = "192.168.149.168";
    link = "fe80::2";
    endpoint = "43.142.121.166";
    # Set only after provisioning on tencent-sh. Never put private keys here.
    publicKey = "/ktXdTPZclEwEyN5BzbTZ3JT8OuXTqdbZjbnFyedb00=";
    # External sessions are opt-in, using the same fields as rin's peers.
    peers = { };
  };
}
