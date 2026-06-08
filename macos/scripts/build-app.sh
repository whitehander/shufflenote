#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
PROJECT_DIR="$(cd "$ROOT_DIR/.." && pwd)"
APP_DIR="$ROOT_DIR/build/ShuffleNoteMac.app"
EXECUTABLE="$ROOT_DIR/.build/release/ShuffleNoteMac"
DEVELOPMENT_ENTITLEMENTS="$ROOT_DIR/ShuffleNoteMac.entitlements"
APP_STORE_ENTITLEMENTS="$ROOT_DIR/ShuffleNoteMac.AppStore.entitlements"
BUNDLE_IDENTIFIER="${BUNDLE_IDENTIFIER:-com.whitehander.shufflenote}"
CLOUDKIT_CONTAINER_IDENTIFIER="${CLOUDKIT_CONTAINER_IDENTIFIER:-iCloud.com.whitehander.shufflenote}"
DEVELOPMENT_TEAM="${DEVELOPMENT_TEAM:-52S49Y5M5W}"
MAC_PROVISIONING_UDID="${MAC_PROVISIONING_UDID:-$(
  system_profiler SPHardwareDataType 2>/dev/null |
    awk -F ': ' '/Provisioning UDID/ { print $2; exit }'
)}"
MAC_PROVISIONING_UDID="${MAC_PROVISIONING_UDID:-$(
  ioreg -rd1 -c IOPlatformExpertDevice 2>/dev/null | awk -F '"' '/IOPlatformUUID/ { print $4; exit }'
)}"
MARKETING_VERSION="${MARKETING_VERSION:-$(
  /usr/bin/python3 -c 'import json, sys; print(json.load(open(sys.argv[1]))["expo"]["version"])' "$PROJECT_DIR/app.json" 2>/dev/null || printf "1.0.0"
)}"
BUNDLE_VERSION="${BUNDLE_VERSION:-$(
  /usr/bin/python3 -c 'import json, sys; print(json.load(open(sys.argv[1]))["expo"]["ios"]["buildNumber"])' "$PROJECT_DIR/app.json" 2>/dev/null || printf "2"
)}"
SHUFFLENOTE_ENABLE_ICLOUD_SIGNING="${SHUFFLENOTE_ENABLE_ICLOUD_SIGNING:-1}"
SHUFFLENOTE_ALLOW_NO_ICLOUD_SIGNING="${SHUFFLENOTE_ALLOW_NO_ICLOUD_SIGNING:-0}"
SHUFFLENOTE_SIGNING_MODE="${SHUFFLENOTE_SIGNING_MODE:-development}"
PROVISIONING_PROFILE="${PROVISIONING_PROFILE:-}"
CODESIGN_IDENTITY="${CODESIGN_IDENTITY:-}"

case "$SHUFFLENOTE_SIGNING_MODE" in
  development | app-store) ;;
  *)
    cat >&2 <<EOF
Unsupported SHUFFLENOTE_SIGNING_MODE: $SHUFFLENOTE_SIGNING_MODE
Use development for local iPhone builds, or app-store for TestFlight/App Store sync.
EOF
    exit 1
    ;;
esac

case "$SHUFFLENOTE_ENABLE_ICLOUD_SIGNING" in
  0 | 1 | auto) ;;
  *)
    cat >&2 <<EOF
Unsupported SHUFFLENOTE_ENABLE_ICLOUD_SIGNING: $SHUFFLENOTE_ENABLE_ICLOUD_SIGNING
Use 1 to require iCloud signing, auto to discover signing inputs, or 0 only with SHUFFLENOTE_ALLOW_NO_ICLOUD_SIGNING=1.
EOF
    exit 1
    ;;
esac

if [[ "$SHUFFLENOTE_ENABLE_ICLOUD_SIGNING" == "0" && "$SHUFFLENOTE_ALLOW_NO_ICLOUD_SIGNING" != "1" ]]; then
  cat >&2 <<EOF
iCloud signing is required for ShuffleNote macOS builds.
Refusing to build without iCloud entitlements because that app will show iCloud errors.
If you intentionally need an ad-hoc no-iCloud diagnostic build, set both:
  SHUFFLENOTE_ENABLE_ICLOUD_SIGNING=0 SHUFFLENOTE_ALLOW_NO_ICLOUD_SIGNING=1
EOF
  exit 1
fi

first_apple_development_identity() {
  security find-identity -p codesigning -v 2>/dev/null |
    awk -F '"' '/"Apple Development:/ { print $2; exit }'
}

first_apple_distribution_identity() {
  security find-identity -p codesigning -v 2>/dev/null |
    awk -F '"' '/"Apple Distribution:/ { print $2; exit }'
}

