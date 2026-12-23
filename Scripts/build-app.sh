#!/usr/bin/env bash
# Assembles SimNap.app — a normal macOS application bundle for the menu bar
# app — and validates it. The product lands in Release/ inside the repo
# (git-ignored); pass --install to also copy it into /Applications.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
HOST_DIR="$ROOT/Host"
BUILD_DIR="$ROOT/Release"
APP="$BUILD_DIR/SimNap.app"
CONFIGURATION="release"
INSTALL_DIR=""
CLI_DIR=""
SELF_TEST_CLI_LINK=0
VERSION_SOURCE="$ROOT/Host/Sources/SimulatorNetworkHostCore/SimNapVersion.swift"
VERSION=$(sed -n 's/.*static let current = "\(.*\)".*/\1/p' "$VERSION_SOURCE")

while [ $# -gt 0 ]; do
  case "$1" in
    --debug)   CONFIGURATION="debug" ;;
    --install) INSTALL_DIR="/Applications" ;;
    --install-to) INSTALL_DIR="${2:?--install-to needs a directory}"; shift ;;
    --cli-dir) CLI_DIR="${2:?--cli-dir needs a directory}"; shift ;;
    --self-test-cli-link) SELF_TEST_CLI_LINK=1 ;;
    -h|--help)
      echo "usage: $(basename "$0") [--debug] [--install | --install-to <dir>] [--cli-dir <dir>]"
      exit 0 ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
  shift
done

log() { echo "[build-app] $*"; }
die() { echo "[build-app] FAILED: $*" >&2; exit 1; }

# Places the CLI symlink without destroying anything it does not own.
#
# `ln -sf` would silently replace whatever sits at that path, which may be
# another tool or a hand-managed install. Only an absent path, or a symlink
# already pointing into a SimNap bundle, may be written.
#
# Returns 0 when linked, 1 when the path is occupied by something else.
# `-L` is tested before `-e` because `-e` is false for a broken symlink.
link_cli() {
  local target=$1 link=$2
  if [ -L "$link" ]; then
    case "$(readlink "$link")" in
      */SimNap.app/Contents/MacOS/simnap-cli) ln -sf "$target" "$link"; return 0 ;;
      *) return 1 ;;
    esac
  elif [ -e "$link" ]; then
    return 1
  fi
  ln -s "$target" "$link"
}

if [ "$SELF_TEST_CLI_LINK" -eq 1 ]; then
  scratch=$(mktemp -d)
  trap 'rm -rf "$scratch"' EXIT
  ours="/Applications/SimNap.app/Contents/MacOS/simnap-cli"
  other="$scratch/another-simnap"
  : > "$other"
  failures=0
  check() {
    if [ "$2" = "$3" ]; then echo "  PASS  $1"; else echo "  FAIL  $1 (expected $2, got $3)"; failures=$((failures + 1)); fi
  }

  # 1. nothing there yet
  link_cli "$ours" "$scratch/a" && r=linked || r=refused
  check "absent destination is linked" "linked" "$r"
  check "  and points at the CLI" "$ours" "$(readlink "$scratch/a")"

  # 2. an existing SimNap symlink is ours to update
  ln -s "/Applications/SimNap.app/Contents/MacOS/simnap-cli" "$scratch/b"
  link_cli "$ours" "$scratch/b" && r=linked || r=refused
  check "existing SimNap symlink is updated" "linked" "$r"

  # 3. the same, dangling
  ln -s "/nonexistent/SimNap.app/Contents/MacOS/simnap-cli" "$scratch/c"
  link_cli "$ours" "$scratch/c" && r=linked || r=refused
  check "broken SimNap symlink is replaced" "linked" "$r"
  check "  and now points at the CLI" "$ours" "$(readlink "$scratch/c")"

  # 4. someone else's symlink
  ln -s "$other" "$scratch/d"
  link_cli "$ours" "$scratch/d" && r=linked || r=refused
  check "unrelated symlink is refused" "refused" "$r"
  check "  and is left untouched" "$other" "$(readlink "$scratch/d")"

  # 5. someone else's executable
  printf '#!/bin/sh\necho other\n' > "$scratch/e"; chmod +x "$scratch/e"
  before=$(shasum "$scratch/e" | awk '{print $1}')
  link_cli "$ours" "$scratch/e" && r=linked || r=refused
  check "unrelated executable is refused" "refused" "$r"
  check "  and is left byte-for-byte" "$before" "$(shasum "$scratch/e" | awk '{print $1}')"

  [ "$failures" -eq 0 ] || die "$failures CLI-link checks failed"
  log "CLI link checks passed"
  exit 0
fi

