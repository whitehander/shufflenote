#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
export NODE_ENV=production

BUNDLE_ID="com.whitehander.shufflenote"
WORKSPACE="ios/ShuffleNote.xcworkspace"
SCHEME="ShuffleNote"
BUILD_DIR="$ROOT/.expo/app-store-screenshot-build"
APP_PATH="$BUILD_DIR/Build/Products/Release-iphonesimulator/ShuffleNote.app"
SCREENSHOT_ROOT="$ROOT/docs/app-store/assets/screenshots"
XCRUN="/usr/bin/xcrun"
XCODE_ENV_LOCAL="$ROOT/ios/.xcode.env.local"
XCODE_ENV_BACKUP=""
XCODE_ENV_HAD_LOCAL=0

SHOTS=(
  "01-writing.png|writing"
  "02-shuffle.png|shuffle"
  "03-ranking.png|ranking"
  "04-settings.png|settings"
)

run() {
  DEVELOPER_DIR="$DEVELOPER_DIR" "$@"
}

prepare_node_env() {
  export NODE_BINARY="${NODE_BINARY:-$(command -v node)}"
  export PATH="$(dirname "$NODE_BINARY"):$PATH"

  if [[ -f "$XCODE_ENV_LOCAL" ]]; then
    XCODE_ENV_HAD_LOCAL=1
    XCODE_ENV_BACKUP="$(mktemp)"
    cp "$XCODE_ENV_LOCAL" "$XCODE_ENV_BACKUP"
  fi

  printf 'export NODE_BINARY=%q\n' "$NODE_BINARY" > "$XCODE_ENV_LOCAL"
}

restore_node_env() {
  if [[ "$XCODE_ENV_HAD_LOCAL" == "1" && -n "$XCODE_ENV_BACKUP" && -f "$XCODE_ENV_BACKUP" ]]; then
    cp "$XCODE_ENV_BACKUP" "$XCODE_ENV_LOCAL"
    rm -f "$XCODE_ENV_BACKUP"
  elif [[ "$XCODE_ENV_HAD_LOCAL" == "0" ]]; then
    rm -f "$XCODE_ENV_LOCAL"
  fi
}

runtime_id() {
  run "$XCRUN" simctl list runtimes -j | node -e '
const fs = require("node:fs");
const data = JSON.parse(fs.readFileSync(0, "utf8"));
const runtimes = data.runtimes
  .filter((runtime) => runtime.platform === "iOS" && runtime.isAvailable)
  .sort((left, right) => left.version.localeCompare(right.version, undefined, { numeric: true }));
if (!runtimes.length) process.exit(1);
process.stdout.write(runtimes.at(-1).identifier);
'
}

ensure_device() {
  local name="$1"
  local device_type="$2"
  local runtime="$3"
  local existing

  existing="$(run "$XCRUN" simctl list devices -j | node -e '
const fs = require("node:fs");
const data = JSON.parse(fs.readFileSync(0, "utf8"));
const name = process.argv[1];
for (const devices of Object.values(data.devices)) {
  const hit = devices.find((device) => device.name === name && device.isAvailable);
  if (hit) {
    process.stdout.write(hit.udid);
    process.exit(0);
  }
}
' "$name")"

  if [[ -n "$existing" ]]; then
    printf '%s' "$existing"
    return
  fi

  run "$XCRUN" simctl create "$name" "$device_type" "$runtime"
}

boot_device() {
  local udid="$1"
  local state

  state="$(run "$XCRUN" simctl list devices -j | node -e '
const fs = require("node:fs");
const data = JSON.parse(fs.readFileSync(0, "utf8"));
const udid = process.argv[1];
for (const devices of Object.values(data.devices)) {
  const hit = devices.find((device) => device.udid === udid);
  if (hit) {
    process.stdout.write(hit.state);
    process.exit(0);
  }
}
' "$udid")"

  if [[ "$state" != "Booted" ]]; then
    run "$XCRUN" simctl boot "$udid" >/dev/null || true
    sleep 8
  fi

  for _ in 1 2 3; do
    if run "$XCRUN" simctl status_bar "$udid" override \
      --time "9:41" \
      --dataNetwork wifi \
      --wifiBars 3 \
      --cellularBars 4 \
      --batteryState charged \
      --batteryLevel 100 >/dev/null 2>&1; then
      return
    fi
    sleep 3
  done

  run "$XCRUN" simctl status_bar "$udid" override \
    --time "9:41" \
    --dataNetwork wifi \
    --wifiBars 3 \
    --cellularBars 4 \
    --batteryState charged \
    --batteryLevel 100 >/dev/null
}

reset_device() {
  local udid="$1"

  run "$XCRUN" simctl shutdown "$udid" >/dev/null 2>&1 || true
  run "$XCRUN" simctl erase "$udid" >/dev/null
}

build_app() {
  local destination_udid="$1"

  rm -rf "$BUILD_DIR"

  run xcodebuild -quiet \
    -workspace "$WORKSPACE" \
    -scheme "$SCHEME" \
    -configuration Release \
    -sdk iphonesimulator \
    -destination "platform=iOS Simulator,id=$destination_udid" \
    -derivedDataPath "$BUILD_DIR" \
    build \
    ONLY_ACTIVE_ARCH=YES \
    ARCHS=arm64
}

