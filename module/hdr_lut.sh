#!/system/bin/sh
MODDIR=${0%/*}
STATE=/data/adb/hdrfix
CONF=/data/adb/hdrfix.conf
ENABLE=/sys/module/sidecar56/parameters/enable
LAND=/proc/sdehdrlut_land
PORT=/proc/sdehdrlut_port
umask 077
mkdir -p "$STATE" || exit 1
# Serialize boot, manual commands and WebUI changes. flock is released on exit.
[ "${HDRFIX_LOCKED:-0}" = 1 ] || {
  if [ -x /data/adb/ksu/bin/busybox ]; then
    export HDRFIX_LOCKED=1
    exec /data/adb/ksu/bin/busybox flock "$STATE/control.lock" /system/bin/sh "$0" "$@" || exit 1
  else
    exec 9>"$STATE/control.lock" || exit 1
    flock -x 9 || exit 1
  fi
  export HDRFIX_LOCKED=1
}
loaded() { lsmod | grep -q '^sidecar56 '; }
write_lut() {
  [ -f "$1" ] && [ "$(wc -c < "$1")" -eq 39536 ] && cat "$1" > "$2" && same_lut "$1" "$2"
}
same_lut() {
  reference=$(sha256sum < "$1") && live=$(sha256sum < "$2") && [ "$reference" = "$live" ]
}
case "$1" in
  status)
    if loaded; then cat /proc/sdehdrstat; else echo 'sidecar56: unloaded'; fi
    ;;
  off)
    touch "$STATE/skip_sidecar" || exit 1
    if loaded; then echo 0 > "$ENABLE" && rmmod sidecar56 || exit 1; fi
    ;;
  on|boot|prepare)
    if [ "$1" = boot ] && [ -f "$STATE/skip_sidecar" ]; then exit 0; fi
    [ ! -f "$MODDIR/disable" ] && [ ! -f "$MODDIR/remove" ] || exit 1
    preset=$(sed -n 's/^preset=//p' "$CONF" 2>/dev/null | head -1)
    desired=$(sed -n 's/^enable=//p' "$CONF" 2>/dev/null | head -1)
    # Older WebUI versions could leave a stale stock label after applying a custom LUT.
    if [ "$preset" = stock ] && [ "$desired" = 1 ] && [ -f "$STATE/land_custom.bin" ]; then
      preset=custom
    fi
    if [ "$1" != prepare ] && { [ "$preset" = stock ] || { [ "$1" = boot ] && [ "$desired" = 0 ]; }; }; then
      if loaded; then echo 0 > "$ENABLE"; fi
      [ "$1" != on ] || rm -f "$STATE/skip_sidecar"
      exit 0
    fi
    if ! loaded; then
      case "$(uname -r)" in
        6.1.157-android14-11-o-gdb34703cc893) ko=sidecar56.ko ;;
        6.1.141-android14-11-o-ltcdz5-v1.1-opt184) ko=sidecar56-opt184.ko ;;
        *) echo "Unsupported kernel: $(uname -r)" >&2; exit 1 ;;
      esac
      insmod "$MODDIR/$ko" enable=0 || exit 1
    fi
    if [ "$1" = prepare ]; then
      echo 0 > "$ENABLE" && write_lut "$MODDIR/ghdr_port.bin" "$PORT"
      exit $?
    fi
    src=$MODDIR/ghdr_lut.bin
    [ ! -f "$STATE/land_custom.bin" ] || src=$STATE/land_custom.bin
    echo 0 > "$ENABLE" && write_lut "$src" "$LAND" &&
      write_lut "$MODDIR/ghdr_port.bin" "$PORT" && echo 1 > "$ENABLE" || exit 1
    [ "$1" != on ] || rm -f "$STATE/skip_sidecar"
    ;;
  *) echo 'usage: hdr_lut.sh on|off|status' >&2; exit 1 ;;
esac