[ -n "$VERSION" ] || die "could not read the version from $VERSION_SOURCE"
log "Version $VERSION"

log "Building $CONFIGURATION..."
(cd "$HOST_DIR" && swift build -c "$CONFIGURATION") >/dev/null
BIN_DIR="$HOST_DIR/.build/$CONFIGURATION"
[ -x "$BIN_DIR/simulator-network-menubar" ] || die "menu bar binary missing"
[ -x "$BIN_DIR/simnap" ] || die "CLI binary missing"

log "Assembling $APP..."
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

# CFBundleExecutable must match this name exactly or launchd cannot start it.
cp "$BIN_DIR/simulator-network-menubar" "$APP/Contents/MacOS/SimNap"
# Bundled alongside so the app is self-contained and the CLI can be linked
# onto PATH from a known location.
#
# Deliberately NOT named "simnap": macOS filesystems are case-insensitive by
# default, so it would be the same file as the "SimNap" app executable above.
# One would overwrite the other and the symlink on PATH would resolve to the
# menu bar app. The name on PATH comes from the symlink, not from this file.
cp "$BIN_DIR/simnap" "$APP/Contents/MacOS/simnap-cli"

# Committed rather than generated here, so building does not depend on
# re-rendering it. Regenerate with: swift Scripts/make-icon.swift
ICON_SOURCE="$ROOT/Resources/AppIcon.icns"
[ -f "$ICON_SOURCE" ] || die "Resources/AppIcon.icns is missing"
cp "$ICON_SOURCE" "$APP/Contents/Resources/AppIcon.icns"
"$ROOT/Scripts/build-push-library.sh" "$APP/Contents/Resources" >/dev/null 2>&1 \
  || die "the push library does not build"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key><string>en</string>
    <key>CFBundleDisplayName</key><string>SimNap</string>
    <key>CFBundleExecutable</key><string>SimNap</string>
    <key>CFBundleIdentifier</key><string>com.simnap.menubar</string>
    <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundleName</key><string>SimNap</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleVersion</key><string>$VERSION</string>
    <key>LSMinimumSystemVersion</key><string>12.0</string>
    <!-- Menu bar accessory: no Dock icon, no window on launch. -->
    <key>LSUIElement</key><true/>
    <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

printf 'APPL????' > "$APP/Contents/PkgInfo"

# Ad-hoc signature. Unsigned bundles are refused outright on Apple silicon.
# Nested binaries are signed before the bundle; --deep is deprecated.
log "Signing (ad-hoc)..."
codesign --force --sign - --timestamp=none "$APP/Contents/MacOS/simnap-cli" >/dev/null 2>&1
codesign --force --sign - --timestamp=none "$APP/Contents/MacOS/SimNap" >/dev/null 2>&1
codesign --force --sign - --timestamp=none "$APP" >/dev/null 2>&1

# ---------------------------------------------------------------------------
# Validate the bundle rather than trusting that it assembled correctly.
# ---------------------------------------------------------------------------
log "Validating..."
plutil -lint "$APP/Contents/Info.plist" >/dev/null || die "Info.plist is malformed"

plist_value() { /usr/libexec/PlistBuddy -c "Print :$1" "$APP/Contents/Info.plist" 2>/dev/null; }
[ "$(plist_value CFBundleIdentifier)" = "com.simnap.menubar" ] || die "wrong CFBundleIdentifier"
[ "$(plist_value CFBundlePackageType)" = "APPL" ] || die "wrong CFBundlePackageType"
# Without LSUIElement the app takes a Dock icon and a menu bar of its own,
# which is wrong for a status-bar accessory.
[ "$(plist_value LSUIElement)" = "true" ] || die "LSUIElement is not set"

# Without a resolvable icon the app shows the generic placeholder in Finder
# and the Dock, which looks like a broken install.
[ "$(plist_value CFBundleIconFile)" = "AppIcon" ] || die "CFBundleIconFile is not set"
[ -f "$APP/Contents/Resources/AppIcon.icns" ] || die "AppIcon.icns is not in the bundle"

# The bundle, the CLI and the menu must all report the same version.
[ "$(plist_value CFBundleShortVersionString)" = "$VERSION" ] || die "bundle version does not match $VERSION_SOURCE"
[ "$("$APP/Contents/MacOS/simnap-cli" --version)" = "$VERSION" ] \
  || die "the CLI reports a different version from the bundle"

# Case-insensitively equal names inside Contents/MacOS silently collapse into
# one file on a default macOS volume.
if [ "$(ls "$APP/Contents/MacOS" | tr 'A-Z' 'a-z' | sort | uniq -d)" != "" ]; then
  die "two executables in Contents/MacOS differ only by case"
