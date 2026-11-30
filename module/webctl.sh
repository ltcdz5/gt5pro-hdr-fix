#!/system/bin/sh
MODDIR=${0%/*}
CONF=/data/adb/hdrfix.conf
DIR=/data/adb/hdrfix
CUSTOM=$DIR/land_custom.bin
PROC=/proc/sdehdrlut_land
ENABLE=/sys/module/sidecar56/parameters/enable
KEYS='rlo glo blo rmid gmid bmid rhi ghi bhi'
umask 077
mkdir -p "$DIR" || exit 1
case "$1" in
  json|apply|enable|saveuser|loaduser|reset)
    if [ "${HDRFIX_LOCKED:-0}" != 1 ]; then
      if [ -x /data/adb/ksu/bin/busybox ]; then
        export HDRFIX_LOCKED=1
        exec /data/adb/ksu/bin/busybox flock "$DIR/control.lock" /system/bin/sh "$0" "$@" || exit 1
      else
        exec 9>"$DIR/control.lock" || exit 1
        flock -x 9 || exit 1
      fi
      export HDRFIX_LOCKED=1
    fi
    ;;
esac
same_lut() {
  reference=$(sha256sum < "$1") && live=$(sha256sum < "$2") && [ "$reference" = "$live" ]
}
getk() { sed -n "s/^$1=//p" "$2" 2>/dev/null | head -1; }
valid_gain() { printf '%s\n' "$1" | grep -Eq '^(0\.[6-9][0-9]|1\.[0-7][0-9]|1\.80)$'; }
fail() { echo "$*" >&2; exit 1; }
work=
trap '[ -z "$work" ] || rm -f "$work"/lut "$work"/conf; [ -z "$work" ] || rmdir "$work"' EXIT
stage() { work=$(mktemp -d "$DIR/apply.XXXXXX") || exit 1; }
apply_preset() {
  choice=$1; lut=$2
  if [ "$choice" = stock ]; then
    if [ -e "$ENABLE" ]; then echo 0 > "$ENABLE" || fail '无法停用 LUT'; fi
    mv -f "$work/conf" "$CONF" && rm -f "$CUSTOM" || exit 1
    return
  fi
  [ ! -f "$DIR/skip_sidecar" ] || fail 'LUT 已手动关闭，请先运行 hdr_lut.sh on'
  [ -f "$lut" ] && [ "$(wc -c < "$lut")" -eq 39536 ] || fail 'LUT 文件无效'
  if [ ! -e "$PROC" ]; then sh "$MODDIR/hdr_lut.sh" prepare || fail 'LUT 未加载'; fi
  cat "$lut" > "$PROC" && same_lut "$lut" "$PROC" || fail 'LUT 写入失败'
  if [ "$lut" = "$work/lut" ] || [ "$lut" = "$DIR/user_preset.bin" ]; then
    cp "$lut" "$work/lut.persist" && mv -f "$work/lut.persist" "$CUSTOM" || { rm -f "$work/lut.persist"; exit 1; }
  else
    rm -f "$CUSTOM" || exit 1
  fi
  mv -f "$work/conf" "$CONF" && echo 1 > "$ENABLE" || exit 1
}
case "$1" in
  json)
    preset=$(getk preset "$CONF")
    if [ "$preset" = stock ] && [ "$(getk enable "$CONF")" = 1 ] && [ -f "$CUSTOM" ]; then preset=custom; fi
    case "$preset" in stock|user|cal|custom) ;; *) preset=cal;; esac
    printf '{'
    for key in $KEYS; do
      v=$(getk "$key" "$CONF")
      valid_gain "$v" || v=$(getk "$key" "$MODDIR/preset_cal.conf")
      valid_gain "$v" || v=1.00
      printf '"%s":"%s",' "$key" "$v"
    done
    en=0; [ "$(cat "$ENABLE" 2>/dev/null)" != 1 ] || en=1
    stats=$(cat /proc/sdehdrstat 2>/dev/null | tr -cd 'a-zA-Z0-9= x-')
    user=0; [ ! -f "$DIR/user_preset.conf" ] || user=1
    custom=0; [ ! -f "$CUSTOM" ] || custom=1
    printf '"enable":"%s","custom":"%s","preset":"%s","hasuser":"%s","stats":"%s"}\n' "$en" "$custom" "$preset" "$user" "$stats"
    ;;
  apply)
    [ "$#" -eq 11 ] || fail '参数数量错误'
    [ "${#2}" -eq 52716 ] || fail 'LUT 长度错误'
    stage
    printf '%s' "$2" | base64 -d > "$work/lut" || fail 'LUT 解码失败'
    shift 2
    for key in $KEYS; do
      valid_gain "$1" || fail '增益超出范围'
      printf '%s=%s\n' "$key" "$1"
      shift
    done > "$work/conf"
    printf 'preset=custom\nenable=1\n' >> "$work/conf"
    apply_preset custom "$work/lut"
    ;;
  enable)
    case "$2" in 0|1) ;; *) exit 1;; esac
    if [ "$2" = 1 ]; then
      [ "$(getk preset "$CONF")" != stock ] || fail '请先选择校准预设'
      sh "$MODDIR/hdr_lut.sh" on
    else
      [ ! -e "$ENABLE" ] || echo 0 > "$ENABLE" || exit 1
    fi
    ;;
  saveuser)
    stage
    if [ -f "$CONF" ]; then src=$CONF; else src=$MODDIR/preset_cal.conf; fi
    cp "$src" "$work/conf" || exit 1
    if [ -f "$CUSTOM" ]; then
      cp "$CUSTOM" "$work/lut" && mv -f "$work/lut" "$DIR/user_preset.bin" || exit 1
    else
      rm -f "$DIR/user_preset.bin" || exit 1
    fi
    mv -f "$work/conf" "$DIR/user_preset.conf"
    ;;
  loaduser|reset)
    stage
    if [ "$1" = loaduser ]; then
      src=$DIR/user_preset.conf
      [ -f "$src" ] || fail '还没有保存过预设'
      choice=user
      lut=$MODDIR/ghdr_lut.bin
      if [ -f "$DIR/user_preset.bin" ]; then lut=$DIR/user_preset.bin
      elif [ "$(getk preset "$src")" = stock ]; then choice=stock; fi
    else
      choice=${2:-cal}; src=$MODDIR/preset_cal.conf; lut=$MODDIR/ghdr_lut.bin
      case "$choice" in cal|stock) ;; *) exit 1;; esac
    fi
    for key in $KEYS; do
      v=1.00
      if [ "$choice" != stock ]; then v=$(getk "$key" "$src"); valid_gain "$v" || v=1.00; fi
      printf '%s=%s\n' "$key" "$v"
    done > "$work/conf"
    en=1; [ "$choice" != stock ] || en=0
    printf 'preset=%s\nenable=%s\n' "$choice" "$en" >> "$work/conf"
    apply_preset "$choice" "$lut"
    ;;
  debug)
    # debug [行数] —— 输出调试日志（默认最近 200 行）
    N="${2:-200}"
    if [ -f /data/adb/hdrfix/debug.log ]; then
      tail -n "$N" /data/adb/hdrfix/debug.log 2>/dev/null
    else
      echo "(无日志)"
    fi
    ;;
  debugctl)
    # debugctl start|stop|status|clear
    sh "$MODDIR/debug.sh" "$2" 2>&1
    ;;
  stats) cat /proc/sdehdrstat ;;
  *) echo 'usage: webctl.sh json|apply|enable|reset|saveuser|loaduser|debug|debugctl|stats' >&2; exit 1 ;;
esac
