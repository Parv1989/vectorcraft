#!/usr/bin/env bash
# Build, sign and (optionally) notarize the macOS release artifacts:
#
#   $DIST/vectorcraft-<version>-macos-<arch>.dmg          VectorCraft.app on a drag-to-Applications DMG
#   $DIST/vectorcraft-cli-<version>-macos-<arch>.zip      the headless CLI
#
# Usage: packaging/macos/package.sh [--arch universal|aarch64|x86_64] [--skip-build]
#
# Signing (env):
#   MACOS_SIGN_IDENTITY   codesign identity (name or SHA-1). Default "-" = ad-hoc (local testing;
#                         Gatekeeper will reject the result on other Macs). In CI, import-cert.sh sets it.
#   MACOS_KEYCHAIN        keychain holding the identity (optional)
# Notarization (env; all three needed, and a real identity):
#   APPLE_ID, APPLE_PASSWORD (app-specific password), APPLE_TEAM_ID
set -euo pipefail
# shellcheck source=../env.sh
. "$(dirname "${BASH_SOURCE[0]}")/../env.sh"
HERE="$ROOT/packaging/macos"

ARCH=universal
SKIP_BUILD=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --arch) ARCH="$2"; shift 2 ;;
    --skip-build) SKIP_BUILD=1; shift ;;
    -h | --help) sed -n '2,16p' "$0"; exit 0 ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done
case "$ARCH" in
  universal) TARGETS=(aarch64-apple-darwin x86_64-apple-darwin); SWIFT_ARCHS=(arm64 x86_64) ;;
  aarch64) TARGETS=(aarch64-apple-darwin); SWIFT_ARCHS=(arm64) ;;
  x86_64) TARGETS=(x86_64-apple-darwin); SWIFT_ARCHS=(x86_64) ;;
  *) echo "unknown --arch $ARCH" >&2; exit 2 ;;
esac

# Keep in sync with LSMinimumSystemVersion in Info.plist.in.
export MACOSX_DEPLOYMENT_TARGET=11.0
IDENTITY="${MACOS_SIGN_IDENTITY:--}"
SHORT_VERSION="${VERSION%%-*}"
WORK="$CARGO_TARGET_DIR/macos-package"
APP="$WORK/VectorCraft.app"
DMG="$DIST/vectorcraft-$VERSION-macos-$ARCH.dmg"
CLI_ZIP="$DIST/vectorcraft-cli-$VERSION-macos-$ARCH.zip"

NOTARIZE=0
if [[ "$IDENTITY" = "-" ]]; then
  warn "macOS: ad-hoc signing (no MACOS_SIGN_IDENTITY); artifacts are not notarized"
elif [[ -n "${APPLE_ID:-}" ]] && [[ -n "${APPLE_PASSWORD:-}" ]] && [[ -n "${APPLE_TEAM_ID:-}" ]]; then
  NOTARIZE=1
else
  warn "macOS: APPLE_ID / APPLE_PASSWORD / APPLE_TEAM_ID incomplete; signed but not notarized"
fi

echo "==> VectorCraft $VERSION for macOS ($ARCH), identity: $IDENTITY, notarize: $NOTARIZE"

# ---- build -------------------------------------------------------------------------------------
if [[ "$SKIP_BUILD" = 0 ]]; then
  args=()
  for t in "${TARGETS[@]}"; do args+=(--target "$t"); done
  (cd "$ROOT" && cargo build --release --locked -p vectorcraft -p vectorcraft-cli "${args[@]}")
fi

rm -rf "$WORK"
mkdir -p "$WORK/bin"
for bin in vectorcraft vectorcraft-cli; do
  inputs=()
  for t in "${TARGETS[@]}"; do inputs+=("$CARGO_TARGET_DIR/$t/release/$bin"); done
  lipo -create -output "$WORK/bin/$bin" "${inputs[@]}"
  lipo -info "$WORK/bin/$bin"
  # Verify every requested slice is present (especially both slices in universal builds).
  for swift_arch in "${SWIFT_ARCHS[@]}"; do
    lipo "$WORK/bin/$bin" -verify_arch "$swift_arch"
  done
