#!/usr/bin/env bash
# Install the latest unlocked AltTab build.
#
#   curl -fsSL https://raw.githubusercontent.com/ihciah/alt-tab-macos-free/main/scripts/install.sh | bash
#
# No sudo: /Applications is writable by admin users and tccutil works on your own TCC database.
# If anything here asks you for a password, something is wrong — stop and read the script.
set -euo pipefail

REPO="${REPO:-ihciah/alt-tab-macos-free}"
EXPECTED_TEAM_ID="${EXPECTED_TEAM_ID:-7WWF5H56XP}"
APP="/Applications/AltTab.app"
BUNDLE_ID="com.lwouis.alt-tab-macos"
BACKUPS="$HOME/Library/Application Support/AltTab-backups"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

say() { printf '\033[1m==>\033[0m %s\n' "$1"; }
fail() { printf '\033[31merror:\033[0m %s\n' "$1" >&2; exit 1; }

[ "$(uname -s)" = "Darwin" ] || fail "macOS only"
[ "$(sw_vers -productVersion | cut -d. -f1)" -ge 12 ] || fail "needs macOS 12 or newer"
[ -w /Applications ] || fail "/Applications isn't writable by your user — you need an admin account"

say "Finding the latest release"
release="$TMP/release.json"
curl -fsSL "https://api.github.com/repos/$REPO/releases/latest" -o "$release"
tag=$(sed -n 's/.*"tag_name": *"\([^"]*\)".*/\1/p' "$release")
case "$tag" in
  v*-unlocked) version="${tag#v}"; version="${version%-unlocked}" ;;
  *) fail "unexpected release tag: ${tag:-unknown}" ;;
esac
[ -n "$version" ] || fail "release version is empty"

# Use only the exact asset associated with this tag; do not guess from the first ZIP listed.
url="https://github.com/$REPO/releases/download/$tag/AltTab-$version-unlocked.zip"
say "Downloading AltTab $version"
curl -fsSL "$url" -o "$TMP/AltTab.zip"
ditto -x -k "$TMP/AltTab.zip" "$TMP/extracted"
new="$TMP/extracted/AltTab.app"
[ -d "$new" ] || fail "the downloaded archive didn't contain AltTab.app"
[ "$(defaults read "$new/Contents/Info.plist" CFBundleIdentifier)" = "$BUNDLE_ID" ] \
  || fail "unexpected bundle identifier"
[ "$(defaults read "$new/Contents/Info.plist" CFBundleShortVersionString)" = "$version" ] \
  || fail "short version does not match the release tag"
[ "$(defaults read "$new/Contents/Info.plist" CFBundleVersion)" = "$version" ] \
  || fail "build version does not match the release tag"

codesign --verify --deep --strict "$new" || fail "downloaded app failed signature verification"
team=$(codesign -dvv "$new" 2>&1 | sed -n 's/^TeamIdentifier=//p')
[ "$team" = "$EXPECTED_TEAM_ID" ] || fail "unexpected Developer Team ID: ${team:-unknown}"
spctl --assess --type execute --verbose=4 "$new" || fail "downloaded app is not notarized by Apple"
new_req=$(codesign -d -r- "$new" 2>&1 | sed -n 's/^designated => //p')
say "Signed as: ${new_req:-unknown}"

old_req=""
if [ -d "$APP" ]; then
  old_req=$(codesign -d -r- "$APP" 2>&1 | sed -n 's/^designated => //p' || true)
  old_version=$(defaults read "$APP/Contents/Info.plist" CFBundleShortVersionString 2>/dev/null || echo unknown)
  mkdir -p "$BACKUPS"
  say "Backing up the installed AltTab $old_version"
  rm -rf "$BACKUPS/AltTab-$old_version.app"
  ditto "$APP" "$BACKUPS/AltTab-$old_version.app"
fi

osascript -e 'quit app "AltTab"' >/dev/null 2>&1 || true
sleep 2
pkill -f "$APP/Contents/MacOS/AltTab" 2>/dev/null || true

say "Installing to $APP"
rm -rf "$APP"
ditto "$new" "$APP"

# macOS binds a permission grant to the bundle ID *and* the code signature. Resetting when the
# signature is unchanged would needlessly throw away a working grant, so only do it when the
# identity actually differs — e.g. coming from upstream's Developer ID build or an older ad-hoc one.
if [ -n "$old_req" ] && [ "$old_req" != "$new_req" ]; then
  say "Signing identity changed — resetting permissions so the new grant can bind"
  tccutil reset Accessibility "$BUNDLE_ID" >/dev/null 2>&1 || true
  tccutil reset ScreenCapture "$BUNDLE_ID" >/dev/null 2>&1 || true
  needs_grant=1
elif [ -z "$old_req" ]; then
  needs_grant=1
else
  say "Same signing identity — your existing permissions carry over"
  needs_grant=0
fi

say "Launching AltTab $version"
open "$APP"

if [ "$needs_grant" = "1" ]; then
  cat <<'EOF'

One thing left, and AltTab can't switch windows until you do it:

  System Settings > Privacy & Security > Accessibility  →  enable AltTab
  (also Screen Recording, if you want window thumbnails instead of icons)

Opening that pane now.
EOF
  open "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
fi

say "Done. Backups of previous versions live in $BACKUPS"
