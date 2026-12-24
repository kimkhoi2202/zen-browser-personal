#!/bin/bash
# Runs desktop Zen with no window, on a throwaway profile, so the phone's sync writes can be
# checked against the real desktop code without going near anyone's own browser or account.
# Marionette listens on port 28530 for scripts/lib/desktop.py.
#
#   scripts/test-desktop.sh             start it (in the background)
#   scripts/test-desktop.sh --sign-in   open it in a window, once, to sign in by hand
#   scripts/test-desktop.sh --stop      stop it
#
# Mozilla's sign-in page refuses browsers under automation (it shows a CAPTCHA), so the one
# sign-in happens by hand in a normal window. The profile keeps the session afterwards.
#
# Uses an official Zen release (ZEN_APP, default "/Applications/Zen (Official).app") and a
# profile outside the repository (ZEN_TEST_PROFILE). Sign that profile in to a TEST Mozilla
# account only: everything the phone writes during tests lands in that account.
set -euo pipefail

APP="${ZEN_APP:-/Applications/Zen (Official).app}"
PROFILE="${ZEN_TEST_PROFILE:-$HOME/Developer/Zen-Mobile-Sync-Test/desktop-profile}"
PORT=28530

running() { pgrep -f -- "-profile $PROFILE" || true; }

if [ "${1:-}" = "--stop" ]; then
  for pid in $(running); do kill -TERM "$pid" 2>/dev/null || true; done
  exit 0
fi
if [ "${1:-}" = "--sign-in" ]; then
  [ -n "$(running)" ] && { echo "Stop the test desktop first: $0 --stop" >&2; exit 1; }
  mkdir -p "$PROFILE"
  echo "Sign in with the TEST account in the window that opens, then quit it (Cmd-Q)."
  "$APP/Contents/MacOS/zen" -no-remote -profile "$PROFILE" "about:preferences#sync" >/dev/null 2>&1
  exit 0
fi
if [ -n "$(running)" ]; then
  echo "The test desktop is already running."
  exit 0
fi

mkdir -p "$PROFILE"
cat > "$PROFILE/user.js" <<PREFS
user_pref("browser.shell.checkDefaultBrowser", false);
user_pref("browser.aboutwelcome.enabled", false);
user_pref("zen.welcome-screen.seen", true);
user_pref("datareporting.policy.dataSubmissionEnabled", false);
user_pref("marionette.port", $PORT);
user_pref("media.hardwaremediakeys.enabled", false);
user_pref("media.volume_scale", "0.0");
// Spaces sync, with unpinned tabs, as a Zen set up to sync its sidebar has it.
user_pref("services.sync.engine.spaces", true);
user_pref("zen.spaces-sync.normal-tabs", true);
user_pref("zen.spaces-sync.debug", true);
PREFS

MOZ_HEADLESS=1 MOZ_REMOTE_ALLOW_SYSTEM_ACCESS=1 nohup "$APP/Contents/MacOS/zen" -no-remote -profile "$PROFILE" --marionette -remote-allow-system-access \
  >"$PROFILE/../desktop.log" 2>&1 &
echo "Started the test desktop (marionette on $PORT)."