fi

EXECUTABLE_NAME=$(plist_value CFBundleExecutable)
[ -x "$APP/Contents/MacOS/$EXECUTABLE_NAME" ] \
  || die "CFBundleExecutable '$EXECUTABLE_NAME' does not exist in Contents/MacOS"

codesign --verify --strict "$APP" || die "signature does not verify"

# The decisive check: the bundled binary must actually run, with an empty
# environment, the way launchd starts a Finder-launched app.
env -i "$APP/Contents/MacOS/$EXECUTABLE_NAME" --self-check >/dev/null \
  || die "bundled executable failed its self-check under an empty environment"
env -i "$APP/Contents/MacOS/simnap-cli" devices >/dev/null \
  || die "bundled CLI could not reach simctl under an empty environment"

log "Bundle OK: $APP"

if [ -n "$INSTALL_DIR" ]; then
  DEST="$INSTALL_DIR/SimNap.app"
  log "Installing to $DEST..."
  # pkill only sends the signal. Replacing the bundle before the process has
  # actually gone leaves the old build running against a deleted bundle, and a
  # survivor keeps the single-instance lock so the new copy refuses to launch.
  WAS_RUNNING=0
  if pgrep -f "$DEST/Contents/MacOS/SimNap" >/dev/null 2>&1; then
    WAS_RUNNING=1
    log "Stopping the running copy..."
    pkill -f "$DEST/Contents/MacOS/SimNap" 2>/dev/null || true
    for _ in $(seq 1 20); do
      pgrep -f "$DEST/Contents/MacOS/SimNap" >/dev/null 2>&1 || break
      sleep 0.25
    done
    if pgrep -f "$DEST/Contents/MacOS/SimNap" >/dev/null 2>&1; then
      pkill -9 -f "$DEST/Contents/MacOS/SimNap" 2>/dev/null || true
      sleep 0.5
    fi
    pgrep -f "$DEST/Contents/MacOS/SimNap" >/dev/null 2>&1 \
      && die "the running copy would not exit; quit SimNap and re-run"
  fi

  rm -rf "$DEST"
  mkdir -p "$INSTALL_DIR"
  cp -R "$APP" "$DEST"
  log "Installed."

  # A dev instance from a checkout holds the same lock. Say so rather than
  # letting the relaunch fail for a reason that looks unrelated.
  if pgrep -f "simulator-network-menubar" >/dev/null 2>&1; then
    log "Another SimNap instance is running from a checkout; quit it to use this one."
  elif [ "$WAS_RUNNING" -eq 1 ]; then
    # It was running before, so put it back rather than leaving the menu bar
    # empty and the update looking like it did nothing.
    open -a "$DEST" && sleep 2
    if pgrep -f "$DEST/Contents/MacOS/SimNap" >/dev/null 2>&1; then
      log "Relaunched SimNap $VERSION"
    else
      log "Installed, but SimNap did not relaunch; open it from Spotlight."
    fi
  else
    log "Launch it from Spotlight or: open -a SimNap"
  fi

  # Actually put the CLI on PATH. Printing the command is not installing it.
  # Uses the first writable directory already on PATH, so this needs no sudo
  # and changes nothing about the user's shell configuration.
  CLI_TARGET="$DEST/Contents/MacOS/simnap-cli"
  CLI_LINK=""
  if [ -n "$CLI_DIR" ]; then
    [ -d "$CLI_DIR" ] && [ -w "$CLI_DIR" ] || die "--cli-dir $CLI_DIR is not a writable directory"
    CLI_LINK="$CLI_DIR/simnap"
  else
    IFS=':' read -r -a PATH_PARTS <<< "$PATH"
    for candidate in "${PATH_PARTS[@]}"; do
      [ -d "$candidate" ] && [ -w "$candidate" ] || continue
      CLI_LINK="$candidate/simnap"
      break
    done
  fi

  if [ -z "$CLI_LINK" ]; then
    log "No writable directory on PATH. Install the CLI with:"
    log "  sudo ln -sf \"$CLI_TARGET\" /usr/local/bin/simnap"
  elif link_cli "$CLI_TARGET" "$CLI_LINK"; then
    [ "$("$CLI_LINK" --version)" = "$VERSION" ] || die "the CLI installed at $CLI_LINK does not run"
    log "CLI installed: $CLI_LINK -> simnap $VERSION"
  else
    log "Not installing the CLI: $CLI_LINK already exists and is not ours."
    log "Remove it, or choose somewhere else with --cli-dir <dir>."
  fi
else
  log "Not installed. Re-run with --install (or --install-to <dir>)."
fi
