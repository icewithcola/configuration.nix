{
  config,
  lib,
  pkgs,
  ...
}:
{
  users.users.garage = {
    isSystemUser = true;
    group = "garage";
  };
  users.groups.garage = { };

  services.garage = {
    enable = true;
    package = pkgs.garage_2;
    environmentFile = config.age.secrets.garage-env.path;
    settings = {
      replication_factor = 1;
      db_engine = "lmdb";
      compression_level = "none";
      metadata_dir = "/mnt/data/garage/meta";
      data_dir = "/mnt/data/garage/data";
      rpc_bind_addr = "127.0.0.1:3901";
      rpc_public_addr = "127.0.0.1:3901";
      s3_api = {
        api_bind_addr = "100.79.31.14:3900";
        s3_region = "garage";
      };
      admin = {
        api_bind_addr = "127.0.0.1:3903";
      };
    };
  };

  # Create storage directories only when /mnt/data is actually mounted, avoiding
  # polluting the root filesystem when the nofail data disk is absent.
  systemd.services.garage-prepare = {
    description = "Prepare Garage storage directories on /mnt/data";
    after = [ "mnt-data.mount" ];
    requires = [ "mnt-data.mount" ];
    unitConfig = {
      RequiresMountsFor = [ "/mnt/data" ];
      ConditionPathIsMountPoint = "/mnt/data";
    };
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = "${lib.getExe' pkgs.coreutils "install"} -d -m 0750 -o garage -g garage /mnt/data/garage /mnt/data/garage/meta /mnt/data/garage/data";
    };
  };

  systemd.services.garage = {
    after = [
      "mnt-data.mount"
      "garage-prepare.service"
      "tailscaled.service"
      "tailscaled-autoconnect.service"
    ];
    requires = [
      "mnt-data.mount"
      "garage-prepare.service"
    ];
    wants = [
      "tailscaled.service"
      "tailscaled-autoconnect.service"
    ];
    unitConfig = {
      RequiresMountsFor = [ "/mnt/data" ];
      ConditionPathIsMountPoint = "/mnt/data";
    };
    preStart = lib.mkBefore ''
      until ${lib.getExe' pkgs.iproute2 "ip"} -4 -o address show dev tailscale0 2>/dev/null \
        | ${lib.getExe pkgs.gnugrep} -Fq ' inet 100.79.31.14/'; do
        if (( SECONDS >= 120 )); then
          echo "Timed out waiting for 100.79.31.14 on tailscale0; refusing to start Garage" >&2
          exit 1
        fi
        ${lib.getExe' pkgs.coreutils "sleep"} 1
      done
    '';
    serviceConfig = {
      DynamicUser = false;
      User = "garage";
      Group = "garage";
      ProtectSystem = "strict";
      TimeoutStartSec = "150s";
    };
  };
}
