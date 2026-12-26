# Fingerprint authentication (`kagura-notebook`)

`kagura-notebook` (`HUAWEI NBLL-WXX9`) uses a Goodix GF511 (`27c6:5110`)
Match-on-Host fingerprint sensor integrated into the power button. Because
upstream `libfprint` and nixpkgs TOD drivers do not yet support `27c6:5110`,
support is provided by a host-local `libfprint` override paired with one-time
TLS PSK/firmware provisioning.

## Hardware details

| Property | Value |
| --- | --- |
| Host | `kagura-notebook` (`HUAWEI NBLL-WXX9`, AMD xHCI) |
| USB device | Goodix GF511 (`27c6:5110`, Full Speed, CDC-ACM data interface `1`, bulk `0x01` OUT / `0x81` IN) |
| Sensor type | Match-on-Host (`80 x 88` image, `7040` bytes), TLS 1.2 PSK-DHE transport |
| Target firmware | `GF_ST411SEC_APP_12117` (`102268` bytes, IAP `MILAN_ST411SEC_IAP_12101`) |

## NixOS architecture

```mermaid
flowchart LR
    pam["PAM surfaces: kde-fingerprint, swaylock, sudo, polkit-1"] --> fprintd["fprintd (overridden)"]
    fprintd --> libfprint["libfprint-goodixtls511 (buxel/libfprint + 4 local patches)"]
    libfprint -->|USB bulk + TLS 1.2 PSK-DHE| sensor["Goodix GF511 (27c6:5110)"]
```

- **Driver override**: [fingerprint.nix](../../hosts/kagura-notebook/host-specific/fingerprint.nix)
  builds `libfprint-goodixtls511` from `buxel/libfprint` (`goodixtls` driver
  enabled with `gnutls`) plus four audited local patches in
  [fingerprint-patches/](../../hosts/kagura-notebook/host-specific/fingerprint-patches/)
  carrying fixes from `buxel/libfprint` PRs #1, #3 (including the follow-up fix
  from `iHat3Microsoft/libfprint`), and #5:
  - Complete cancelled operations and TLS failures cleanly so `fprintd` never
    wedges waiting for a response.
  - Forward cancelled `TLS_SUCCESSFULLY_ESTABLISHED` completions instead of
    swallowing cancellations.
  - Stop the USB bulk read-loop resubmit spin on repeated USB errors or device
    removal (`LIBUSB_ERROR_NO_DEVICE`).
  - Send a best-effort `0xd4` wake before `enable_chip` for Huawei power-button
    units after power-up, deep suspend, or failed TLS.
- **udev rules**: Installs `libfprint-goodixtls511`'s udev rules and adds
  `ID_MM_DEVICE_IGNORE="1"` for `27c6:5110` so ModemManager does not probe the
  CDC-ACM interfaces.
- **PAM opt-in (`services.fprintd.enablePam = false`)**: Rather than enabling
  `pam_fprintd` globally, fingerprint authentication is enabled per surface:

| PAM surface | Fingerprint auth | Notes |
| --- | --- | --- |
| Plasma 6 lockscreen (`kde-fingerprint`) | Enabled | Enabled automatically by the Plasma 6 NixOS module when `services.fprintd.enable = true`. |
| Niri `swaylock` | Enabled | Password-first (`pam_unix` ordered before `pam_fprintd`): type password + Enter to unlock immediately, or press Enter on an empty prompt to trigger fingerprint verification. |
| `sudo` | Enabled | `security.pam.services.sudo.fprintAuth = true`. |
| `polkit-1` | Enabled | `security.pam.services.polkit-1.fprintAuth = true`. |
| SDDM / `login` | Password-only | Kept password-only so SDDM does not block on fingerprint and KWallet / GNOME Keyring auto-unlock cleanly on login. |

### Configuration locations

- [Host fingerprint module](../../hosts/kagura-notebook/host-specific/fingerprint.nix)
- [Local `libfprint` patches](../../hosts/kagura-notebook/host-specific/fingerprint-patches/)
- [Probe and provisioning script](../../scripts/provision-goodix-5110.sh)

## Why one-time provisioning is required

