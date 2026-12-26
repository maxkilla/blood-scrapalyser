#!/bin/sh
# End-to-end check of the scrapalyser binary against a local test site.
# Run from the repository root: sh apps/scrapalyser/testdata/integration.sh
set -eu
here=$(cd "$(dirname "$0")" && pwd)
bin=${SCRAPALYSER_BIN:-/tmp/scrapalyser}
blood build scrapapp.main -o "$bin"
python3 -I "$here/site_server.py" & s1=$!
python3 -I "$here/site_server.py" gz & s2=$!
trap 'kill $s1 $s2 2>/dev/null || true' EXIT
sleep 1
fail() { echo "FAIL: $1"; exit 1; }
base=http://127.0.0.1:8765

out=$("$bin" "$base/old" --allow-private-network)
echo "$out" | grep -qx "Status: 200" || fail "redirect followed"
echo "$out" | grep -qx "Technology: Next.js" || fail "technology"
echo "$out" | grep -qx "API endpoints: https://api.shop.test/v1/items" || fail "api"
echo "$out" | grep -qx "robots.txt: allowed (crawl-delay: 2.0)" || fail "robots"
echo "$out" | grep -qx "Sitemap: $base/sitemap-products.xml (1 valid, 2 declared in robots)" || fail "sitemap"
echo "$out" | grep -qx "Rate limit: detected (limit: 60, remaining: none, reset: none, retry-after: none, policy: none)" || fail "rate limit"

out=$("$bin" "$base/blocked" --allow-private-network)
echo "$out" | grep -qx "Blocked: yes (firewall_rule, code 1020, cf-ray 8abc-SJC)" || fail "blocking"
echo "$out" | grep -qx "Sitemap: blocked by antibot" || fail "blocked sitemap"

out=$("$bin" "$base/account" --allow-private-network)
echo "$out" | grep -qx "Login wall: detected: redirect (login available: true)" || fail "login redirect"

if "$bin" "$base/" >/dev/null; then fail "private address allowed without the flag"; fi

n=$("$bin" "$base/slow1" "$base/blocked" "$base/slow2" --allow-private-network --json | python3 -c "import json,sys; d=json.load(sys.stdin); print(','.join(x['url'].rsplit('/',1)[1] for x in d))")
[ "$n" = "slow1,blocked,slow2" ] || fail "multi-URL order: $n"

out=$("$bin" "$base/" --allow-private-network --json)
echo "$out" | python3 -c "import json,sys; d=json.load(sys.stdin); assert d['status']==200 and d['technology']=='Next.js' and d['blocked'] is False and d['sitemap']['found']" || fail "plain page json"

out=$("$bin" "$base/blocked" --allow-private-network --json)
echo "$out" | python3 -c "import json,sys; d=json.load(sys.stdin); assert d['blocked'] and d['technology'] is None and d['robots_txt'] is None and d['login_wall'] is None" || fail "blocked json nulls"

dir=$(mktemp -d)
"$bin" "$base/" "$base/blocked" --allow-private-network --save-dir "$dir/out" >/dev/null
[ -s "$dir/out/001_127.0.0.1.txt" ] && [ -s "$dir/out/002_127.0.0.1.txt" ] || fail "save-dir files"
grep -qx "URL: $base/blocked" "$dir/out/002_127.0.0.1.txt" || fail "save-dir content"
rm -rf "$dir"

set +e
err=$("$bin" "$base/" "http://127.0.0.1:1/" --allow-private-network --json --timeout 5); code=$?
set -e
[ $code -eq 1 ] || fail "network failure exit code: $code"
echo "$err" | python3 -c "import json,sys; d=json.load(sys.stdin); e=d[1]; assert set(e)=={'url','error'} and e['url']=='http://127.0.0.1:1/'" || fail "error object shape"

out=$("$bin" http://127.0.0.1:8766/ --allow-private-network --json)
echo "$out" | grep -q '"url": "http://127.0.0.1:8766/sitemap_index.xml"' || fail "raw gzip sitemap"

set +e
"$bin" --workers 0 x >/dev/null 2>&1; [ $? -eq 2 ] || fail "usage exit code"
"$bin" "$base/" --allow-private-network --timeout 0.000001 >/dev/null; [ $? -eq 1 ] || fail "timeout exit code"
set -e
echo "integration: ok"