profile_matches() {
  local profile_plist="$1"
  local application_identifier
  local platforms
  local containers
  local icloud_services
  local name
  local devices

  application_identifier="$(
    /usr/libexec/PlistBuddy -c "Print :Entitlements:com.apple.application-identifier" "$profile_plist" 2>/dev/null ||
      /usr/libexec/PlistBuddy -c "Print :Entitlements:application-identifier" "$profile_plist" 2>/dev/null ||
      true
  )"
  [[ "$application_identifier" == "$DEVELOPMENT_TEAM.$BUNDLE_IDENTIFIER" ]] || return 1

  platforms="$(/usr/libexec/PlistBuddy -c "Print :Platform" "$profile_plist" 2>/dev/null || true)"
  [[ "$platforms" == *"OSX"* ]] || return 1

  name="$(/usr/libexec/PlistBuddy -c "Print :Name" "$profile_plist" 2>/dev/null || true)"
  devices="$(/usr/libexec/PlistBuddy -c "Print :ProvisionedDevices" "$profile_plist" 2>/dev/null || true)"

  if [[ "$SHUFFLENOTE_SIGNING_MODE" == "app-store" ]]; then
    [[ -z "$devices" ]] || return 1
  else
    [[ "$name" != *"CATALYST"* && "$name" != *"App Store"* ]] || return 1
    [[ -z "$MAC_PROVISIONING_UDID" || "$devices" == *"$MAC_PROVISIONING_UDID"* ]] || return 1
  fi

  containers="$(
    /usr/libexec/PlistBuddy -c "Print :Entitlements:com.apple.developer.icloud-container-identifiers" "$profile_plist" 2>/dev/null || true
  )"
  [[ "$containers" == *"$CLOUDKIT_CONTAINER_IDENTIFIER"* ]] || return 1

  icloud_services="$(
    /usr/libexec/PlistBuddy -c "Print :Entitlements:com.apple.developer.icloud-services" "$profile_plist" 2>/dev/null || true
  )"
  [[ "$icloud_services" == *"CloudDocuments"* || "$icloud_services" == *"*"* ]]
}

