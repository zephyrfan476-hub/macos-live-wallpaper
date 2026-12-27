#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_DIR="${INSTALL_DIR:-$HOME/Applications/LiveWallpaper.app}"
MACOS_DIR="$APP_DIR/Contents/MacOS"
BIN_PATH="$MACOS_DIR/LiveWallpaper"

mkdir -p "$MACOS_DIR"
cp "$SCRIPT_DIR/Info.plist" "$APP_DIR/Contents/Info.plist"

swiftc -Osize -whole-module-optimization -gnone -parse-as-library -swift-version 5 \
  -Xfrontend -disable-reflection-names \
  -Xlinker -dead_strip \
  -Xlinker -dead_strip_dylibs \
  -framework AppKit \
  -framework AVFoundation \
  -framework CoreGraphics \
  -framework CoreMedia \
  -framework CoreVideo \
  -framework ImageIO \
  -framework UniformTypeIdentifiers \
  "$SCRIPT_DIR/Sources/MediaSupport.swift" \
  "$SCRIPT_DIR/Sources/PreviewWindow.swift" \
  "$SCRIPT_DIR/Sources/App.swift" \
  -o "$BIN_PATH"

strip "$BIN_PATH"
codesign --force --deep --sign - "$APP_DIR"
echo "Built and signed: $APP_DIR ($(du -sh "$APP_DIR" | cut -f1))"
