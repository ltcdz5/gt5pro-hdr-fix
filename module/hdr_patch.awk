# Patch the factory layout and fail closed if its HDR section changed.
BEGIN { n = split(EXTRA, apps, " ") }
/^[[:space:]]*<hdr_enhance_method>[[:space:]]*$/ { sections++; inside=1; print; next }
/^[[:space:]]*<\/hdr_enhance_method>[[:space:]]*$/ {
  if (inside) {
    for (i=1; i<=n; i++) if (!(apps[i] in seen)) print "        <app>" apps[i] "</app>"
    closed++
  }
  inside=0
  print
  next
}
inside && /<app>/ {
  app=$0
  sub(/^.*<app>[[:space:]]*/, "", app)
  sub(/[[:space:]]*<\/app>.*$/, "", app)
  seen[app]=1
}
inside && /<factor>/ {
  factors += sub(/<factor>[0-9]+(\.[0-9]+)?<\/factor>/, "<factor>" NEWF "</factor>")
}
{ print }
END { if (sections!=1 || closed!=1 || factors!=1) exit 1 }