done

# lipo creates a fresh output file and may not preserve the source executable mode.
# Restore executable permissions before bundling or running either universal binary.
chmod 755 "$WORK/bin/vectorcraft" "$WORK/bin/vectorcraft-cli"

# ---- signing helpers ---------------------------------------------------------------------------
sign() {
  # Hardened runtime + secure timestamp for a real identity; ad-hoc can't be timestamped.
  local ts=(--timestamp)
  [[ "$IDENTITY" = "-" ]] && ts=(--timestamp=none)
  local kc=()
  [[ -n "${MACOS_KEYCHAIN:-}" ]] && kc=(--keychain "$MACOS_KEYCHAIN")
  codesign --force --sign "$IDENTITY" ${kc[@]+"${kc[@]}"} "${ts[@]}" "$@"
}

verify_app() {
  # Verify nested code explicitly instead of relying on codesign --deep. On the
  # ad-hoc CI build, deep verification mis-reports the embedded Quick Look XPC
  # extension as an unsigned subcomponent.
  local app="$1"
  local quicklook="$app/Contents/PlugIns/VectorCraftQuickLook.appex"
  codesign --verify --strict --verbose=2 "$app/Contents/MacOS/VectorCraft"
  codesign --verify --strict --verbose=2 "$app/Contents/Helpers/vectorcraft-cli"
  codesign --verify --strict --verbose=2 "$quicklook/Contents/MacOS/VectorCraftQuickLook"
  codesign --verify --strict --verbose=2 "$quicklook"
  codesign --verify --strict --verbose=2 "$app"
}

notarize() {
  local file="$1" out id status
  echo "==> notarizing $(basename "$file") (this can take a few minutes)"
  out="$(xcrun notarytool submit "$file" --apple-id "$APPLE_ID" --password "$APPLE_PASSWORD" \
    --team-id "$APPLE_TEAM_ID" --wait --timeout 1h --output-format json)" || true
  echo "$out"
  id="$(printf '%s' "$out" | plutil -extract id raw -o - - 2>/dev/null || true)"
  status="$(printf '%s' "$out" | plutil -extract status raw -o - - 2>/dev/null || true)"
  if [[ "$status" != "Accepted" ]]; then
    if [[ -n "$id" ]]; then
      xcrun notarytool log "$id" --apple-id "$APPLE_ID" --password "$APPLE_PASSWORD" --team-id "$APPLE_TEAM_ID" || true
    fi
    echo "error: notarization of $(basename "$file") failed (status: ${status:-unknown})" >&2
    exit 1
  fi
}

# `stapler staple` and `stapler validate` both fetch the ticket from Apple's CloudKit, and a dropped
# connection there (NSURLErrorDomain -1005, "Error 68") fails them although notarization worked.
# Both are idempotent, so retry with a pause; a missing or bad ticket still fails every try.
stapler_retry() {
  local try op="$1" target="$2"
  for try in 1 2 3 4; do
    xcrun stapler "$op" "$target" && return 0
    [[ "$try" = 4 ]] && break
    echo "stapler $op failed (try $try of 4); retrying in $((try * 20)) s" >&2
    sleep $((try * 20))
  done
  echo "error: stapler $op $(basename "$target") failed 4 times" >&2
  exit 1
}

# ---- VectorCraft.app ----------------------------------------------------------------------------
echo "==> assembling $APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
# Executable and icon carry the display name (CFBundleExecutable / CFBundleIconFile).
cp "$WORK/bin/vectorcraft" "$APP/Contents/MacOS/VectorCraft"
cp "$ROOT/assets/app-icon/vectorcraft.icns" "$APP/Contents/Resources/VectorCraft.icns"

