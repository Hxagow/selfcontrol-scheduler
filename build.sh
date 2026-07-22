#!/bin/zsh
set -euo pipefail

ROOT="${0:A:h}"
OUTPUT_APP="$ROOT/dist/SelfControl Scheduler.app"
BUILD_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/selfcontrol-scheduler.XXXXXX")"
APP="$BUILD_ROOT/SelfControl Scheduler.app"
CONTENTS="$APP/Contents"
trap 'rm -rf "$BUILD_ROOT"' EXIT

mkdir -p "$CONTENTS/MacOS" "$CONTENTS/Resources"

SDK="$(xcrun --sdk macosx --show-sdk-path)"
ARCH="$(uname -m)"

swiftc \
  -parse-as-library \
  -O \
  -target "$ARCH-apple-macos13.0" \
  -sdk "$SDK" \
  "$ROOT/Sources/SelfControlScheduler.swift" \
  -framework AppKit \
  -framework Combine \
  -framework ServiceManagement \
  -framework SwiftUI \
  -o "$CONTENTS/MacOS/SelfControlScheduler"

cp "$ROOT/Resources/Info.plist" "$CONTENTS/Info.plist"
cp "$ROOT/Resources/social-media.selfcontrol" "$CONTENTS/Resources/social-media.selfcontrol"

xcrun actool \
  --compile "$CONTENTS/Resources" \
  --platform macosx \
  --minimum-deployment-target 13.0 \
  --app-icon AppIcon \
  --output-partial-info-plist "$BUILD_ROOT/asset-info.plist" \
  "$ROOT/Resources/Assets.xcassets"

xattr -cr "$APP"
xattr -d com.apple.FinderInfo "$APP" 2>/dev/null || true
xattr -d 'com.apple.fileprovider.fpfs#P' "$APP" 2>/dev/null || true
codesign --force --sign - --options runtime --timestamp=none "$APP"

plutil -lint "$CONTENTS/Info.plist"
plutil -lint "$CONTENTS/Resources/social-media.selfcontrol"
codesign --verify --deep --strict "$APP"

rm -rf "$OUTPUT_APP"
mkdir -p "$ROOT/dist"
ditto --norsrc "$APP" "$OUTPUT_APP"

echo "$OUTPUT_APP"
