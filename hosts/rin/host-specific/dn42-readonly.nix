{
  config,
  lib,
  pkgs,
  ...
}:
let
  wg = lib.getExe' pkgs.wireguard-tools "wg";
  birdc = lib.getExe' config.services.bird.package "birdc";
  socketDir = "/run/dn42-monitor";
  socket = "${socketDir}/bird.ctl";

  # Only this store path runs as root. Never forward a wg subcommand or
  # caller-controlled environment to the privileged process.
  showWireguard = pkgs.writeShellScript "dn42-wg-show" ''
    set -eu
    if (( $# > 2 )); then exit 2; fi
    if (( $# >= 1 )) && [[ ! $1 =~ ^[a-zA-Z0-9_][a-zA-Z0-9_.-]{0,14}$ ]]; then
      echo "Expected a WireGuard interface or all" >&2
      exit 2
    fi
    if (( $# == 2 )); then
      case "$2" in
        public-key|listen-port|fwmark|peers|endpoints|allowed-ips|latest-handshakes|transfer|persistent-keepalive) ;;
        *) echo "Field unavailable in read-only mode" >&2; exit 2 ;;
      esac
    fi
    exec ${lib.getExe' pkgs.coreutils "env"} -i WG_HIDE_KEYS=always ${wg} show "$@"
  '';
in
{
  config = lib.mkIf config.kagura.dn42.enable {
    security.sudo.extraRules = [
      {
        users = [ "kagura" ];
        runAs = "root";
        commands = [
          {
            command = toString showWireguard;
            options = [
              "NOPASSWD"
              "NOSETENV"
            ];
          }
        ];
      }
    ];

    # The setgid directory makes new sockets inherit the monitor group.
    # Leave the default administrative socket exclusively with bird.
    users.groups.dn42-monitor.members = [ "kagura" ];
    systemd.tmpfiles.rules = [ "d ${socketDir} 2750 bird dn42-monitor -" ];
    services.bird.config = lib.mkAfter ''
      cli "${socket}" { restrict; };
    '';

    home-manager.users.kagura.home.packages = [
      (pkgs.writeShellScriptBin "wg" ''
        if (( EUID == 0 )) || [[ ''${1:-show} != show || ''${2:-} == interfaces ]]; then
          exec ${wg} "$@"
        fi
        if (( $# )); then shift; fi
        exec /run/wrappers/bin/sudo -n -- ${showWireguard} "$@"
      '')
      (pkgs.writeShellScriptBin "birdc" ''
        if (( EUID == 0 )); then
          exec ${birdc} "$@"
        fi
        exec ${birdc} -s ${socket} "$@"
      '')
    ];
  };
}
