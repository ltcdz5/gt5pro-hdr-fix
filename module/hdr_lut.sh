#!/system/bin/sh
MODDIR=${0%/*}
STATE=/data/adb/hdrfix
CONF=/data/adb/hdrfix.conf
ENABLE=/sys/module/sidecar56/parameters/enable
LAND=/proc/sdehdrlut_land
PORT=/proc/sdehdrlut_port
LOG=$STATE/boot.log
umask 077
mkdir -p "$STATE" || exit 1
log() { echo "[$(date '+%m-%d %H:%M:%S')] $*" >> "$LOG" 2>/dev/null; }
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
kernel_release() { uname -r; }
kernel_module() {
  release=$(kernel_release)
  case "$release" in
    6.1.157-android14-11-o-gdb34703cc893|6.1.157-android14-11-o-gdb34703cc893-*)
      echo sidecar56.ko ;;
    6.1.141-android14-11-o-ltcdz5-v1.1-opt184|6.1.141-android14-11-o-ltcdz5-v1.1-opt184-*)
      echo sidecar56-opt184.ko ;;
    *) return 1 ;;
  esac
}
write_lut() {
  if [ ! -f "$1" ]; then log "LUT source is missing: $1"; return 1; fi
  if [ "$(wc -c < "$1")" -ne 39536 ]; then log "LUT source has an invalid size: $1 ($(wc -c < "$1") bytes)"; return 1; fi
  if ! cat "$1" > "$2"; then log "Failed to write LUT: $1 -> $2"; return 1; fi
  if ! same_lut "$1" "$2"; then log "LUT checksum mismatch: $1 -> $2"; return 1; fi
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
      release=$(kernel_release)
      if ! ko=$(kernel_module); then
        echo "Unsupported kernel: $release" >&2
        log "Unsupported kernel: $release"
        exit 1
      fi
      if [ ! -f "$MODDIR/$ko" ]; then
        echo "Kernel module is missing: $ko" >&2
        log "Kernel module is missing: $ko for kernel=$release"
        exit 1
      fi
      log "kernel=$release selected module=$ko"
      if ! error=$(insmod "$MODDIR/$ko" enable=0 2>&1); then
        echo "Failed to load $ko: $error" >&2
        log "Failed to load $ko: $error"
        exit 1
      fi
      if ! loaded; then
        log "sidecar56 was not registered after loading $ko"
        exit 1
      fi
      log "loaded module=$ko"
    fi
    if [ "$1" = prepare ]; then
      echo 0 > "$ENABLE" && write_lut "$MODDIR/ghdr_port.bin" "$PORT"
      exit $?
    fi
    src=$MODDIR/ghdr_lut.bin
    [ ! -f "$STATE/land_custom.bin" ] || src=$STATE/land_custom.bin
    if ! echo 0 > "$ENABLE"; then log "Failed to disable sidecar56 before writing LUTs"; exit 1; fi
    if ! write_lut "$src" "$LAND"; then log "Failed to write LUT: $src -> $LAND"; exit 1; fi
    if ! write_lut "$MODDIR/ghdr_port.bin" "$PORT"; then log "Failed to write LUT: $MODDIR/ghdr_port.bin -> $PORT"; exit 1; fi
    if ! echo 1 > "$ENABLE"; then log "Failed to enable sidecar56 after writing LUTs"; exit 1; fi
    log "LUTs applied and verified: $src, $MODDIR/ghdr_port.bin"
    [ "$1" != on ] || rm -f "$STATE/skip_sidecar"
    ;;
  *) echo 'usage: hdr_lut.sh on|off|status' >&2; exit 1 ;;
esac