find_matching_profile() {
  local profile_dirs=(
    "$ROOT_DIR/build/profiles"
    "$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles"
    "$HOME/Library/MobileDevice/Provisioning Profiles"
  )
  local profile_dir
  local profile
  local plist

  for profile_dir in "${profile_dirs[@]}"; do
    [[ -d "$profile_dir" ]] || continue

    for profile in "$profile_dir"/*.provisionprofile "$profile_dir"/*.mobileprovision; do
      [[ -f "$profile" ]] || continue

      plist="$(mktemp)"
      if security cms -D -i "$profile" > "$plist" 2>/dev/null && profile_matches "$plist"; then
        rm -f "$plist"
        printf "%s\n" "$profile"
        return 0
      fi
      rm -f "$plist"
    done
  done

  return 1
}

validate_profile() {
  local profile="$1"
  local plist

  [[ -f "$profile" ]] || return 1

  plist="$(mktemp)"
  if security cms -D -i "$profile" > "$plist" 2>/dev/null && profile_matches "$plist"; then
    rm -f "$plist"
    return 0
  fi

  rm -f "$plist"
  return 1
}

if [[ -z "$CODESIGN_IDENTITY" && "$SHUFFLENOTE_ENABLE_ICLOUD_SIGNING" != "0" ]]; then
  if [[ "$SHUFFLENOTE_SIGNING_MODE" == "app-store" ]]; then
    CODESIGN_IDENTITY="$(first_apple_distribution_identity)"
  else
    CODESIGN_IDENTITY="$(first_apple_development_identity)"
  fi
fi
CODESIGN_IDENTITY="${CODESIGN_IDENTITY:--}"
if [[ "$SHUFFLENOTE_SIGNING_MODE" == "app-store" ]]; then
  ENTITLEMENTS="${ENTITLEMENTS:-$APP_STORE_ENTITLEMENTS}"
else
  ENTITLEMENTS="${ENTITLEMENTS:-$DEVELOPMENT_ENTITLEMENTS}"
fi

if [[ "$SHUFFLENOTE_ENABLE_ICLOUD_SIGNING" == "auto" ]]; then
  if [[ "$CODESIGN_IDENTITY" != "-" ]]; then
    if [[ -z "$PROVISIONING_PROFILE" ]]; then
      PROVISIONING_PROFILE="$(find_matching_profile || true)"
    fi

    if [[ -n "$PROVISIONING_PROFILE" && -f "$PROVISIONING_PROFILE" ]]; then
      SHUFFLENOTE_ENABLE_ICLOUD_SIGNING=1
    else
      cat >&2 <<EOF
No matching macOS iCloud provisioning profile found; refusing to build without iCloud entitlements.
Set PROVISIONING_PROFILE=/absolute/path/to/profile for an iCloud-capable build.
EOF
      exit 1
    fi
  else
    cat >&2 <<EOF
No Apple code signing identity found; refusing to build without iCloud entitlements.
Set CODESIGN_IDENTITY and PROVISIONING_PROFILE for an iCloud-capable build.
EOF
    exit 1
  fi
fi

cd "$ROOT_DIR"
swift build -c release

rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS"
mkdir -p "$APP_DIR/Contents/Resources"

cp "$EXECUTABLE" "$APP_DIR/Contents/MacOS/ShuffleNoteMac"
cp "$ROOT_DIR/Resources/AppIcon.icns" "$APP_DIR/Contents/Resources/AppIcon.icns"
cat > "$APP_DIR/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key>
  <string>ShuffleNoteMac</string>
  <key>CFBundleIdentifier</key>
  <string>$BUNDLE_IDENTIFIER</string>
  <key>CFBundleName</key>
  <string>ShuffleNote</string>
  <key>CFBundleDisplayName</key>
  <string>ShuffleNote</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>$MARKETING_VERSION</string>
  <key>CFBundleSupportedPlatforms</key>
  <array>
    <string>MacOSX</string>
  </array>
  <key>CFBundleVersion</key>
  <string>$BUNDLE_VERSION</string>
  <key>ITSAppUsesNonExemptEncryption</key>
  <false/>
  <key>LSApplicationCategoryType</key>
  <string>public.app-category.productivity</string>
  <key>LSMinimumSystemVersion</key>
  <string>13.0</string>
  <key>NSHighResolutionCapable</key>
  <true/>
  <key>SHUFFLENOTE_CLOUDKIT_CONTAINER_ID</key>
  <string>$CLOUDKIT_CONTAINER_IDENTIFIER</string>
  <key>SHUFFLENOTE_ICLOUD_CONTAINER_ID</key>
  <string>$CLOUDKIT_CONTAINER_IDENTIFIER</string>
  <key>NSUbiquitousContainers</key>
  <dict>
    <key>$CLOUDKIT_CONTAINER_IDENTIFIER</key>
    <dict>
      <key>NSUbiquitousContainerIsDocumentScopePublic</key>
      <true/>
      <key>NSUbiquitousContainerName</key>
      <string>ShuffleNote</string>
      <key>NSUbiquitousContainerSupportedFolderLevels</key>
      <string>Any</string>
    </dict>
  </dict>
</dict>
</plist>
PLIST

if [[ "$CODESIGN_IDENTITY" == "-" || "$SHUFFLENOTE_ENABLE_ICLOUD_SIGNING" != "1" ]]; then
  codesign --force --deep --sign "$CODESIGN_IDENTITY" "$APP_DIR"
else
  if [[ -z "$PROVISIONING_PROFILE" ]]; then
    PROVISIONING_PROFILE="$(find_matching_profile || true)"
  elif ! validate_profile "$PROVISIONING_PROFILE"; then
    cat >&2 <<EOF
The provisioning profile does not match this Mac build:
$PROVISIONING_PROFILE

Expected team $DEVELOPMENT_TEAM, bundle $BUNDLE_IDENTIFIER, platform OSX,
container $CLOUDKIT_CONTAINER_IDENTIFIER, and signing mode $SHUFFLENOTE_SIGNING_MODE.
EOF
    exit 1
  fi

  if [[ -z "$PROVISIONING_PROFILE" || ! -f "$PROVISIONING_PROFILE" ]]; then
    cat >&2 <<EOF
No macOS iCloud provisioning profile found for $BUNDLE_IDENTIFIER.
Download a matching macOS profile for team $DEVELOPMENT_TEAM and container $CLOUDKIT_CONTAINER_IDENTIFIER,
set PROVISIONING_PROFILE=/absolute/path/to/profile.
EOF
    exit 1
  fi

  cp "$PROVISIONING_PROFILE" "$APP_DIR/Contents/embedded.provisionprofile"
  codesign --force --deep --generate-entitlement-der --sign "$CODESIGN_IDENTITY" --entitlements "$ENTITLEMENTS" "$APP_DIR"
fi

if [[ "$SHUFFLENOTE_ENABLE_ICLOUD_SIGNING" == "1" ]]; then
  SIGNED_ENTITLEMENTS_PLIST="$(mktemp)"
  codesign -d --entitlements :- "$APP_DIR" > "$SIGNED_ENTITLEMENTS_PLIST" 2>/dev/null
  SIGNED_ICLOUD_CONTAINERS="$(
    /usr/libexec/PlistBuddy -c "Print :com.apple.developer.icloud-container-identifiers" "$SIGNED_ENTITLEMENTS_PLIST" 2>/dev/null ||
      true
  )"
  SIGNED_ICLOUD_SERVICES="$(
    /usr/libexec/PlistBuddy -c "Print :com.apple.developer.icloud-services" "$SIGNED_ENTITLEMENTS_PLIST" 2>/dev/null ||
      true
  )"
  rm -f "$SIGNED_ENTITLEMENTS_PLIST"

  if [[ "$SIGNED_ICLOUD_CONTAINERS" != *"$CLOUDKIT_CONTAINER_IDENTIFIER"* ||
        "$SIGNED_ICLOUD_SERVICES" != *"CloudDocuments"* ]]; then
    cat >&2 <<EOF
Signed app is missing the required iCloud Drive entitlements.
Expected container $CLOUDKIT_CONTAINER_IDENTIFIER and service CloudDocuments.
EOF
    exit 1
  fi

  echo "iCloud service: CloudDocuments"
fi

echo "$APP_DIR"