# Bundle the headless renderer used by the Quick Look thumbnail extension.
mkdir -p "$APP/Contents/Helpers" "$APP/Contents/PlugIns/VectorCraftQuickLook.appex/Contents/MacOS"
cp "$WORK/bin/vectorcraft-cli" "$APP/Contents/Helpers/vectorcraft-cli"
chmod 755 "$APP/Contents/Helpers/vectorcraft-cli"

# Compile the native Quick Look extension for the package architectures.
QUICKLOOK_BUILD="$WORK/quicklook"
mkdir -p "$QUICKLOOK_BUILD"
for swift_arch in "${SWIFT_ARCHS[@]}"; do
  swiftc -target "${swift_arch}-apple-macosx11.0" -module-name VectorCraftQuickLook -O \
    -framework AppKit -framework QuickLook -framework QuickLookThumbnailing \
    -o "$QUICKLOOK_BUILD/VectorCraftQuickLook-$swift_arch" "$HERE/QuickLook/ThumbnailProvider.swift"
done
QUICKLOOK_BINARIES=()
for swift_arch in "${SWIFT_ARCHS[@]}"; do
  QUICKLOOK_BINARIES+=("$QUICKLOOK_BUILD/VectorCraftQuickLook-$swift_arch")
done
lipo -create -output "$APP/Contents/PlugIns/VectorCraftQuickLook.appex/Contents/MacOS/VectorCraftQuickLook" \
  "${QUICKLOOK_BINARIES[@]}"
for swift_arch in "${SWIFT_ARCHS[@]}"; do
  lipo "$APP/Contents/PlugIns/VectorCraftQuickLook.appex/Contents/MacOS/VectorCraftQuickLook" -verify_arch "$swift_arch"
done
cp "$HERE/QuickLook/Info.plist" "$APP/Contents/PlugIns/VectorCraftQuickLook.appex/Contents/Info.plist"
plutil -lint "$APP/Contents/PlugIns/VectorCraftQuickLook.appex/Contents/Info.plist"
chmod 755 "$APP/Contents/PlugIns/VectorCraftQuickLook.appex/Contents/MacOS/VectorCraftQuickLook"
sed -e "s/@VERSION@/$VERSION/g" -e "s/@SHORT_VERSION@/$SHORT_VERSION/g" \
  -e "s/@BUILD_SHA@/${VECTORCRAFT_BUILD_SHA:-unknown}/g" \
  "$HERE/Info.plist.in" >"$APP/Contents/Info.plist"
plutil -lint "$APP/Contents/Info.plist"
printf 'APPL????' >"$APP/Contents/PkgInfo"
# The licences of the craft-fonts fonts embedded in the binary (release builds).
copy_docs "$APP/Contents/Resources"

# Sign nested code before the containing app. In particular, the CLI helper must have a
# standalone signature before codesign seals the outer VectorCraft.app bundle; otherwise
# codesign reports the helper as an unsigned subcomponent while signing the app.
HELPER="$APP/Contents/Helpers/vectorcraft-cli"
QUICKLOOK="$APP/Contents/PlugIns/VectorCraftQuickLook.appex"
QUICKLOOK_EXEC="$QUICKLOOK/Contents/MacOS/VectorCraftQuickLook"

sign --options runtime "$HELPER"
codesign --verify --strict --verbose=2 "$HELPER"

# Sign the Quick Look executable first, then its extension bundle.
sign --options runtime "$QUICKLOOK_EXEC"
codesign --verify --strict --verbose=2 "$QUICKLOOK_EXEC"
sign --options runtime "$QUICKLOOK"
codesign --verify --strict --verbose=2 "$QUICKLOOK"

# Sign the main executable only after all nested code has valid signatures, then seal the app.
sign --options runtime --entitlements "$HERE/entitlements.plist" "$APP/Contents/MacOS/VectorCraft"
codesign --verify --strict --verbose=2 "$APP/Contents/MacOS/VectorCraft"
sign --options runtime --entitlements "$HERE/entitlements.plist" "$APP"
verify_app "$APP"

