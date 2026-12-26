#!/usr/bin/env bash
# Probe (default / --probe) or provision (--apply) the Goodix GF511 (27c6:5110)
# fingerprint sensor on kagura-notebook (HUAWEI NBLL-WXX9).
#
# --probe is read-only and does not erase or flash firmware/PSK.
# --apply performs one-time TLS PSK and firmware provisioning via goodix-fp-dump
# patched for the Huawei NBLL-WXX9 0xd4 wake and AMD xHCI set_configuration quirks.
set -euo pipefail

GOODIX_FP_DUMP_REPO="${GOODIX_FP_DUMP_REPO:-https://github.com/goodix-fp-linux-dev/goodix-fp-dump.git}"
GOODIX_FP_DUMP_COMMIT="${GOODIX_FP_DUMP_COMMIT:-cc43bb3b3154a0bccc0412ae024013c7e1923139}"
EXPECTED_FW_RELPATH="firmware/51x0/GF_ST411SEC_APP_12117.bin"
EXPECTED_FW_SIZE=102268
EXPECTED_FW_SHA256="95863580705c6c8f3c05cf60a23098c3c80cceba29b771b40dd4d205140fed73"

usage() {
  cat <<EOF
Usage: $0 [--probe|--apply|--help]

Modes:
  --probe   (default) Read-only USB probe for Goodix GF511 (27c6:5110).
            Sends the best-effort 0xd4 wake + enable_chip and queries firmware
            version without erasing or flashing anything.
  --apply   Interactive one-time PSK/firmware provisioning using a clean
            checkout of goodix-fp-dump patched for Huawei NBLL-WXX9.
  --help    Show this help message and exit.

Environment overrides (for --apply):
  GOODIX_FP_DUMP_REPO    Git URL for goodix-fp-dump
                         (default: $GOODIX_FP_DUMP_REPO)
  GOODIX_FP_DUMP_COMMIT  Git commit to check out
                         (default: $GOODIX_FP_DUMP_COMMIT)

Warnings (for --apply):
  - Overwrites the sensor's TLS pre-shared key (PSK) with the all-zero key
    expected by libfprint goodixtls, which breaks Windows Hello in dual-boot
    setups until re-provisioned in Windows.
  - Erases and flashes firmware ($EXPECTED_FW_RELPATH) using the unofficial
    community tool goodix-fp-dump. Keep AC power connected and do not interrupt.
EOF
}

