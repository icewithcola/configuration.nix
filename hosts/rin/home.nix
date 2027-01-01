{ lib, pkgs, ... }:
let
  proxyRepo = "/home/kagura/repo/clash_config";
in
{
  imports = [ ../../home ];

  kagura.home.pkgSets = {
    network = true;
    dev = true;
  };

  programs.chromium = {
    enable = true;
    commandLineArgs = [
      "--enable-unsafe-webgpu"
      "--enable-features=Vulkan"
      "--ignore-gpu-blocklist"
    ];
  };

  systemd.user.services.zellij-web = {
    Unit.Description = "Zellij web terminal";
    Service = {
      # Web sessions have no parent terminal to supply terminfo settings.
      Environment = [ "TERM=xterm-256color" ];
      ExecStart = "${lib.getExe pkgs.zellij} web --start --ip 127.0.0.1 --port 8082";
      Restart = "on-failure";
      RestartSec = "5s";
    };
    Install.WantedBy = [ "default.target" ];
  };

  # Replace the legacy links into ~/.local/state/proxy-update. Home Manager's
  # backupFileExtension does not handle existing symlinks.
  xdg.configFile."systemd/user/proxy-update.service".force = true;
  xdg.configFile."systemd/user/proxy-update.timer".force = true;

  systemd.user.services.proxy-update = {
    Unit.Description = "Check A/B proxies through br-cm and upload the selection";

    Service = {
      Type = "oneshot";
      WorkingDirectory = "${proxyRepo}/proxy-checker";
      ExecStart = "${lib.getExe pkgs.bash} ${proxyRepo}/proxy-checker/run.sh";
      Environment = [
        "PATH=${
          lib.makeBinPath [
            pkgs.nix
            pkgs.coreutils
            pkgs.bash
          ]
        }"
        "SSL_CERT_FILE=${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt"
      ];
      # The interactive launcher opens a terminal if it inherits display variables.
      UnsetEnvironment = [
        "DISPLAY"
        "WAYLAND_DISPLAY"
      ];
      TimeoutStartSec = "45min";
      UMask = "0077";
    };
  };

  systemd.user.timers.proxy-update = {
    Unit.Description = "Update selected proxy providers every three hours";
    Timer = {
      OnCalendar = "*-*-* 00/3:00:00";
      OnStartupSec = "5min";
      Persistent = true;
      RandomizedDelaySec = "30s";
      Unit = "proxy-update.service";
    };
    Install.WantedBy = [ "timers.target" ];
  };
}
