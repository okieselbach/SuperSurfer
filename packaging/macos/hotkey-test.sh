#!/usr/bin/env bash
# End-to-end test for the hotkey for the copied link against a built
# SuperSurfer.app.
#
# It opens Calculator, puts a link into the clipboard, presses ⌃⌥⌘V with key
# events and checks that the picker opens at the pointer for that link while
# Calculator stays the app in front, that a second press while it is up
# brings no second picker, that Escape closes it, that the keys bring the
# picker after SuperSurfer's menu has closed when they were pressed while it
# was open, that an entry is chosen with ↑ and Return and that a letter goes
# to an entry, and that the keys open nothing once the hotkey is switched off
# in the menu and open the picker again when they are chosen anew. The pointer moves and menus come
# and go while it runs, and the clipboard is left with a link of the test's,
# so keep your hands off the Mac for the minute it takes.
#
# Needs what dock-click-test.sh needs: a Mac with a logged-in session in
# which this shell may use Accessibility, which is what it takes to press
# keys for somebody. SuperSurfer needs no permission for the hotkey. Without
# the permission the test says so and is skipped.
#
# The hotkey is a choice in the app's menu, and the app stores it. The test
# takes the stored choice away first, so that the keys are the ones the app
# comes with, and puts back what was stored when it is done. Everything else
# runs against a scratch HOME, as in smoke-test.sh.
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
APP="$(cd "${1:-dist/SuperSurfer.app}" && pwd)"
BIN="$APP/Contents/MacOS/SuperSurfer"

SCRATCH="$(mktemp -d)"
SUPPORT="$SCRATCH/Library/Application Support/SuperSurfer"
DRIVER="$SCRATCH/dock-click-test"
TRACE="$SCRATCH/trace.log"
PID=""

stop_app() {
  if [ -n "$PID" ]; then
    kill "$PID" 2>/dev/null || true
    wait "$PID" 2>/dev/null || true
    PID=""
  fi
}

STORED_CHOICE=""
RESTORE_CHOICE=no

restore_choice() {
  if [ "$RESTORE_CHOICE" = yes ]; then
    if [ -n "$STORED_CHOICE" ]; then
      defaults write dev.supersurfer.app hotkey "$STORED_CHOICE"
    else
      defaults delete dev.supersurfer.app hotkey 2>/dev/null || true
    fi
    RESTORE_CHOICE=no
  fi
}

cleanup() {
  stop_app
  restore_choice
  rm -rf "$SCRATCH"
}
trap cleanup EXIT

wait_for() {
  # wait_for <seconds> <command...>: poll until the command succeeds.
  local deadline=$(( $(date +%s) + $1 ))
  shift
  until "$@" >/dev/null 2>&1; do
    if [ "$(date +%s)" -ge "$deadline" ]; then
      return 1
    fi
    sleep 0.5
  done
}

app_is_running() {
  # app_is_running <bundle id>: whether Launch Services lists the app.
  local listing
  listing="$(lsappinfo list)"
  case "$listing" in
    *"bundleID=\"$1\""*) return 0 ;;
    *) return 1 ;;
  esac
}

if app_is_running dev.supersurfer.app; then
  # macOS would have the keys registered for two apps.
  echo "FAIL: SuperSurfer is running. Quit it first (menu → Quit SuperSurfer)." >&2
  exit 1
fi

echo "== driver, on macOS $(sw_vers -productVersion)"
swiftc "$HERE/dock-click-test.swift" -o "$DRIVER"
STATUS=0
"$DRIVER" preflight || STATUS=$?
if [ "$STATUS" -eq 77 ]; then
  echo "skipped: the hotkey cannot be tested in this session"
  exit 0
elif [ "$STATUS" -ne 0 ]; then
  exit "$STATUS"
fi

# Finishes first-run setup for the scratch HOME, so the app does not open the
# manual in a browser when it starts.
mkdir -p "$SUPPORT"
cat > "$SUPPORT/config.js" <<'CONFIG'
export default {
  defaultBrowser: "safari",
  handlers: [],
};
CONFIG
HOME="$SCRATCH" "$BIN" doctor >/dev/null

echo "== the hotkey for the copied link"
STORED_CHOICE="$(defaults read dev.supersurfer.app hotkey 2>/dev/null || true)"
RESTORE_CHOICE=yes
defaults delete dev.supersurfer.app hotkey 2>/dev/null || true
# --resident prints one line on stderr when the keys are registered, given
# back or pressed.
HOME="$SCRATCH" "$BIN" --resident 2>"$TRACE" &
PID=$!
if ! wait_for 30 app_is_running dev.supersurfer.app; then
  echo "FAIL: the app did not come up" >&2
  exit 1
fi
sleep 1

STATUS=0
SUPERSURFER_TRACE="$TRACE" "$DRIVER" hotkey || STATUS=$?
echo "stored: $(defaults read dev.supersurfer.app hotkey 2>/dev/null || echo nothing)"
stop_app
restore_choice
sed 's/^/trace: /' "$TRACE"
if [ "$STATUS" -ne 0 ]; then
  exit "$STATUS"
fi

echo "hotkey test passed"
