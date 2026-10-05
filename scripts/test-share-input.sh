#!/bin/sh
set -eu

ROOT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
EVIDENCE_DIR="$ROOT_DIR/.omo/evidence/ios-share-url-and-memo-fix"
mkdir -p "$EVIDENCE_DIR"
DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}
export DEVELOPER_DIR

SDK=$(xcrun --sdk iphonesimulator --show-sdk-path)
ARCH=$(uname -m)
if [ "$ARCH" = "arm64" ]; then
  TARGET=arm64-apple-ios15.1-simulator
else
  TARGET=x86_64-apple-ios15.1-simulator
fi

DEVICE_JSON=$(xcrun simctl list devices available -j)
DEVICE_UDID=$(printf '%s' "$DEVICE_JSON" | ruby -rjson -e '
  devices = JSON.parse(STDIN.read)["devices"]
  all = devices.values.flatten
  booted = all.find { |d| d["state"] == "Booted" && d["name"].include?("iPhone") }
  device = booted || all.find { |d| d["name"].include?("iPhone") }
  abort "no available iPhone simulator" unless device
  puts device["udid"]
')
DEVICE_STATE=$(xcrun simctl list devices | awk -v id="$DEVICE_UDID" '$0 ~ id { print $0 }')
case "$DEVICE_STATE" in
  *Booted*) ;;
  *) xcrun simctl boot "$DEVICE_UDID" 2>/dev/null || true; xcrun simctl bootstatus "$DEVICE_UDID" -b ;;
esac

OUTPUT="$EVIDENCE_DIR/ShareInputRegression"
xcrun --sdk iphonesimulator swiftc -parse-as-library -target "$TARGET" -sdk "$SDK" \
  "$ROOT_DIR/native/ios/ShareExtension/ShareInputLoader.swift" \
  "$ROOT_DIR/native/ios/ShareExtension/ShareEditorDraft.swift" \
  "$ROOT_DIR/native/ios/ShareExtensionTests/ShareInputRegression.swift" \
  -o "$OUTPUT" 2>&1 | tee "$EVIDENCE_DIR/share-input-compile.log"
xcrun simctl spawn "$DEVICE_UDID" "$OUTPUT" 2>&1 | tee "$EVIDENCE_DIR/share-input-run.log"
printf 'simulator=%s\n' "$DEVICE_UDID" > "$EVIDENCE_DIR/share-input-status.txt"