install_and_seed() {
  local udid="$1"
  local screenshot_route="$2"

  run "$XCRUN" simctl uninstall "$udid" "$BUNDLE_ID" >/dev/null 2>&1 || true
  run "$XCRUN" simctl install "$udid" "$APP_PATH"
  run "$XCRUN" simctl privacy "$udid" grant location "$BUNDLE_ID" >/dev/null 2>&1 || true
  node "$ROOT/scripts/prepare-app-store-screenshot-state.js" "$udid"
  node "$ROOT/scripts/prepare-app-store-screenshot-state.js" "$udid" --route "$screenshot_route"
}

prepare_capture_dirs() {
  local output_dir="$1"
  local raw_dir="$2"

  mkdir -p "$output_dir" "$raw_dir"
  rm -f "$output_dir"/*.png "$raw_dir"/*.png
}

capture_shot() {
  local udid="$1"
  local output_dir="$2"
  local raw_dir="$3"
  local file="$4"
  local screenshot_route="$5"
  local launch_output
  local app_pid

  install_and_seed "$udid" "$screenshot_route"
  launch_output="$(run "$XCRUN" simctl launch "$udid" "$BUNDLE_ID")"
  app_pid="${launch_output##*: }"
  if [[ ! "$app_pid" =~ ^[0-9]+$ ]]; then
    printf 'Could not read app pid from launch output: %s\n' "$launch_output" >&2
    exit 1
  fi
  sleep 5
  if ! kill -0 "$app_pid" >/dev/null 2>&1; then
    printf 'App exited before screenshot capture for %s on %s.\n' "$file" "$udid" >&2
    exit 1
  fi
  run "$XCRUN" simctl io "$udid" screenshot "$raw_dir/$file"
  cp "$raw_dir/$file" "$output_dir/$file"
  run "$XCRUN" simctl terminate "$udid" "$BUNDLE_ID" >/dev/null 2>&1 || true
}

verify_dimensions() {
  local dir="$1"
  local width="$2"
  local height="$3"

  for image in "$dir"/*.png; do
    local actual_width
    local actual_height
    actual_width="$(/usr/bin/sips -g pixelWidth "$image" | awk '/pixelWidth/ { print $2 }')"
    actual_height="$(/usr/bin/sips -g pixelHeight "$image" | awk '/pixelHeight/ { print $2 }')"
    if [[ "$actual_width" != "$width" || "$actual_height" != "$height" ]]; then
      /usr/bin/sips -z "$height" "$width" "$image" >/dev/null
    fi
  done
}

main() {
  cd "$ROOT"
  prepare_node_env
  trap restore_node_env EXIT

  local runtime
  local iphone_69
  local iphone_67
  local ipad_129

  runtime="$(runtime_id)"
  iphone_69="$(ensure_device "ShuffleNote Screenshots iPhone 17 Pro Max" "com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro-Max" "$runtime")"
  iphone_67="$(ensure_device "ShuffleNote Screenshots iPhone 14 Pro Max" "com.apple.CoreSimulator.SimDeviceType.iPhone-14-Pro-Max" "$runtime")"
  ipad_129="$(ensure_device "ShuffleNote Screenshots iPad Pro 13-inch" "com.apple.CoreSimulator.SimDeviceType.iPad-Pro-13-inch-M5-12GB" "$runtime")"

  reset_device "$iphone_69"
  reset_device "$iphone_67"
  reset_device "$ipad_129"
  boot_device "$iphone_69"
  boot_device "$iphone_67"
  boot_device "$ipad_129"

  prepare_capture_dirs "$SCREENSHOT_ROOT/iphone-6.9" "$SCREENSHOT_ROOT/raw/iphone-17-pro-max"
  prepare_capture_dirs "$SCREENSHOT_ROOT/iphone-6.7" "$SCREENSHOT_ROOT/raw/iphone-14-pro-max"
  prepare_capture_dirs "$SCREENSHOT_ROOT/ipad-12.9" "$SCREENSHOT_ROOT/raw/ipad-pro-13"

  build_app "$iphone_69"

  for shot in "${SHOTS[@]}"; do
    local file="${shot%%|*}"
    local route="${shot#*|}"

    capture_shot "$iphone_69" "$SCREENSHOT_ROOT/iphone-6.9" "$SCREENSHOT_ROOT/raw/iphone-17-pro-max" "$file" "$route"
    capture_shot "$iphone_67" "$SCREENSHOT_ROOT/iphone-6.7" "$SCREENSHOT_ROOT/raw/iphone-14-pro-max" "$file" "$route"
    capture_shot "$ipad_129" "$SCREENSHOT_ROOT/ipad-12.9" "$SCREENSHOT_ROOT/raw/ipad-pro-13" "$file" "$route"
  done

  swift "$ROOT/scripts/generate-app-store-screenshots.swift"

  verify_dimensions "$SCREENSHOT_ROOT/iphone-6.9" 1320 2868
  verify_dimensions "$SCREENSHOT_ROOT/iphone-6.7" 1290 2796
  verify_dimensions "$SCREENSHOT_ROOT/ipad-12.9" 2048 2732

  run "$XCRUN" simctl terminate "$iphone_69" "$BUNDLE_ID" >/dev/null 2>&1 || true
  run "$XCRUN" simctl terminate "$iphone_67" "$BUNDLE_ID" >/dev/null 2>&1 || true
  run "$XCRUN" simctl terminate "$ipad_129" "$BUNDLE_ID" >/dev/null 2>&1 || true
}

main "$@"
