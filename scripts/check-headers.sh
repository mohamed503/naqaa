#!/usr/bin/env bash
# يفحص قالب ترويسات الأمان. أي مخالفة = خروج برمز 1 (يفشل CI).
# الاستخدام: scripts/check-headers.sh [مسار القالب]
set -u
f="${1:-web/public/_headers.template}"
fail=0
err() { echo "::error::$1"; fail=1; }

[ -f "$f" ] || { echo "::error::الملف غير موجود: $f"; exit 1; }

csp=$(grep -E '^\s*Content-Security-Policy:' "$f" | head -1)
[ -n "$csp" ] || err "لا توجد ترويسة Content-Security-Policy"

need() { echo "$csp" | grep -qE "$1" || err "CSP ينقصها: $2"; }
need "default-src 'self'"            "default-src 'self'"
need "script-src 'self'"             "script-src 'self'"
need "object-src 'none'"             "object-src 'none'"
need "base-uri 'self'"               "base-uri 'self'"
need "form-action 'self'"            "form-action 'self'"
need "frame-ancestors 'none'"        "frame-ancestors 'none'"
need "upgrade-insecure-requests"     "upgrade-insecure-requests"
need "connect-src [^;]*__SUPABASE_URL__" "connect-src لعنوان Supabase"

# ممنوعات في script-src
script=$(echo "$csp" | grep -oE "script-src [^;]*" | head -1)
echo "$script" | grep -qE "unsafe-inline|unsafe-eval" && err "script-src يحوي unsafe-inline أو unsafe-eval"
echo "$script" | grep -qE "(^| )\*( |$)|https:( |$)|http:( |$)|data:" && err "script-src يحوي مصدرًا عامًا (* أو https: أو data:)"
# default-src لا يجوز أن يكون عامًا
echo "$csp" | grep -oE "default-src [^;]*" | grep -qE "(^| )\*( |$)" && err "default-src عام (*)"

for h in "Strict-Transport-Security:" "X-Content-Type-Options: nosniff" "Referrer-Policy:" "Permissions-Policy:"; do
  grep -qE "^\s*$h" "$f" || err "ترويسة ناقصة: $h"
done

if [ "$fail" -eq 0 ]; then echo "ترويسات الأمان سليمة: $f"; fi
exit "$fail"
