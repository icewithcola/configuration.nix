{
  lib,
  pkgs,
  ...
}:
{
  imports = [ ./hardware-configuration.nix ];

  boot = {
    kernelPackages = pkgs.linuxPackages;
    kernelParams = [
      "nomodeset"
      "memmap=4M$0x1572400000"
    ];
    loader = {
      systemd-boot = {
        enable = true;
        configurationLimit = 7;
      };
      efi = {
        efiSysMountPoint = "/boot";
        canTouchEfiVariables = true;
      };
    };
    tmp.useTmpfs = true;
  };

  networking = {
    hostName = "rin";
    networkmanager = {
      enable = true;
      settings.connectivity = {
        enabled = true;
        uri = "http://www.qualcomm.cn/generate_204";
        response = "";
      };
      ensureProfiles.profiles = {
        "rin-lan" = {
          connection = {
            id = "rin-lan";
            type = "ethernet";
            interface-name = "enp8s0";
            autoconnect-priority = 100;
          };
          ipv4 = {
            method = "auto";
            route-metric = 50;
          };
          ipv6 = {
            method = "auto";
            route-metric = 50;
            # J1900 uses Rin as its DN42 next hop.
            address1 = "fdcb:dded:cbcc::1/64";
          };
        };

        "br-cm" = {
          connection = {
            id = "br-cm";
            type = "bridge";
            interface-name = "br-cm";
          };
          ipv4 = {
            method = "auto";
            route-metric = 425;
          };
          ipv6 = {
            method = "auto";
            route-metric = 425;
          };
        };

        "br-cm-slave" = {
          connection = {
            id = "br-cm-slave";
            type = "ethernet";
            interface-name = "enp7s0f1";
            autoconnect-priority = 100;
            master = "br-cm";
            slave-type = "bridge";
          };
        };
      };
    };
    firewall.enable = false;
  };

  time.timeZone = "Asia/Shanghai";

  users.users.kagura = {
    isNormalUser = true;
    linger = true;
    home = "/home/kagura";
    extraGroups = [
      "wheel"
      "kvm"
      "incus-admin"
      "docker"
      "libvirtd"
      "video"
      "render"
    ];
    shell = pkgs.zsh;
  };

  services = {
    # Only xrdp starts graphical sessions; the local X server stays disabled.
    xserver.desktopManager.xfce.enable = true;
    xrdp = {
      enable = true;
      defaultWindowManager = "${lib.getExe' pkgs.dbus "dbus-run-session"} -- ${lib.getExe' pkgs.xfce4-session "startxfce4"}";
    };

    btrfs.autoScrub = {
      enable = true;
      interval = "weekly";
      fileSystems = [ "/mnt/ssd128" ];
    };
  };

  nixpkgs.config.allowUnfree = true;

  services.xserver.enable = false;
  programs.zsh.enable = true;

  zramSwap.enable = false;

  # Keep the existing responsive governor so container/VM workloads can still
  # boost normally.  The machine's C3 and C6 states are present in intel_idle
  # but currently disabled, which prevents the Xeon from reaching low-power
  # idle states between requests.
  powerManagement.cpuFreqGovernor = "schedutil";

  systemd.services.enable-deep-cpu-idle = {
    description = "Enable supported deep CPU idle states";
    wantedBy = [ "multi-user.target" ];
    before = [ "multi-user.target" ];

    serviceConfig.Type = "oneshot";

    script = ''
      for state in /sys/devices/system/cpu/cpu*/cpuidle/state*; do
        [ -r "$state/name" ] || continue

        case "$( ${pkgs.coreutils}/bin/cat "$state/name" )" in
          C3|C6)
            echo 0 > "$state/disable"
            ;;
        esac
      done
    '';
  };

  system.stateVersion = "24.05";
}
