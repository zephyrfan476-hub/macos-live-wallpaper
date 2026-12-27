#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_DIR="${INSTALL_DIR:-$HOME/Applications/LiveWallpaper.app}"
MACOS_DIR="$APP_DIR/Contents/MacOS"
BIN_PATH="$MACOS_DIR/LiveWallpaper"

mkdir -p "$MACOS_DIR"
cp "$SCRIPT_DIR/Info.plist" "$APP_DIR/Contents/Info.plist"

swiftc -Osize -whole-module-optimization -swift-version 5 \
  -framework AppKit \
  -framework AVFoundation \
  -framework CoreGraphics \
  -framework CoreMedia \
  -framework CoreVideo \
  -framework ImageIO \
  -framework UniformTypeIdentifiers \
  "$SCRIPT_DIR/Sources/WebPConverter.swift" \
  "$SCRIPT_DIR/Sources/PreviewWindow.swift" \
  "$SCRIPT_DIR/Sources/main.swift" \
  -o "$BIN_PATH"

strip -x "$BIN_PATH"
codesign --force --deep --sign - "$APP_DIR"
echo "Built and signed: $APP_DIR ($(du -sh "$APP_DIR" | cut -f1))"
