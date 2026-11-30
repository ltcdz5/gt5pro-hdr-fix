# hdr_patch.awk —— 给 display_brightness_app_list.xml 的 hdr_enhance_method 段打补丁
#   用法: awk -v EXTRA="pkg1 pkg2 ..." -v NEWF="19.0" -f hdr_patch.awk <原厂文件>
#   作用: 1) 补全缺失的 App 白名单  2) 替换 factor  3) 其他内容原样保留
BEGIN { n = split(EXTRA, A, " "); added = 0 }
/<hdr_enhance_method>/ { inblk = 1; print; next }
/<\/hdr_enhance_method>/ {
  if (inblk && !added) {
    for (i = 1; i <= n; i++) if (!(A[i] in seen)) print "        <app>" A[i] "</app>"
  }
  inblk = 0; print; next
}
inblk && /<app>/ {
  line = $0
  gsub(/^[ \t]*<app>/, "", line); gsub(/<\/app>.*$/, "", line)
  seen[line] = 1
}
inblk && /<factor>/ {
  if (!added) {
    for (i = 1; i <= n; i++) if (!(A[i] in seen)) print "        <app>" A[i] "</app>"
    added = 1
  }
  sub(/<factor>[0-9.]+<\/factor>/, "<factor>" NEWF "</factor>")
  print; next
}
{ print }