if [[ "$NOTARIZE" = 1 ]]; then
  ditto -c -k --keepParent "$APP" "$WORK/VectorCraft-notarize.zip"
  notarize "$WORK/VectorCraft-notarize.zip"
  stapler_retry staple "$APP"
  stapler_retry validate "$APP"
  spctl --assess --type execute -vvv "$APP"
fi

# ---- DMG ---------------------------------------------------------------------------------------
echo "==> building $DMG"
STAGE="$WORK/dmg"
mkdir -p "$STAGE"
ditto "$APP" "$STAGE/VectorCraft.app"
ln -s /Applications "$STAGE/Applications"
# Finder window layout: background, icon size and positions (packaging/macos/dmg/README.md).
mkdir -p "$STAGE/.background"
cp "$HERE/dmg/background.tiff" "$STAGE/.background/background.tiff"
cp "$HERE/dmg/DS_Store" "$STAGE/.DS_Store"
rm -f "$DMG"
# `hdiutil create -srcfolder` writes the files as they are. `makehybrid -hfs` gave every file a
# com.apple.FinderInfo, which `codesign --verify --strict` rejects as "Finder information, or
# similar detritus" on the app in the image and on a copy installed from it (#1085, as PdfCraft's
# storytold/pdfcraft#823). `create` attaches a device while it copies, which fails now and then on
# CI runners ("Resource busy"), so it gets a few tries. The volume name has no version: .DS_Store
# finds the background through an alias that includes it.
# Usage: hdiutil_retry with an operation and hdiutil arguments; retries up to five times.
hdiutil_retry() {
  local what="$1" attempt
  shift
  for attempt in 1 2 3 4 5; do
    if hdiutil "$@"; then
      return 0
    fi
    [[ "$attempt" = 5 ]] && { echo "hdiutil $what failed 5 times" >&2; return 1; }
    echo "hdiutil $what failed (attempt $attempt of 5); retrying in $((attempt * 10))s" >&2
    sleep $((attempt * 10))
  done
}
# Level 6 gives a much faster compression pass with a good size/speed balance.
hdiutil_retry create create -srcfolder "$STAGE" -volname "VectorCraft" -fs HFS+ -format UDZO -imagekey zlib-level=6 -ov "$DMG"
sign "$DMG"
codesign --verify --strict --verbose=2 "$DMG"
# The app inside the image must still pass --strict, so a makehybrid-style regression can't ship.
MOUNT="$WORK/dmg-check"
rm -rf "$MOUNT"
mkdir -p "$MOUNT"
hdiutil_retry attach attach -nobrowse -readonly -mountpoint "$MOUNT" "$DMG" >/dev/null
if ! verify_app "$MOUNT/VectorCraft.app"; then
  hdiutil_retry detach detach "$MOUNT" >/dev/null || true
  exit 1
fi
hdiutil_retry detach detach "$MOUNT" >/dev/null
if [[ "$NOTARIZE" = 1 ]]; then
  notarize "$DMG"
  stapler_retry staple "$DMG"
  stapler_retry validate "$DMG"
  spctl --assess --type open --context context:primary-signature -vvv "$DMG"
fi

# ---- CLI ---------------------------------------------------------------------------------------
echo "==> building $CLI_ZIP"
CLI_DIR="$WORK/vectorcraft-cli-$VERSION-macos-$ARCH"
mkdir -p "$CLI_DIR"
cp "$WORK/bin/vectorcraft-cli" "$CLI_DIR/"
copy_docs "$CLI_DIR"
sign --options runtime "$CLI_DIR/vectorcraft-cli"
codesign --verify --strict --verbose=2 "$CLI_DIR/vectorcraft-cli"
rm -f "$CLI_ZIP"
ditto -c -k --keepParent "$CLI_DIR" "$CLI_ZIP"
# A bare Mach-O can't carry a stapled ticket; Gatekeeper looks the notarization up online.
if [[ "$NOTARIZE" = 1 ]]; then notarize "$CLI_ZIP"; fi

"$WORK/bin/vectorcraft-cli" --version
echo "==> done"
ls -lh "$DMG" "$CLI_ZIP"
