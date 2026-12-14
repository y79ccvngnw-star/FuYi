#!/bin/bash
set -eu
cd "$(dirname "$0")"
app="${1:-.}/浮译.app"
mkdir -p "$app/Contents/"{Resources,MacOS}
cp Info.plist "$app/Contents/"
if [[ -n "${BUNDLE_ID:-}" ]]; then
    plutil -replace CFBundleIdentifier -string "$BUNDLE_ID" "$app/Contents/Info.plist"
fi
cp Languages.json FuYi.icns "$app/Contents/Resources/"
swiftc -swift-version 5 -target arm64-apple-macos26.0 -module-cache-path "${CACHE:-$PWD/.cache}" -parse-as-library *.swift -o "$app/Contents/MacOS/FuYi"
codesign --force --sign "${SIGN_IDENTITY:--}" "$app"
codesign --verify --strict "$app"
