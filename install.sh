#!/bin/zsh
# SmartNotch installer: builds from source, installs the app, and adds the `smartnotch` command.
#
#   ./install.sh                  build + install + launch
#   ./install.sh --with-run-alias also install `run smartnotch` (only if no other `run` exists)
#   ./install.sh --no-launch      don't open the app afterwards
set -e
REPO="${0:A:h}"
BUILD_DIR="$REPO/.build"
BIN_DIR="$HOME/.local/bin"
WITH_RUN=0; LAUNCH=1
for arg in "$@"; do
  case $arg in
    --with-run-alias) WITH_RUN=1 ;;
    --no-launch) LAUNCH=0 ;;
    -h|--help) sed -n '2,8p' "$0"; exit 0 ;;
  esac
done

bold() { print -P "%B$1%b"; }
fail() { print -P "%F{red}✗%f $1"; exit 1; }
ok()   { print -P "%F{green}✓%f $1"; }

bold "SmartNotch installer"

# 1. Requirements
[[ "$(uname)" == "Darwin" ]] || fail "SmartNotch only runs on macOS."
major=$(sw_vers -productVersion | cut -d. -f1)
(( major >= 14 )) || fail "macOS 14 Sonoma or newer is required (you have $(sw_vers -productVersion))."
xcodebuild -version >/dev/null 2>&1 || fail "Xcode is required to build SmartNotch. Install it from the App Store, open it once, then run: sudo xcode-select -s /Applications/Xcode.app"
ok "macOS $(sw_vers -productVersion), $(xcodebuild -version | head -1)"

# 2. Build
print "Building (Release)… this takes a minute the first time."
if ! xcodebuild -project "$REPO/SmartNotch.xcodeproj" -scheme SmartNotch -configuration Release \
      -derivedDataPath "$BUILD_DIR" build >"$BUILD_DIR.log" 2>&1; then
  tail -20 "$BUILD_DIR.log"; fail "Build failed — full log at $BUILD_DIR.log"
fi
BUILT="$BUILD_DIR/Build/Products/Release/SmartNotch.app"
ok "Built"

# 3. Install the app (/Applications if writable, else ~/Applications)
DEST_DIR=/Applications
[[ -w "$DEST_DIR" ]] || { DEST_DIR="$HOME/Applications"; mkdir -p "$DEST_DIR"; }
pkill -x SmartNotch 2>/dev/null || true
rm -rf "$DEST_DIR/SmartNotch.app"
cp -R "$BUILT" "$DEST_DIR/"
# A fixed local identity (scripts/make-signing-cert.sh) keeps the signature stable across
# rebuilds, so macOS remembers privacy grants; without one, fall back to ad-hoc signing.
SIGN_ID="SmartNotch Local Signing"
if security find-certificate -c "$SIGN_ID" >/dev/null 2>&1 &&
   codesign --force --deep -s "$SIGN_ID" "$DEST_DIR/SmartNotch.app" >/dev/null 2>&1; then
  ok "Installed $DEST_DIR/SmartNotch.app (signed with \"$SIGN_ID\")"
else
  codesign --force --deep -s - "$DEST_DIR/SmartNotch.app" >/dev/null 2>&1 || true
  ok "Installed $DEST_DIR/SmartNotch.app"
  print "  Tip: run scripts/make-signing-cert.sh once so macOS stops re-asking for permissions after each rebuild."
fi

# 4. Command-line launcher
mkdir -p "$BIN_DIR"
sed -e "s|__SMARTNOTCH_REPO__|$REPO|" -e "s|__SMARTNOTCH_APP__|$DEST_DIR/SmartNotch.app|" \
  "$REPO/scripts/smartnotch" > "$BIN_DIR/smartnotch"
chmod +x "$BIN_DIR/smartnotch"
ok "Installed the 'smartnotch' command → $BIN_DIR/smartnotch"

if (( WITH_RUN )); then
  existing=$(command -v run 2>/dev/null || true)
  if [[ -n "$existing" && "$existing" != "$BIN_DIR/run" ]]; then
    print "  Skipped 'run' alias: a 'run' command already exists at $existing"
  else
    cp "$REPO/scripts/run" "$BIN_DIR/run"; chmod +x "$BIN_DIR/run"
    ok "Installed 'run smartnotch'"
  fi
fi

if [[ ":$PATH:" != *":$BIN_DIR:"* ]]; then
  print -P "%F{yellow}!%f $BIN_DIR is not on your PATH. Add it with:"
  print "    echo 'export PATH=\"\$HOME/.local/bin:\$PATH\"' >> ~/.zshrc && source ~/.zshrc"
fi

# 5. Launch
if (( LAUNCH )); then
  open "$DEST_DIR/SmartNotch.app"
  ok "SmartNotch is running — look at your notch, and for the capsule icon in the menu bar."
fi
