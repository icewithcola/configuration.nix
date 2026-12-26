{
  config,
  pkgs,
  ...
}:
let
  # Out-of-tree libfprint fork adding Goodix GF511 (27c6:5110) TLS 1.2 PSK-DHE support.
  # Upstream libfprint and nixpkgs TOD drivers do not yet support 27c6:5110.
  libfprint-goodixtls511 = pkgs.libfprint.overrideAttrs (old: {
    pname = "libfprint-goodixtls511";
    version = "1.94.9-unstable-2026-03-03";

    src = pkgs.fetchFromGitHub {
      owner = "buxel";
      repo = "libfprint";
      rev = "8c3674092ed29bfc6bf0fcf73b24fd821393508c";
      hash = "sha256-Rygz4tjdQnd0qhxm0NTiHip7gp5qPhFEPXN93oJY7kU=";
    };

    patches = (old.patches or [ ]) ++ [
      # buxel/libfprint#3 + review follow-up (iHat3Microsoft/libfprint@ecec43c9):
      # complete cancelled operations and TLS failures so fprintd never wedges.
      ./fingerprint-patches/0001-goodixtls-complete-cancelled-operations-and-tls-failures.patch
      ./fingerprint-patches/0002-goodixtls-forward-cancelled-tls-established.patch
      # buxel/libfprint#1: stop read-loop resubmit spin on USB errors.
      ./fingerprint-patches/0003-goodixtls-stop-read-loop-spin-on-usb-errors.patch
      # buxel/libfprint#5 (hardened for cancel/NO_DEVICE): send best-effort 0xd4
      # wake before enable_chip, required on Huawei NBLL-WXX9 after power-up /
      # deep suspend / failed TLS.
      ./fingerprint-patches/0004-goodix511-send-0xd4-wake-before-enable-chip.patch
    ];

    buildInputs = (old.buildInputs or [ ]) ++ [ pkgs.gnutls ];
    mesonFlags = (old.mesonFlags or [ ]) ++ [ "-Dgoodixtls=enabled" ];
  });

  fprintd-goodixtls511 = pkgs.fprintd.override {
    libfprint = libfprint-goodixtls511;
  };
in
{
  services.fprintd = {
    enable = true;
    package = fprintd-goodixtls511;
    # Opt in per PAM service below rather than enabling pam_fprintd globally:
    # - Keeps SDDM / login password-only so SDDM does not block on fingerprint
    #   and KWallet + GNOME Keyring auto-unlock cleanly on login.
    # - Avoids exposing pam_fprintd on non-interactive/background PAM services.
    # - Plasma 6's `kde-fingerprint` service is still enabled automatically by
    #   the plasma6 NixOS module whenever `services.fprintd.enable = true`.
    enablePam = false;
  };

  services.udev = {
    packages = [ libfprint-goodixtls511 ];
    extraRules = ''
      # Prevent ModemManager from probing the Goodix 27c6:5110 CDC-ACM fingerprint sensor.
      ACTION=="add|change|move|bind", SUBSYSTEMS=="usb", ATTRS{idVendor}=="27c6", ATTRS{idProduct}=="5110", ENV{ID_MM_DEVICE_IGNORE}="1"
    '';
  };

  security.pam.services = {
    sudo.fprintAuth = true;
    polkit-1.fprintAuth = true;

    swaylock = {
      fprintAuth = true;
      # Run pam_unix before pam_fprintd so typing a password + Enter unlocks
      # immediately, while pressing Enter with an empty password falls through
      # to fingerprint verification.
      rules.auth.fprintd.order = config.security.pam.services.swaylock.rules.auth.unix.order + 10;
    };
  };
}