action="--probe"
if [[ $# -gt 1 ]]; then
  usage >&2
  exit 2
elif [[ $# -eq 1 ]]; then
  case "$1" in
    --probe|--apply) action="$1" ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      usage >&2
      exit 2
      ;;
  esac
fi

require_cmd() {
  local cmd
  for cmd in "$@"; do
    if ! command -v "$cmd" >/dev/null 2>&1; then
      echo "ERROR: Required command not found in PATH: $cmd" >&2
      exit 1
    fi
  done
}

workdir=""
cleanup() {
  if [[ -n "$workdir" && -d "$workdir" ]]; then
    rm -rf -- "$workdir"
  fi
}
trap cleanup EXIT

run_probe() {
  require_cmd nix-shell sudo mktemp

  workdir=$(mktemp -d "${TMPDIR:-/tmp}/goodix-5110-probe.XXXXXXXX")
  cat >"$workdir/probe_5110.py" <<'PY'
import struct
import usb.core
import usb.legacy
import usb.util

VENDOR_ID = 0x27C6
PRODUCT_ID = 0x5110
FLAGS_MESSAGE_PROTOCOL = 0xA0


def encode_message_pack(payload: bytes, flags: int = FLAGS_MESSAGE_PROTOCOL) -> bytes:
    header = struct.pack("<BH", flags, len(payload))
    return header + struct.pack("<B", sum(header) & 0xFF) + payload


def check_message_pack(data: bytes, flags: int = FLAGS_MESSAGE_PROTOCOL) -> bytes:
    length = struct.unpack("<H", data[1:3])[0]
    if (sum(data[0:3]) & 0xFF) != data[3]:
        raise ValueError("Invalid message pack checksum")
    payload = data[4 : 4 + length]
    if data[0] != flags or len(payload) < length:
        raise ValueError("Invalid message pack")
    return payload


def encode_message_protocol(
    payload: bytes, command: int, checksum: bool = True
) -> bytes:
    data = struct.pack("<BH", command, len(payload) + 1) + payload
    trailer = (0xAA - sum(data)) & 0xFF if checksum else 0x88
    return data + struct.pack("<B", trailer)


def check_message_protocol(
    data: bytes, command: int, checksum: bool = True
) -> bytes:
    length = struct.unpack("<H", data[1:3])[0]
    expected = (0xAA - sum(data[0 : 2 + length])) & 0xFF if checksum else 0x88
    if data[2 + length] != expected:
        raise ValueError("Invalid message protocol checksum")
    payload = data[3 : 2 + length]
    if data[0] != command or len(payload) < length - 1:
        raise ValueError("Invalid message protocol")
    return payload


dev = usb.core.find(idVendor=VENDOR_ID, idProduct=PRODUCT_ID)
if dev is None:
    raise SystemExit("ERROR: Goodix GF511 (27c6:5110) USB device not found.")

try:
    try:
        cfg = dev.get_active_configuration()
    except usb.core.USBError:
        cfg = None

    if cfg is None or cfg.bConfigurationValue != 1:
        dev.set_configuration()
        cfg = dev.get_active_configuration()

    interface_data = usb.util.find_descriptor(
        cfg,
        custom_match=lambda iface: iface.bInterfaceClass
        in (usb.legacy.CLASS_DATA, usb.legacy.CLASS_VENDOR_SPEC),
    )
    if interface_data is None:
        raise SystemExit("ERROR: Could not locate Goodix USB data interface.")

    ep_in = usb.util.find_descriptor(
        interface_data,
        custom_match=lambda ep: usb.util.endpoint_direction(ep.bEndpointAddress)
        == usb.legacy.ENDPOINT_IN
        and usb.util.endpoint_type(ep.bmAttributes) == usb.legacy.ENDPOINT_TYPE_BULK,
    )
    ep_out = usb.util.find_descriptor(
        interface_data,
        custom_match=lambda ep: usb.util.endpoint_direction(ep.bEndpointAddress)
        == usb.legacy.ENDPOINT_OUT
        and usb.util.endpoint_type(ep.bmAttributes) == usb.legacy.ENDPOINT_TYPE_BULK,
    )
    if ep_in is None or ep_out is None:
        raise SystemExit("ERROR: Could not locate Goodix bulk IN/OUT endpoints.")

    iface_num = interface_data.bInterfaceNumber
    if dev.is_kernel_driver_active(iface_num):
        dev.detach_kernel_driver(iface_num)
    usb.util.claim_interface(dev, iface_num)

    def send(pkt: bytes) -> None:
        pkt += b"\x00" * ((64 - len(pkt) % 64) % 64)
        for i in range(0, len(pkt), 64):
            dev.write(ep_out.bEndpointAddress, pkt[i : i + 64], 2000)

    def drain(ms: int = 150) -> None:
        while True:
            try:
                r = dev.read(ep_in.bEndpointAddress, 0x10000, ms).tobytes()
                print("drained:", r[:32].hex())
            except usb.core.USBTimeoutError:
                break

    drain()
    # 1) NOP
    send(
        encode_message_pack(
            encode_message_protocol(b"\x00\x00\x00\x00", 0x00, checksum=False)
        )
    )
    drain()
    # 2) Best-effort 0xd4 wake (COMMAND_TLS_SUCCESSFULLY_ESTABLISHED)
    send(encode_message_pack(encode_message_protocol(b"\x00\x00", 0xD4)))
    drain(1000)
    # 3) NOP
    send(
        encode_message_pack(
            encode_message_protocol(b"\x00\x00\x00\x00", 0x00, checksum=False)
        )
    )
    drain()
    # 4) ENABLE_CHIP(True)
    send(encode_message_pack(encode_message_protocol(b"\x01\x00", 0x96)))
    print(
        "enable_chip ACK:",
        dev.read(ep_in.bEndpointAddress, 0x10000, 2000).tobytes()[:32].hex(),
    )
    # 5) FIRMWARE_VERSION (read-only)
    send(encode_message_pack(encode_message_protocol(b"\x00\x00", 0xA8)))
    print(
        "fw ACK:",
        dev.read(ep_in.bEndpointAddress, 0x10000, 2000).tobytes()[:32].hex(),
    )
    fw = check_message_protocol(
        check_message_pack(
            dev.read(ep_in.bEndpointAddress, 0x10000, 2000).tobytes()
        ),
        0xA8,
    )
    print("Firmware:", fw.split(b"\x00")[0].decode("ascii", errors="replace"))
finally:
    try:
        usb.util.dispose_resources(dev)
    except usb.core.USBError:
        pass
PY

  echo "Running read-only Goodix GF511 (27c6:5110) USB probe..."
  echo "(If claiming the USB interface fails, run 'sudo systemctl stop fprintd' first.)"
  (
    cd "$workdir"
    # shellcheck disable=SC2016 # Expand $PATH inside nix-shell, not the outer shell.
    nix-shell \
      -p 'python3.withPackages (ps: with ps; [ pyusb ])' \
      libusb1 \
      --run 'sudo env "PATH=$PATH" PYTHONDONTWRITEBYTECODE=1 python3 probe_5110.py'
  )

  echo "Read-only probe succeeded. No firmware or PSK was modified; use --apply to provision."
}

run_apply() {
  require_cmd git nix-shell sudo stat sha256sum mktemp

  if [[ ! -t 0 ]]; then
    echo "ERROR: --apply requires an interactive terminal for confirmation." >&2
    exit 1
  fi

  cat <<EOF
WARNING: One-time Goodix GF511 (27c6:5110) PSK and firmware provisioning
------------------------------------------------------------------------
- This overwrites the sensor's TLS pre-shared key (PSK) with an all-zero key
  expected by libfprint goodixtls. Dual-boot Windows Hello will stop working
  until re-provisioned in Windows.
- This erases and flashes $EXPECTED_FW_RELPATH using the unofficial community
  tool goodix-fp-dump (commit $GOODIX_FP_DUMP_COMMIT).
- Keep AC power connected, do not suspend/close the lid, and do not interrupt
  flashing once started.
- After flashing, goodix-fp-dump will prompt you to touch the sensor to verify
  an encrypted image capture (expected: 80 x 88, length: 7040).
EOF

  local confirm
  read -r -p "Type 'PROVISION' to continue: " confirm
  if [[ "$confirm" != "PROVISION" ]]; then
    echo "Aborted. No changes were made."
    exit 1
  fi

  workdir=$(mktemp -d "${TMPDIR:-/tmp}/goodix-5110-provision.XXXXXXXX")
  local repo_dir="$workdir/goodix-fp-dump"

  echo "Cloning goodix-fp-dump into temporary workspace..."
  git clone --recurse-submodules "$GOODIX_FP_DUMP_REPO" "$repo_dir"
  git -C "$repo_dir" checkout --detach "$GOODIX_FP_DUMP_COMMIT"
  git -C "$repo_dir" submodule update --init --recursive

  local fw_path="$repo_dir/$EXPECTED_FW_RELPATH"
  if [[ ! -f "$fw_path" ]]; then
    echo "ERROR: Firmware file missing: $fw_path" >&2
    exit 1
  fi

  local actual_size
  actual_size=$(stat -c '%s' "$fw_path")
  if [[ "$actual_size" -ne "$EXPECTED_FW_SIZE" ]]; then
    echo "ERROR: Unexpected firmware size for $fw_path: got $actual_size bytes, expected $EXPECTED_FW_SIZE bytes" >&2
    exit 1
  fi

  local actual_sha256
  actual_sha256=$(sha256sum "$fw_path" | awk '{print $1}')
  if [[ "$actual_sha256" != "$EXPECTED_FW_SHA256" ]]; then
    echo "ERROR: Unexpected firmware SHA-256 for $fw_path: got $actual_sha256, expected $EXPECTED_FW_SHA256" >&2
    exit 1
  fi
  echo "Verified $EXPECTED_FW_RELPATH ($actual_size bytes, sha256 $actual_sha256)."

  echo "Applying Huawei NBLL-WXX9 0xd4 wake and guarded set_configuration patch..."
  git -C "$repo_dir" apply - <<'PATCH'
diff --git a/driver_51x0.py b/driver_51x0.py
index f263482..3707f4a 100644
--- a/driver_51x0.py
+++ b/driver_51x0.py
@@ -5,6 +5,7 @@ import struct
 import subprocess

 import crcmod
+import usb.core

 import goodix
 import protocol
@@ -42,6 +43,20 @@ SENSOR_HEIGHT = 88
 def init_device(product: int):
     device = goodix.Device(product, protocol.USBProtocol)

+    device.nop()
+
+    # Best-effort 0xd4 wake + drain for sensors that ignore enable_chip after
+    # cold boot / suspend / failed TLS (e.g. Huawei NBLL-WXX9); safe in IAP mode.
+    device.protocol.write(
+        goodix.encode_message_pack(
+            goodix.encode_message_protocol(
+                b"\x00\x00", goodix.COMMAND_TLS_SUCCESSFULLY_ESTABLISHED)))
+    try:
+        while True:
+            device.protocol.read(timeout=1.0)
+    except usb.core.USBTimeoutError:
+        pass
+
     device.nop()
     device.enable_chip(True)
     device.nop()
diff --git a/protocol.py b/protocol.py
index 3c4f07b..7c12176 100644
--- a/protocol.py
+++ b/protocol.py
@@ -62,8 +62,17 @@ class USBProtocol(Protocol):
               f"on bus {self.device.bus} "
               f"address {self.device.address}.")

+        try:
+            cfg = self.device.get_active_configuration()
+        except usb.core.USBError:
+            cfg = None
+
+        if cfg is None or cfg.bConfigurationValue != 1:
+            self.device.set_configuration()
+            cfg = self.device.get_active_configuration()
+
         interface_data = usb.util.find_descriptor(
-            self.device.get_active_configuration(),
+            cfg,
             custom_match=lambda interface: interface.bInterfaceClass == usb.
             legacy.CLASS_DATA or interface.bInterfaceClass == usb.legacy.
             CLASS_VENDOR_SPEC)
@@ -103,7 +112,7 @@ class USBProtocol(Protocol):
                 interface_data.bInterfaceNumber):
             self.device.detach_kernel_driver(interface_data.bInterfaceNumber)

-        self.device.set_configuration()
+        usb.util.claim_interface(self.device, interface_data.bInterfaceNumber)

     def write(self, data, timeout=5):
         timeout = 0 if timeout is None else round(timeout * 1000)
@@ -143,6 +152,14 @@ class USBProtocol(Protocol):

             time.sleep(0.01)

+        try:
+            usb.util.dispose_resources(self.device)
+        except usb.core.USBError:
+            try:
+                usb.util.dispose_resources(self.device)
+            except usb.core.USBError:
+                pass
+

 class SPIProtocol(Protocol):
     READ_SIZE = 256  # higher values could lock up the device until full power reset
PATCH

  echo "Stopping fprintd before opening the sensor directly..."
  sudo systemctl stop fprintd

  echo "Launching goodix-fp-dump (run_5110.py) inside nix-shell..."
  (
    cd "$repo_dir"
    # shellcheck disable=SC2016 # Expand $PATH inside nix-shell, not the outer shell.
    nix-shell \
      -p 'python3.withPackages (ps: with ps; [ pyusb crcmod python-periphery spidev pycryptodome crccheck ])' \
      openssl libusb1 \
      --run 'sudo systemctl stop fprintd && sudo env "PATH=$PATH" PYTHONDONTWRITEBYTECODE=1 python3 run_5110.py'
  )

  cat <<'EOF'

Provisioning finished. Next steps:
  1. Start fprintd:       sudo systemctl start fprintd
  2. Enroll a finger:     fprintd-enroll
  3. Verify enrollment:   fprintd-verify
EOF
}

if [[ "$action" == "--probe" ]]; then
  run_probe
else
  run_apply
fi
