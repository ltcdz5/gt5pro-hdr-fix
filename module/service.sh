#!/system/bin/sh
MODDIR=${0%/*}
STATE=/data/adb/hdrfix
umask 077
mkdir -p "$STATE" || exit 1
exec >>"$STATE/boot.log" 2>&1
[ ! -f "$STATE/skip_sidecar" ] || exit 0
attempt=0
while [ "$(getprop sys.boot_completed)" != 1 ]; do
  [ "$attempt" -lt 180 ] && [ ! -f "$STATE/skip_sidecar" ] || exit 0
  sleep 2
  attempt=$((attempt+1))
done
if [ -f "$STATE/.lut_applied" ]; then sleep 45; else sleep 90; fi
sh "$MODDIR/hdr_lut.sh" boot && touch "$STATE/.lut_applied"