Goodix GF511 sensors ship with a factory/Windows-provisioned pre-shared key
(PSK) stored in flash. `libfprint`'s `goodixtls` driver expects a known
all-zero PSK (`00...00`) to complete the TLS 1.2 PSK-DHE handshake. Without
one-time provisioning via `goodix-fp-dump`, `fprintd` cannot establish TLS and
enrollment fails.

> [!WARNING]
> Provisioning overwrites the sensor's TLS PSK and flashes
> `GF_ST411SEC_APP_12117.bin` using an unofficial community tool. In dual-boot
> setups, Windows Hello will stop working until the sensor is re-provisioned in
> Windows. Keep AC power connected and do not interrupt flashing.

### Huawei `NBLL-WXX9` hardware quirks

1. **EC standby rail and `0xd4` wake**: On Huawei power-button GF511 units
   (`NBLL-WXX9`, `NBLK-WAX9X`), the sensor remains powered from the Embedded
   Controller's standby rail for Power-On-Verification. After cold boot, deep
   suspend, or a failed TLS handshake, the MCU ignores bulk commands such as
   `enable_chip` (`0x96`), timing out with `USBTimeoutError: [Errno 110]`.
   Even a full `poweroff` may not clear wedged TLS state on the standby rail.
   Sending a best-effort `0xd4` (`COMMAND_TLS_SUCCESSFULLY_ESTABLISHED`,
   payload `00 00`), draining responses, and sending `NOP` wakes the MCU and
   tears down stale TLS state before `enable_chip(True)`. Unpatched
   `goodix-fp-dump` omits this wake and times out on `enable_chip(True)`.
2. **AMD xHCI `set_configuration()` reset**: Upstream
   `goodix-fp-dump/protocol.py` calls `set_configuration()` unconditionally on
   an already-configured device (`bConfigurationValue == 1`), issuing
   `USBDEVFS_SETCONFIGURATION(1)` and risking endpoint toggle desynchronization
   on the AMD xHCI controller (`libfprint` only opens the device and claims
   interface `1`). The repository provisioning script patches `protocol.py` to
   guard `set_configuration()`, claim interface `1` explicitly, and dispose USB
   resources cleanly on disconnect between IAP and APP reconnects.

## Provisioning workflow

1. **Run the read-only probe first** (default mode, does not erase or flash):

   ```sh
   ./scripts/provision-goodix-5110.sh --probe
   ```

   A healthy sensor wakes and prints `enable_chip ACK`, `fw ACK`, and
   `Firmware: GF_ST411SEC_APP_12117` (or the factory Huawei firmware version).

2. **Run one-time provisioning** (interactive, requires AC power):

   ```sh
   ./scripts/provision-goodix-5110.sh --apply
   ```

   The script clones `goodix-fp-linux-dev/goodix-fp-dump` at the tested commit
   (`cc43bb3b3154a0bccc0412ae024013c7e1923139`) into a temporary directory,
   verifies `firmware/51x0/GF_ST411SEC_APP_12117.bin` (`102268` bytes and
   expected SHA-256), applies the `0xd4` wake and guarded `set_configuration()`
   patch, stops `fprintd`, and runs `run_5110.py` inside `nix-shell`. Touch the
   sensor when prompted at the end; a successful run captures an encrypted
   image (`image: 80 x 88, length: 7040`).

## Enrollment and verification

After provisioning completes (and the updated NixOS configuration is active):

```sh
sudo systemctl start fprintd
fprintd-enroll
fprintd-verify
```

You can also manage enrolled fingers in Plasma under **System Settings -> Users**,
or list them with `fprintd-list "$USER"`.

## Troubleshooting

- **Inspect `fprintd` logs**:

  ```sh
  systemctl status fprintd
  journalctl -u fprintd -b --no-pager
  ```

- **Check USB presence**:

  ```sh
  lsusb -d 27c6:5110
  ```

- **Verify MCU responsiveness without flashing**:

  ```sh
  sudo systemctl stop fprintd
  ./scripts/provision-goodix-5110.sh --probe
  sudo systemctl start fprintd
  ```

- **Sensor unresponsive after deep suspend**: Confirm the active system
  generation includes `0004-goodix511-send-0xd4-wake-before-enable-chip.patch`
  in `libfprint-goodixtls511` (`journalctl -u fprintd -b` should no longer show
  `Command timed out: 0x96`).
