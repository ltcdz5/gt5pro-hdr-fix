#!/system/bin/sh
# hdrfix 调试日志 —— 分级轮询，开销最小化
#   每 3 秒   : 背光(10ms) + HDR状态(29ms)         ← 核心信号，便宜
#   每 30 秒  : 电量 + 应用 + settings×3(~220ms)   ← 上下文，懒查
#   backlight 变化时 : dumpsys 取 nits(72ms)        ← 只在需要时
# 用法: debug.sh start|stop|status|dump [行数]|clear
LOG=/data/adb/hdrfix/debug.log
PIDF=/data/adb/hdrfix/debug.pid
SW=/data/adb/hdrfix/debug.sw    # 持久开关：0=开机不自启
MAXL=2000
MODDIR=${0%/*}
TICK=3          # 基础间隔（秒）
SLOW=10         # 每多少 tick 刷新一次慢字段

running() {
  [ -f "$PIDF" ] || return 1
  P=$(cat "$PIDF" 2>/dev/null)
  [ -n "$P" ] || return 1
  grep -q "debug.sh" "/proc/$P/cmdline" 2>/dev/null
}

case "$1" in
  start)
    umask 077
    mkdir -p /data/adb/hdrfix || exit 1
    echo 1 > "$SW"
    if running; then echo "already running pid=$(cat "$PIDF")"; exit 0; fi
    rm -f "$PIDF"
    nohup sh "$0" _loop </dev/null >/dev/null 2>&1 9>&- &
    echo $! > "$PIDF"
    echo "started pid=$(cat "$PIDF")"
    ;;
  stop)
    echo 0 > "$SW"
    if running; then kill "$(cat "$PIDF")" 2>/dev/null; fi
    rm -f "$PIDF"; echo "stopped"
    ;;
  status)
    SWV=$(cat "$SW" 2>/dev/null); [ -n "$SWV" ] || SWV=0
    if running; then
      echo "running pid=$(cat "$PIDF") sw=$SWV lines=$(wc -l < "$LOG" 2>/dev/null) size=$(wc -c < "$LOG" 2>/dev/null)B"
    else echo "stopped sw=$SWV"; fi
    ;;
  dump)
    N="${2:-0}"
    if [ "$N" -gt 0 ] 2>/dev/null; then tail -n "$N" "$LOG" 2>/dev/null || echo "(无日志)"
    else cat "$LOG" 2>/dev/null || echo "(无日志)"; fi
    ;;
  clear) : > "$LOG"; echo "cleared" ;;
  _loop)
    {
      echo ""
      echo "# ===== 新会话 $(date '+%Y-%m-%d %H:%M:%S') ====="
      echo "# 设备: $(getprop ro.product.model)  $(getprop ro.build.display.id)"
      echo "# 内核: $(uname -r)"
      echo "# 模块: $(grep '^version=' "$MODDIR/module.prop" 2>/dev/null)"
      echo "# 配置: factor=$(awk '/<hdr_enhance_method>/,/<\/hdr_enhance_method>/' /data/system/display_brightness_app_list.xml 2>/dev/null | grep -oE '<factor>[0-9.]+' | head -1 | cut -d'>' -f2) apps=$(awk '/<hdr_enhance_method>/,/<\/hdr_enhance_method>/' /data/system/display_brightness_app_list.xml 2>/dev/null | grep -c '<app>')"
      echo "# LUT: sidecar=$(lsmod 2>/dev/null | grep -c sidecar) $(cat /proc/sdehdrstat 2>/dev/null)"
      echo "# 字段: 时间 | 应用 | hdr | 背光 | 面板nit | 电量 | 亮度设定 | 亮度模式 | 省电"
      echo "#-------"
    } >> "$LOG"

    PREV=""          # 上一次完整状态（用于判断变化）
    PREV_BL=""       # 上一次背光（用于判断是否需要查 nits）
    BAT="" ; AP="" ; SET="" ; MODE="" ; LP="" ; DN=""
    HB=0 ; N=0

    while true; do
      # ---- 便宜字段：每次都读 ----
      BL=$(cat /sys/class/backlight/panel0-backlight/brightness 2>/dev/null)
      ST=$(service call SurfaceFlinger 21012 2>/dev/null | sed -n 's/.*Parcel([[:blank:]]*\([0-9a-f]\{8\}\).*/\1/p')

      # ---- 慢字段：每 SLOW 个 tick 刷新一次 ----
      if [ $((N % SLOW)) -eq 0 ]; then
        BAT=$(cat /sys/class/power_supply/battery/capacity 2>/dev/null)
        AP=$(dumpsys activity activities 2>/dev/null | awk '/topResumedActivity/ && match($0, /(tv|com)\.[a-z0-9.]+/) {print substr($0, RSTART, RLENGTH); exit}')
        SET=$(settings get system screen_brightness 2>/dev/null)
        MODE=$(settings get system screen_brightness_mode 2>/dev/null)
        LP=$(settings get global low_power 2>/dev/null)
      fi

      # ---- nits：只在背光变化时查（72ms，贵）----
      if [ "$BL" != "$PREV_BL" ]; then
        DN=$(dumpsys SurfaceFlinger 2>/dev/null | awk 'match($0, /displayBrightnessNits=[0-9.]*/) {value=substr($0, RSTART, RLENGTH); sub(/^[^=]*=/, "", value); print value; exit}')
        PREV_BL="$BL"
      fi

      CUR="$AP|$ST|$BL|$DN|$BAT|$SET|$MODE|$LP"
      if [ "$CUR" != "$PREV" ]; then
        echo "$(date +%H:%M:%S) | $AP | hdr=$ST | bl=$BL | nits=$DN | bat=$BAT | set=$SET mode=$MODE lp=$LP" >> "$LOG"
        PREV="$CUR"; HB=0
      else
        HB=$((HB+1))
        # 每 SLOW*2 个 tick（约 60 秒）心跳一次
        if [ "$HB" -ge $((SLOW*2)) ]; then
          echo "$(date +%H:%M:%S) | (心跳) | bat=$BAT" >> "$LOG"
          HB=0
        fi
      fi

      # 截断
      if [ "$N" -eq 0 ] || [ $((N % 50)) -eq 0 ]; then
        L=$(wc -l < "$LOG" 2>/dev/null)
        if [ "$L" -gt "$MAXL" ]; then
          tail -n $((MAXL-40)) "$LOG" > "$LOG.tmp" 2>/dev/null && mv -f "$LOG.tmp" "$LOG"
        fi
      fi

      N=$((N+1))
      sleep $TICK
    done
    ;;
  *) echo "用法: debug.sh start|stop|status|dump [行数]|clear" ;;
esac
