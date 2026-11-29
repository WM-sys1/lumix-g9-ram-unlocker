#!/bin/sh
set -eu

DIR="$(cd "$(dirname "$0")" && pwd)"
STUB="$DIR/../payload/g9_loader_stub.bin"
TOOL="$DIR/g9_ram_tool"

if [ ! -x "$TOOL" ]; then
    echo "Building g9_ram_tool..."
    make -C "$DIR"
fi

echo "1/2 Loading 592-byte volatile SD loader stub to 0x06a70000..."
"$TOOL" loadbin 0x06a70000 "$STUB"

echo "2/2 Installing B.W 0x06a70000 hook at 0x0656bc12..."
CUR=$("$TOOL" read16 0x0656bc12 | awk '{print $3}')
if [ "$CUR" = "0xf104" ]; then
    echo "Hook already installed at 0x0656bc12."
else
    "$TOOL" write16 0x0656bc12 0xb5f0 0xf104 0x0656bc14 0xf5ad 0xb1f5
fi

echo ""
echo "Ready! On the G9, open: Menu -> Setup -> Activate -> Import Activation Code -> Yes"
echo "Inspect status: $TOOL read32 0x06a70f00 0x06a70f04 0x06a70f08 0x06140000"
