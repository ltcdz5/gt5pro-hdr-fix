#!/system/bin/sh
# GT5 Pro HDR Fix —— 开机脚本
# 1) 给设备自己的原厂配置打补丁（补全 App 白名单 + 改 factor），不整体替换
# 2) 加载 HDR 3D LUT
MODDIR=${0%/*}
LOG=/data/adb/hdrfix/boot.log
umask 077
mkdir -p /data/adb/hdrfix || exit 1
exec >>"$LOG" 2>&1
echo "=== $(date) hdrfix start ==="

SRC=/my_product/vendor/etc/display_brightness_app_list.xml
DST=/data/system/display_brightness_app_list.xml
FACTOR=19.0

# 额外 HDR 播放器白名单（原厂没有的会被补进去，已有的跳过）
EXTRA_APPS="com.coloros.video com.heytap.yoli com.tencent.qqlive tv.danmaku.bili com.google.android.youtube com.netflix.mediaclient com.amazon.avod.thirdpartyclient org.videolan.vlc com.qiyi.video com.qiyi.video.lite com.youku.phone com.hunantv.imgo.activity tv.danmaku.bilibiliHD com.cmcc.cmvideo com.cctv.yangshipin.app.androidp com.sohu.sohuvideo com.letv.android.client com.pplive.androidphone com.mxtech.videoplayer.ad org.xbmc.kodi com.plexapp.android com.ss.android.ugc.aweme com.ss.android.ugc.aweme.lite com.ss.android.ugc.livelite com.ss.android.article.video com.smile.gifmaker com.kuaishou.nebula com.tencent.weishi com.tencent.mm com.coloros.gallery3d com.coolapk.market"

# Keep the pre-existing /data override or patch the current firmware defaults.
STATE=/data/adb/hdrfix
BACKUP=$STATE/brightness.previous
OWNED=$STATE/brightness.applied
TMP=$(mktemp /data/system/.hdrfix-brightness.XXXXXX) || exit 1
trap 'rm -f "$TMP"' EXIT
legacy_override() {
  [ ! -f "$OWNED" ] || return 1
  cmp -s "$DST" "$MODDIR/display_brightness_app_list.xml" && return 0
  for base in "$SRC" "$STATE/app_list_orig.xml"; do
    [ -f "$base" ] || continue
    if awk -v EXTRA="$EXTRA_APPS" -v NEWF="$FACTOR" -f "$MODDIR/hdr_patch_legacy.awk" "$base" > "$TMP" && cmp -s "$TMP" "$DST"; then
      return 0
    fi
  done
  return 1
}
INPUT=$SRC
if [ -f "$DST" ]; then
  if [ -f "$OWNED" ] && cmp -s "$DST" "$OWNED"; then
    [ ! -f "$BACKUP" ] || INPUT=$BACKUP
  elif ! legacy_override; then
    cp -p "$DST" "$BACKUP" || exit 1
    INPUT=$BACKUP
  fi
else
  rm -f "$BACKUP"
fi
if [ -f "$INPUT" ] && awk -v EXTRA="$EXTRA_APPS" -v NEWF="$FACTOR" -f "$MODDIR/hdr_patch.awk" "$INPUT" > "$TMP" &&
   chown system:system "$TMP" && chmod 644 "$TMP" &&
   chcon u:object_r:system_data_file:s0 "$TMP" &&
   cp "$TMP" "$OWNED" && mv -f "$TMP" "$DST"; then
  echo "HDR brightness configuration applied"
else
  echo "HDR brightness configuration skipped or failed"
fi

# ---- 1.5 首次安装：把作者校准的增益写入 hdrfix.conf ----
if [ ! -f /data/adb/hdrfix.conf ] && [ -f "$MODDIR/preset_cal.conf" ]; then
  mkdir -p /data/adb
  cp -f "$MODDIR/preset_cal.conf" /data/adb/hdrfix.conf
  chmod 644 /data/adb/hdrfix.conf
  echo "  hdrfix.conf initialized from preset_cal.conf"
fi

# Start only an explicitly enabled diagnostic logger.
if [ "$(cat /data/adb/hdrfix/debug.sw 2>/dev/null)" = 1 ]; then
  sh "$MODDIR/debug.sh" start
fi
