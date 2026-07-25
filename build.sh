#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")"

echo "→ Building (release)…"
# Run the build through a pipe so its non-zero exit status propagates
# even under set -e (pipefail is on). Then double-check explicitly so
# silent successes that leave a stale binary in place still abort.
if ! swift build -c release; then
  echo "✗ Release build FAILED — see errors above. Not packaging."
  exit 1
fi

APP="build/YTMusic.app"
BIN_SRC=".build/release/YTMusicMac"

# Sanity: the binary must be NEWER than every source file. Otherwise SPM
# kept a stale one and we'd ship a phantom build. Bail loudly.
if [ ! -f "$BIN_SRC" ]; then
  echo "✗ $BIN_SRC missing — build didn't produce a binary."
  exit 1
fi
NEWER_SRC=$(find Sources -type f -newer "$BIN_SRC" -print -quit)
if [ -n "$NEWER_SRC" ]; then
  echo "✗ Stale binary: $NEWER_SRC is newer than $BIN_SRC."
  echo "   This usually means the previous compile errored but SPM kept"
  echo "   the last good binary. Refusing to package."
  exit 1
fi

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

cp "$BIN_SRC" "$APP/Contents/MacOS/YTMusicMac"
cp Info.plist "$APP/Contents/Info.plist"

if [ ! -f build/AppIcon.icns ]; then
  echo "→ Generating icon…"
  bash scripts/build_icon.sh
fi
cp build/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

# Sign with a stable identity when one exists, ad-hoc otherwise.
#
# An ad-hoc signature's identity is derived from the binary's own hash, so every
# rebuild looks like a different app to macOS — and a Keychain item's ACL is bound
# to the identity that created it. That is why the Last.fm session key prompted
# for permission after every build, and why "Always Allow" never stuck.
#
# A self-signed code-signing certificate fixes it: the identity is the
# certificate, which doesn't change when the binary does. Create one with
#   security import scripts/ytmdev.p12 -k ~/Library/Keychains/login.keychain-db \
#     -P ytm -A -f pkcs12
# Without it the build still works exactly as before.
# No -v: a self-signed cert is NOT_TRUSTED (no chain), so it never appears in
# the valid-only list — but codesign uses it fine by name. The trust flag is
# what Gatekeeper checks for downloaded apps, not what a local build needs.
SIGN_ID="YTMusic Dev"
if security find-identity -p codesigning 2>/dev/null | grep -q "$SIGN_ID"; then
    codesign --force --deep --sign "$SIGN_ID" "$APP" >/dev/null 2>&1 \
        && echo "  signed as $SIGN_ID" \
        || codesign --force --deep --sign - "$APP" >/dev/null 2>&1 || true
else
    codesign --force --deep --sign - "$APP" >/dev/null 2>&1 || true
fi

echo "✓ Built $APP"
echo ""
echo "Run with:  open $APP"
echo "Or copy to /Applications:  cp -r $APP /Applications/"
