#!/usr/bin/env bash
set -euo pipefail

echo "=== date ==="
date

echo "=== UU processes ==="
ps ax -o pid=,ppid=,stat=,%cpu=,%mem=,command= | grep -E '/UURemote|UUBooth|UUClient' | grep -v grep || true

echo "=== UU established TCP ==="
for pid in $(pgrep -f '/Applications/UURemote.app' || true); do
  echo "--- pid $pid ---"
  lsof -nP -iTCP -sTCP:ESTABLISHED -a -p "$pid" 2>/dev/null || true
done

echo "=== UU listening TCP ==="
for pid in $(pgrep -f '/Applications/UURemote.app' || true); do
  echo "--- pid $pid ---"
  lsof -nP -iTCP -sTCP:LISTEN -a -p "$pid" 2>/dev/null || true
done

echo "=== UU files under tmp/cache/log names ==="
for pid in $(pgrep -f '/Applications/UURemote.app' || true); do
  echo "--- pid $pid ---"
  lsof -nP -a -p "$pid" 2>/dev/null | grep -Ei 'socket|screen|capture|session|remote|rtc|webrtc|video|audio|tmp|log' || true
done

echo "=== ScreenGuardian input source ==="
/tmp/verify_ddc_input list 2>/dev/null || true
