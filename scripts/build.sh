#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

export PATH="$HOME/.blood/bin:$PATH"
if ! command -v blood >/dev/null 2>&1; then
  echo "recor: 'blood' compiler not found in PATH ($HOME/.blood/bin)" >&2
  exit 1
fi

RELEASE_FLAGS="--opt 3 --lto full"
RUN_APP=0
INSTALL_APP=0
SKIP_TESTS=0

while [ $# -gt 0 ]; do
  case "$1" in
    --dev)        RELEASE_FLAGS="--dev"; shift ;;
    --run)        RUN_APP=1; shift ;;
    --install)    INSTALL_APP=1; shift ;;
    --skip-tests) SKIP_TESTS=1; shift ;;
    *)
      echo "usage: scripts/build.sh [--dev] [--skip-tests] [--install] [--run]" >&2
      exit 2
      ;;
  esac
done

mkdir -p "$ROOT/build"

if [ "$SKIP_TESTS" != "1" ]; then
  echo "==> Running Blood unit tests (recor + macui + tinyasr)..."
  blood test
  echo "==> Checking & linting Blood sources..."
  blood check
  blood lint
fi

STAGE_BIN="$ROOT/build/recor.stage"
echo "==> Building Recor native macOS binary ($RELEASE_FLAGS)..."
# shellcheck disable=SC2086
blood build recor.main $RELEASE_FLAGS -o "$STAGE_BIN"

APP="$ROOT/build/Recor.app"
TARGET_APP="$APP"
if [ "$INSTALL_APP" = "1" ]; then
  TARGET_APP="/Applications/Recor.app"
fi

if [ "$RUN_APP" = "1" ] || [ "$INSTALL_APP" = "1" ]; then
  # Quit the running app before its bundle is replaced: macOS can't find it afterwards. It quits the way
  # the menu does, so it finishes writing a recording and saves the open note.
  # The app itself, not a `recor` command: started by macOS, with its full path and nothing after it.
  running() { pgrep -xf '/.*/Recor\.app/Contents/MacOS/recor' >/dev/null; }
  if running; then
    # no answer is not a no
    STATUS="$("$STAGE_BIN" status --json 2>/dev/null || true)"
    if ! grep -q '"app_running": true' <<<"$STATUS" || ! grep -q '"recording": false' <<<"$STATUS"; then
      echo "recor: Recor is recording, or doesn't answer. Stop the recording or quit Recor, then build again." >&2
      exit 1
    fi
    osascript -e 'tell application id "dev.recor.app" to quit' >/dev/null 2>&1 || true
    for _ in $(seq 75); do running || break; sleep 0.2; done
    if running; then
      echo "recor: Recor didn't quit. Quit it from its menu, then build again." >&2
      exit 1
    fi
  fi
fi

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
mv -f "$STAGE_BIN" "$APP/Contents/MacOS/recor"
rm -f "$STAGE_BIN.publish.lock" "$APP/Contents/MacOS/recor.publish.lock"

if [ -f "$ROOT/assets/AppIcon.icns" ]; then
  cp "$ROOT/assets/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
fi

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>dev.recor.app</string>
  <key>CFBundleName</key><string>Recor</string>
  <key>CFBundleDisplayName</key><string>Recor</string>
  <key>CFBundleExecutable</key><string>recor</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>15.0</string>
  <!-- Let the menu bar app return large transcription buffers to macOS between jobs. -->
  <key>LSEnvironment</key>
  <dict>
    <key>MallocLargeCache</key><string>0</string>
  </dict>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSMicrophoneUsageDescription</key><string>Recor records your microphone locally to transcribe meetings on-device with TinyASR.</string>
  <key>NSScreenCaptureUsageDescription</key><string>Recor captures system audio locally during meetings so no bot joins your call.</string>
</dict>
</plist>
PLIST

plutil -lint -s "$APP/Contents/Info.plist"

# macOS ties the microphone and screen recording permissions to the signature, so sign with a lasting
# identity: RECOR_SIGN_ID, .signing-identity (gitignored), the first Apple Development / Developer ID
# certificate in the keychain, or ad hoc (-) as a last resort.
SIGN_ID="${RECOR_SIGN_ID:-$(cat "$ROOT/.signing-identity" 2>/dev/null | tr -d '[:space:]' || true)}"
if [ -z "$SIGN_ID" ]; then
  SIGN_ID="$(security find-identity -v -p codesigning 2>/dev/null | awk '/Apple Development:|Developer ID Application:/ { print $2; exit }' || true)"
fi
if [ -z "$SIGN_ID" ]; then
  SIGN_ID="-"
  echo "==> Warning: ad hoc signature. macOS forgets Recor's permissions at every build (set .signing-identity)" >&2
fi
codesign --force --deep --sign "$SIGN_ID" "$APP"

if [ "$INSTALL_APP" = "1" ]; then
  rm -rf "/Applications/Recor.app"
  # moved, not copied: with two of them macOS may open the wrong one
  mv "$APP" "/Applications/Recor.app"
  echo "==> Installed to /Applications/Recor.app"
fi

mkdir -p "$HOME/bin"
ln -sfn "$TARGET_APP/Contents/MacOS/recor" "$HOME/bin/recor"
echo "==> Built $TARGET_APP (CLI linked at $HOME/bin/recor)"

if [ "$RUN_APP" = "1" ]; then
  open "$TARGET_APP"
  echo "==> Launched $TARGET_APP"
fi
