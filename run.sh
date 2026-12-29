#!/bin/bash
# Run this in Terminal, with nothing else open.
# run.sh --check       20 s of full-screen switching without the launcher, then prints whether
#                      macOS set this terminal app's role to Background.
# run.sh --freeze-ok   the real test, 10 minutes. CAN FREEZE THE WHOLE MAC and force a restart.
#                      Save everything and close every other app first.
# Settings for the real test: WORKERS=8 IDLE=300 DURATION=600 INTERVAL=3
set -euo pipefail
cd "$(dirname "$0")"
log="$HOME/Library/Logs/ExecRoleDeadlock.log"
game() { open -n build/FullScreenGame.app --args -seconds "$1" -interval "$2"; }
case "${1:-}" in
  --check|--freeze-ok) [ -d build/FullScreenGame.app ] && [ -x build/spinner ] || ./build.sh; rm -f "$log.stuck" ;;
  *) sed -n '2,7p' "$0"; exit 64 ;;
esac
if [ "$1" = --check ]; then
  me="${__CFBundleIdentifier:-com.apple.Terminal}"
  since=$(date '+%Y-%m-%d %H:%M:%S')
  game 20 3
  sleep 25
  echo "Role changes of $me (the test needs 'Background' here):"
  /usr/bin/log show --start "$since" --style compact \
    --predicate "process == \"runningboardd\" AND eventMessage CONTAINS \"$me\" AND eventMessage CONTAINS \"Set darwin role\"" |
    grep -oE '^[0-9: .-]{23}|to: .*' | paste - - || echo "none found"
else
  game "${DURATION:-600}" "${INTERVAL:-3}"
  echo "log: $log"
  "$PWD/build/spinner" run "$PWD/build/counters" "${WORKERS:-8}" "${DURATION:-600}" "${IDLE:-300}"
fi
