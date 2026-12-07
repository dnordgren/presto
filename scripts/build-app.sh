#!/usr/bin/env bash
# Package Presto as a menu-bar .app and sign it so TCC can bind to the bundle.
#
# Host build (local development):
#   ./scripts/build-app.sh
#
# Universal release build (what .github/workflows/release.yml runs):
#   PRESTO_ARCHES=arm64,x86_64 ./scripts/build-app.sh
#
# The marketing version is the contents of VERSION at the repo root.
# CFBundleShortVersionString and CFBundleVersion are both stamped from it.
# The macOS deployment target in the per-arch triples below is 14.0, matching
# Package.swift and LSMinimumSystemVersion.
#
# CODESIGN_IDENTITY selects the signing identity. The default is ad-hoc ("-").
# An ad-hoc signature is different after every rebuild, so macOS drops the
# Accessibility and Input Monitoring grants and asks for them again. Point this
# at an Apple Development certificate, or at a stable self-signed certificate,
# to keep those grants across rebuilds:
#
#   CODESIGN_IDENTITY="Apple Development: Your Name (TEAMID)" ./scripts/build-app.sh
#
# Create a stable self-signed identity once with Keychain Access (Certificate
# Assistant → Create a Certificate, type Code Signing) and pass that name.
set -euo pipefail

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "scripts/build-app.sh must be run on macOS." >&2
  exit 1
fi

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

echo "== Presto build environment =="
sw_vers || true
uname -a
xcodebuild -version
xcode-select -p
xcrun --show-sdk-path
xcrun --show-sdk-version
swift --version
echo "PRESTO_ARCHES=${PRESTO_ARCHES:-<host default>}"
echo "PRESTO_SWIFT_VERBOSE=${PRESTO_SWIFT_VERBOSE:-0}"

if [[ ! -f "$ROOT/VERSION" ]]; then
  echo "VERSION file missing at $ROOT/VERSION" >&2
  exit 1
