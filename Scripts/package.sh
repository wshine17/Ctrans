#!/bin/bash
# Local ad-hoc build for the current Mac. No network, account or signing key is required.
set -euo pipefail
cd "$(dirname "$0")/.."
./Scripts/swift-local.sh build -c release -j 6
bin="$(./Scripts/swift-local.sh build -c release --show-bin-path)/Ctrans"
mkdir -p dist .work
stage="$(mktemp -d "$PWD/.work/package.XXXXXX")"
app="$stage/Ctrans.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
install -m 755 "$bin" "$app/Contents/MacOS/Ctrans"
# Keep debug symbols and absolute build paths in the local build tree only.
codesign --remove-signature "$app/Contents/MacOS/Ctrans"
xcrun strip -S "$app/Contents/MacOS/Ctrans"
install -m 644 Packaging/Info.plist "$app/Contents/Info.plist"
install -m 644 Packaging/AppIcon.icns Packaging/OCR-Sample.png "$app/Contents/Resources/"
install -m 644 Docs/Ctrans-使用与验收指南.html "$app/Contents/Resources/Guide.html"
plutil -lint "$app/Contents/Info.plist"
codesign --force --sign - --timestamp=none --identifier app.ctrans.mac "$app"
codesign --verify --strict --verbose=2 "$app"
if [[ -e dist/Ctrans.app ]]; then
    if [[ "$(plutil -extract CFBundleIdentifier raw -o - dist/Ctrans.app/Contents/Info.plist)" != app.ctrans.mac ]]; then
        echo "dist/Ctrans.app belongs to another app. It has not been changed." >&2
        exit 2
    fi
    mv dist/Ctrans.app "$stage/previous.app"
fi
mv "$app" dist/Ctrans.app
echo "$PWD/dist/Ctrans.app"
