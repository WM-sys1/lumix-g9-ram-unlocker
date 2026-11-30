#!/bin/sh
set -eu

DIR="$(cd "$(dirname "$0")" && pwd)"
STUB="$DIR/../payload/g9_ram_exec_stub.bin"
PAYLOAD="$DIR/../payload/PAYLOAD.BIN"
SCRIPT="${1:-$DIR/../payload/SCRIPT.TXT.example}"
TOOL="$DIR/g9_ram_tool"

if [ ! -x "$TOOL" ]; then
    echo "Building g9_ram_tool..."
    make -C "$DIR"
fi

TMP_BODY="$(mktemp /tmp/g9_payload_body.XXXXXX)"
TMP_SCRIPT="$(mktemp /tmp/g9_ram_script.XXXXXX)"
trap 'rm -f "$TMP_BODY" "$TMP_SCRIPT"' EXIT

python3 - "$PAYLOAD" "$SCRIPT" "$TMP_BODY" "$TMP_SCRIPT" <<'PY'
import struct, sys
payload_raw = open(sys.argv[1], "rb").read()
assert len(payload_raw) > 16, "Invalid PAYLOAD.BIN"
open(sys.argv[3], "wb").write(payload_raw[16:])
script_bytes = open(sys.argv[2], "rb").read()
blob = struct.pack("<II", 0x52414D53, len(script_bytes)) + b"\x00" * 24 + script_bytes + b"\x00"
open(sys.argv[4], "wb").write(blob)
PY

echo "1/4 Loading 160-byte 1-shot Auto-Run stub to 0x06a70000..."
"$TOOL" loadbin 0x06a70000 "$STUB"

echo "2/4 Loading PAYLOAD.BIN body to 0x06a71000..."
"$TOOL" loadbin 0x06a71000 "$TMP_BODY"

echo "3/4 Loading script ($SCRIPT) to 0x06a7ffe0..."
"$TOOL" loadbin 0x06a7ffe0 "$TMP_SCRIPT"

echo "4/4 Triggering atomic 1-shot Auto-Run on AVIO_FB_PUBLISH (0x06418bb0)..."
CUR=$("$TOOL" read32 0x06418bb0 | awk '{print $3}')
case "$CUR" in
    0x0004b570|0xb646f257)
        "$TOOL" write32 0x06418bb0 "$CUR" 0xb226f257
        ;;
    *)
        echo "ERROR: Unexpected word at 0x06418bb0: $CUR (expected 0x0004b570 or 0xb646f257)" >&2
        exit 1
        ;;
esac

echo ""
echo "Auto-Activated! Unplug USB and press WB in Live View to open the G9 Magic Menu."
echo "Inspect status: $TOOL read32 0x06a70f00 0x06a70f04 0x06a70f08 0x06140000"