fi
VERSION="$(tr -d '[:space:]' < "$ROOT/VERSION")"
if [[ ! "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  echo "VERSION must be MAJOR.MINOR.PATCH, got: '${VERSION}'" >&2
  exit 1
fi
echo "VERSION=${VERSION}"

ARCHES=()
if [[ -n "${PRESTO_ARCHES:-}" ]]; then
  IFS=',' read -r -a RAW_ARCHES <<< "${PRESTO_ARCHES}"
  for arch in "${RAW_ARCHES[@]}"; do
    arch="${arch//[[:space:]]/}"
    if [[ -n "$arch" ]]; then
      ARCHES+=("$arch")
    fi
  done
  if [[ ${#ARCHES[@]} -eq 0 ]]; then
    echo "PRESTO_ARCHES is set but empty: '${PRESTO_ARCHES}'" >&2
    exit 1
  fi
fi

SWIFT_ARGS=(-c release)
if [[ "${PRESTO_SWIFT_VERBOSE:-}" == "1" ]]; then
  SWIFT_ARGS+=(-v)
fi

triple_for() {
  case "$1" in
    arm64) printf '%s\n' "arm64-apple-macosx14.0" ;;
    x86_64) printf '%s\n' "x86_64-apple-macosx14.0" ;;
    *)
      echo "Unsupported architecture '$1'. Use arm64 or x86_64." >&2
      exit 1
      ;;
  esac
}

# Logs go to stderr so command substitution only captures the binary path.
# Callers must check the function status: command substitutions do not reliably
# abort the script under `set -e` on the macOS system bash.
run_swift() {
  local status=0
  if "$@"; then
    return 0
  else
    status=$?
  fi
  echo "Command failed (exit ${status}): $*" >&2
  echo "Re-run with PRESTO_SWIFT_VERBOSE=1 for the full SwiftPM log." >&2
  return "$status"
}

build_triple() {
  local triple="$1"
  local bin_dir="" bin=""
  echo "== swift build ${SWIFT_ARGS[*]} --triple ${triple} ==" >&2
  # stdout of swift build must not leak into the captured binary path.
  if ! run_swift swift build "${SWIFT_ARGS[@]}" --triple "$triple" >&2; then
    return 1
  fi
  if ! bin_dir="$(swift build "${SWIFT_ARGS[@]}" --triple "$triple" --show-bin-path)"; then
    echo "swift build --show-bin-path failed for triple ${triple}." >&2
    return 1
  fi
  bin="${bin_dir}/Presto"
  if [[ ! -x "$bin" ]]; then
    echo "Release binary not found at ${bin}" >&2
    echo "swift build --show-bin-path returned: ${bin_dir}" >&2
    return 1
  fi
  printf '%s\n' "$bin"
}

build_host() {
  local bin_dir="" bin=""
  echo "== swift build ${SWIFT_ARGS[*]} ==" >&2
  # stdout of swift build must not leak into the captured binary path.
  if ! run_swift swift build "${SWIFT_ARGS[@]}" >&2; then
    return 1
  fi
  if ! bin_dir="$(swift build "${SWIFT_ARGS[@]}" --show-bin-path)"; then
    echo "swift build --show-bin-path failed." >&2
    return 1
  fi
  bin="${bin_dir}/Presto"
  if [[ ! -x "$bin" ]]; then
    echo "Release binary not found at ${bin}" >&2
    echo "swift build --show-bin-path returned: ${bin_dir}" >&2
    return 1
  fi
  printf '%s\n' "$bin"
}

BIN=""
if [[ ${#ARCHES[@]} -eq 0 ]]; then
  BIN="$(build_host)" || exit 1
elif [[ ${#ARCHES[@]} -eq 1 ]]; then
  BIN="$(build_triple "$(triple_for "${ARCHES[0]}")")" || exit 1
else
  PARTS=()
  for arch in "${ARCHES[@]}"; do
    part="$(build_triple "$(triple_for "$arch")")" || exit 1
    PARTS+=("$part")
  done
  work="$(mktemp -d)"
  UNIVERSAL="${work}/Presto"
  echo "== lipo -create ${PARTS[*]} -output ${UNIVERSAL} ==" >&2
  if ! lipo -create "${PARTS[@]}" -output "$UNIVERSAL"; then
    echo "lipo failed to combine: ${PARTS[*]}" >&2
    exit 1
  fi
  BIN="$UNIVERSAL"
fi

echo "== Binary =="
file "$BIN"
LIPO_INFO="$(lipo -info "$BIN")"
echo "$LIPO_INFO"
if [[ ${#ARCHES[@]} -gt 0 ]]; then
  for arch in "${ARCHES[@]}"; do
    if ! grep -Eq "(^|[[:space:]])${arch}([[:space:]]|$)" <<< "$LIPO_INFO"; then
      echo "Binary is missing requested architecture '${arch}'." >&2
      echo "lipo -info: ${LIPO_INFO}" >&2
      exit 1
    fi
  done
fi
echo "== Build versions =="
if ! xcrun vtool -show-build "$BIN"; then
  echo "vtool -show-build failed for ${BIN}" >&2
  exit 1
fi

ICON="$ROOT/Resources/AppIcon.icns"
if [[ ! -f "$ICON" ]]; then
  echo "App icon missing at $ICON" >&2
  exit 1
fi

APP="$ROOT/dist/Presto.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Presto"
chmod +x "$APP/Contents/MacOS/Presto"
cp "$ICON" "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>en</string>
  <key>CFBundleDisplayName</key>
  <string>Presto</string>
  <key>CFBundleExecutable</key>
  <string>Presto</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>CFBundleIdentifier</key>
  <string>com.dnordgren.presto</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>Presto</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>${VERSION}</string>
  <key>CFBundleVersion</key>
  <string>${VERSION}</string>
  <key>LSMinimumSystemVersion</key>
  <string>14.0</string>
  <key>LSUIElement</key>
  <true/>
  <key>NSHighResolutionCapable</key>
  <true/>
  <key>NSPrincipalClass</key>
  <string>NSApplication</string>
  <key>NSSupportsAutomaticTermination</key>
  <false/>
</dict>
</plist>
PLIST

printf 'APPL????' > "$APP/Contents/PkgInfo"

STAMPED="$(plutil -extract CFBundleShortVersionString raw -o - "$APP/Contents/Info.plist")"
if [[ "$STAMPED" != "$VERSION" ]]; then
  echo "Info.plist CFBundleShortVersionString is '${STAMPED}', expected '${VERSION}'." >&2
  exit 1
fi

# Ad-hoc ("-") is the fallback. A stable identity keeps TCC grants. See the header.
IDENTITY="${CODESIGN_IDENTITY:--}"
if [[ "$IDENTITY" == "-" ]]; then
  echo "codesign: ad-hoc identity. Accessibility and Input Monitoring grants will not survive the next rebuild." >&2
  echo "Set CODESIGN_IDENTITY to a stable certificate to keep them. See the comment at the top of this script." >&2
fi
echo "== codesign (${IDENTITY}) =="
codesign --force --deep --sign "$IDENTITY" "$APP"
codesign --verify --deep --strict --verbose=4 "$APP"
codesign -dv --verbose=4 "$APP"

echo "== Gatekeeper assessment =="
if ! spctl --assess --verbose=4 --type execute "$APP"; then
  echo "spctl rejected ${APP}." >&2
  echo "An ad-hoc, unnotarized build is expected to fail this check. The .app is still produced." >&2
fi

echo "Built $APP (version ${VERSION}, codesign identity: ${IDENTITY})"
