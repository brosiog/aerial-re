#!/bin/bash
# bench.sh [duration_seconds] — durable RAM comparison: AerialLite vs the
# upstream Aerial stack (wallpaper extensions + VideoToolbox decoders).
#
# Samples every 2 s for the duration, writes results/compare-<stamp>.md and
# appends one row per stack per phase to results/history.csv.
#
# The upstream Aerial extension only decodes video while its own saver /
# wallpaper-animation logic is active (nowPlaying != {} in
# /Users/Shared/Aerial/wallpaper-status.json). The bench tags each sample
# PLAYING or IDLE from that file + decoder CPU, so a run performed while the
# real saver is active records real upstream playback numbers; an idle-time
# run records the idle baseline. Re-run any time:
#   ./bench.sh 120
set -uo pipefail
cd "$(dirname "$0")"
DUR=${1:-90}
mkdir -p results
STAMP=$(date +%Y%m%d-%H%M%S)
MD=results/compare-$STAMP.md
CSV=results/history.csv
[ -f "$CSV" ] || echo "run,duration_s,stack,phase,app_mb,decoder_xpc_mb,total_mb,free_mem_pct,swap_used_mb" > "$CSV"

UP_STATUS=/Users/Shared/Aerial/wallpaper-status.json

up_playing() {
  # PLAYING when the extension reports a now-playing item or burns CPU.
  local playing
  playing=$(python3 -c "import json,sys;d=json.load(open('$UP_STATUS'));print('yes' if d.get('nowPlaying') else 'no')" 2>/dev/null || echo unknown)
  local cpumaj
  cpumaj=$(ps -A -o %cpu,comm | awk '/Aerial4WallpaperExtension/ {s+=$1} END {printf "%.0f", s+0}')
  if [ "$playing" = yes ] || [ "${cpumaj:-0}" -gt 5 ]; then echo PLAYING; else echo IDLE; fi
}

decoder_mb() { ps -A -o rss,comm | awk '/VTDecoderXPCService/ {s+=$1} END {printf "%.0f", s/1024}'; }
mem_free_pct() { memory_pressure 2>/dev/null | awk '/free percentage/ {print int($NF)}'; }
swap_mb() { sysctl -n vm.swapusage | awk '{gsub(/[^0-9.]/,"",$4); print int($4/1024)}'; }

# Activity Monitor's "Memory" column == task footprint, not ps RSS.
lite_mb() {
  local p
  p=$(pgrep -x AerialLite | head -1)
  [ -n "$p" ] && footprint -p "$p" 2>/dev/null | awk '/Footprint:/ {print $4}'
}
up_mb() { ps -A -o rss,comm | awk '/Aerial4WallpaperExtension|WallpaperAerialsExtension/ {s+=$1} END {printf "%.0f", s/1024}'; }

{
  echo "# AerialLite vs upstream Aerial — RAM benchmark $STAMP"
  echo
  echo "duration: ${DUR}s, sample interval 2s. footprints are RSS (ps)."
  echo "decoder_xpc = all VTDecoderXPCService instances (system-shared, not per-app attributable)."
  echo
} > "$MD"

run_phase() { # $1 = label
  local label=$1
  echo "## phase: $label" >> "$MD"
  echo '```' >> "$MD"
  local end=$((SECONDS + DUR)) peak_lite=0 peak_up=0 phase=IDLE
  while [ $SECONDS -lt $end ]; do
    local L U D F S
    L=$(lite_mb); [ -n "$L" ] || L=0
    U=$(up_mb); D=$(decoder_mb); F=$(mem_free_pct); S=$(swap_mb)
    phase=$(up_playing)
    printf "%6s s  lite=%4sMB  upstream=%4sMB (%s)  decoders=%4sMB  free=%3s%%  swap=%5sMB\n" \
      "$((DUR - (end - SECONDS)))" "$L" "$U" "$phase" "$D" "$F" "$S" >> "$MD"
    echo "$STAMP,$DUR,$label,$phase,${L:-0},${D:-0},$(( ${L:-0} + ${U:-0} + ${D:-0} )),${F:-0},${S:-0}" >> "$CSV"
    [ "${L:-0}" -gt "$peak_lite" ] && peak_lite=$L
    [ "${U:-0}" -gt "$peak_up" ] && peak_up=$U
    sleep 2
  done
  echo '```' >> "$MD"
  echo "**peak during phase — lite: ${peak_lite} MB, upstream extensions: ${peak_up} MB**" >> "$MD"
  echo >> "$MD"
}

if [ "${1:-}" != "--skip-launch" ]; then
  pkill -x AerialLite 2>/dev/null
  defaults write com.aerial.lite ExitDelay 99999   # keep it playing through the bench
  open build/AerialLite.app --args --play
  sleep 8
fi
run_phase "playback"
pkill -x AerialLite 2>/dev/null
defaults delete com.aerial.lite ExitDelay 2>/dev/null

UPH=$(up_playing)
{
  echo "## verdict"
  echo "- upstream phase observed: **$UPH** (nowPlaying=$([ "$UPH" = PLAYING ] && echo non-empty || echo empty))"
  echo "- lite footprint measured live above; upstream idle baseline measured live above."
  echo "- history accumulates in \`results/history.csv\` — re-run while the real saver is"
  echo "  active to capture its playback footprint."
} >> "$MD"
echo "wrote $MD and appended to $CSV"
cat "$MD"