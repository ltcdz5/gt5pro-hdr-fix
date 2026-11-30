#!/system/bin/sh
MODDIR=${0%/*}
STATE=/data/adb/hdrfix
DST=/data/system/display_brightness_app_list.xml
sh "$MODDIR/debug.sh" stop
if [ -f "$STATE/brightness.applied" ] && cmp -s "$DST" "$STATE/brightness.applied"; then
  if [ -f "$STATE/brightness.previous" ]; then
    tmp=$(mktemp /data/system/.hdrfix-restore.XXXXXX) || exit 1
    trap 'rm -f "$tmp"' EXIT
    cp -p "$STATE/brightness.previous" "$tmp" &&
      chcon u:object_r:system_data_file:s0 "$tmp" && mv -f "$tmp" "$DST" || exit 1
  else
    rm -f "$DST" || exit 1
  fi
fi
rm -f "$STATE/brightness.applied" "$STATE/brightness.previous"
