#!/bin/sh
set -eu

cd "$(dirname "$0")"
if [ -d /Applications/Xcode.app/Contents/Developer ]; then
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi

APP="Lumix G9 RAM Unlocker.app"
RESOURCE_DIR="$APP/Contents/Resources"
BIN_DIR="$APP/Contents/MacOS"
STUB="../payload/g9_loader_stub.bin"
RAM_STUB="../payload/g9_ram_exec_stub.bin"
PAYLOAD="../payload/PAYLOAD.BIN"
TOOL="../cli/g9_ram_tool"

echo "Building g9_ram_tool via cli/Makefile..."
make -C ../cli

for file in "$TOOL" "$STUB" "$RAM_STUB" "$PAYLOAD"; do
    if [ ! -f "$file" ]; then
        echo "Missing $file." >&2
        exit 1
    fi
done

STUB_SIZE="$(wc -c < "$STUB" | tr -d ' ')"
PAYLOAD_SIZE="$(wc -c < "$PAYLOAD" | tr -d ' ')"
if [ "$STUB_SIZE" != 592 ] || [ "$PAYLOAD_SIZE" -lt 16 ] || [ "$PAYLOAD_SIZE" -gt 262144 ]; then
    echo "Invalid binary sizes: stub=${STUB_SIZE}B (expected 592), PAYLOAD.BIN=${PAYLOAD_SIZE}B (expected 16..262144)." >&2
    exit 1
fi

HOST_ARCH="$(uname -m)"
mkdir -p "$RESOURCE_DIR" "$BIN_DIR"
xcrun swiftc -disable-sandbox -swift-version 5 -O -target "${HOST_ARCH}-apple-macos13.0" \
    G9UnlockerApp.swift ContentView.swift G9Service.swift FocusStackMerger.swift CubeToVLTConverter.swift \
    -o "$BIN_DIR/LumixG9RAMUnlocker"
cp "$TOOL" "$STUB" "$RAM_STUB" "$PAYLOAD" "$RESOURCE_DIR/"
chmod 755 "$RESOURCE_DIR/g9_ram_tool" "$BIN_DIR/LumixG9RAMUnlocker"

# Bundle libusb inside the app so it runs standalone without Homebrew installed
LIBUSB="$(otool -L "$RESOURCE_DIR/g9_ram_tool" | awk '/libusb/{print $1}')"
if [ -n "$LIBUSB" ] && [ -f "$LIBUSB" ]; then
    cp -L "$LIBUSB" "$RESOURCE_DIR/libusb-1.0.0.dylib"
    chmod 755 "$RESOURCE_DIR/libusb-1.0.0.dylib"
    install_name_tool -id "@loader_path/libusb-1.0.0.dylib" "$RESOURCE_DIR/libusb-1.0.0.dylib"
    install_name_tool -change "$LIBUSB" "@executable_path/libusb-1.0.0.dylib" "$RESOURCE_DIR/g9_ram_tool"
    codesign --force --sign - "$RESOURCE_DIR/libusb-1.0.0.dylib"
fi

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
    <key>CFBundleName</key><string>Lumix G9 RAM Unlocker</string>
    <key>CFBundleDisplayName</key><string>Lumix G9 RAM Unlocker</string>
    <key>CFBundleIdentifier</key><string>local.lumix.g9ramunlocker</string>
    <key>CFBundleExecutable</key><string>LumixG9RAMUnlocker</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>2.0</string>
    <key>CFBundleVersion</key><string>2</string>
    <key>LSMinimumSystemVersion</key><string>13.0</string>
    <key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST

codesign --force --sign - "$RESOURCE_DIR/g9_ram_tool"
codesign --force --sign - "$APP"
echo "Built $APP"
