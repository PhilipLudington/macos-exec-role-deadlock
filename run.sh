#!/bin/bash
# run.sh --check       20 s of full-screen switching with no launches of its own, then prints the
#                      role changes macOS made. Other apps that launch programs are still at risk,
#                      so close them (and every busy terminal session) first.
# run.sh --freeze-ok   the real test, up to 10 minutes. CAN FREEZE THE WHOLE MAC and force a restart.
#                      Save everything and close every other app first.
# Settings for the real test: WORKERS=16 DURATION=600 INTERVAL=3
set -euo pipefail
cd "$(dirname "$0")"
log="$HOME/Library/Logs/ExecRoleDeadlock.log"
case "${1:-}" in
  --check) workers=0 duration=20 interval=3 ;;
  --freeze-ok) workers="${WORKERS:-16}" duration="${DURATION:-600}" interval="${INTERVAL:-3}" ;;
  *) sed -n '2,7p' "$0"; exit 64 ;;
esac
[ -d build/FullScreenGame.app ] || ./build.sh
rm -f "$log.stuck"
since=$(date '+%Y-%m-%d %H:%M:%S')
open -n build/ExecLauncher.app --args -workers "$workers" -seconds "$((duration + 5))"
sleep 1
open -n build/FullScreenGame.app --args -workers 0 -seconds "$duration" -interval "$interval"
echo "log: $log"
if [ "$1" = --check ]; then
  sleep $((duration + 8))
  echo "Role changes of ExecLauncher (the test needs 'Background' here):"
  /usr/bin/log show --start "$since" --style compact \
    --predicate 'process == "runningboardd" AND eventMessage CONTAINS "ExecLauncher" AND eventMessage CONTAINS "Set darwin role"' |
    grep -oE '^[0-9: .-]{23}|to: .*' | paste - - || echo "none found"
fi
