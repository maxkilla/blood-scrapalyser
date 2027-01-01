#!/bin/sh
# End-to-end check of the sitescry binary against a local test site.
# Run from the repository root: sh apps/sitescry/testdata/integration.sh
set -eu
here=$(cd "$(dirname "$0")" && pwd)
# $SCRAPALYSER_BIN is the name from before the rename.
bin=${SITESCRY_BIN:-${SCRAPALYSER_BIN:-/tmp/sitescry}}
blood build sitescryapp.main -o "$bin"
python3 -I "$here/site_server.py" & s1=$!
python3 -I "$here/site_server.py" gz & s2=$!
python3 -I "$here/site_server.py" wiki & s4=$!
python3 -I "$here/site_server.py" wiki403 & s5=$!
rllog=$(mktemp)
python3 -I "$here/site_server.py" ratelimit "$rllog" & s7=$!
trap 'kill $s1 $s2 $s4 $s5 $s7 2>/dev/null || true; rm -f "$rllog"' EXIT
# Each server is up once its port takes a connection: a fixed pause was too short on a busy runner.
wait_port() {
    python3 -I -c "
import socket, sys, time
for _ in range(100):
    try:
        socket.create_connection(('127.0.0.1', int(sys.argv[1])), timeout=1).close(); sys.exit(0)
    except OSError:
        time.sleep(0.1)
sys.exit(1)
" "$1" || { echo "FAIL: nothing listens on port $1"; exit 1; }
}
for port in 8765 8766 8767 8768 8769; do wait_port $port; done
fail() { echo "FAIL: $1"; exit 1; }
base=http://127.0.0.1:8765

out=$("$bin" "$base/old" --allow-private-network)
echo "$out" | grep -qx "Status: 200" || fail "redirect followed"
echo "$out" | grep -qx "Final URL: $base/ (1 redirect: 301 $base/old)" || fail "redirect chain: $out"
echo "$out" | grep -q "^Response time: [0-9]* ms (first byte [0-9]* ms)$" || fail "timing: $out"
echo "$out" | grep -qx "Technology: Next.js" || fail "technology"
echo "$out" | grep -qx "API endpoints: https://api.shop.test/v1/items" || fail "api"
echo "$out" | grep -qx "robots.txt: allowed for / (crawl-delay: 2.0)" || fail "robots"
echo "$out" | grep -qx "Sitemap: $base/sitemap-products.xml (1 valid, 2 declared in robots)" || fail "sitemap"
echo "$out" | grep -q "^Sitemap contents: 2 URLs; newest lastmod 2026-12-20" || fail "sitemap contents: $out"
echo "$out" | grep -qx "Rate limit: detected (limit: 60, remaining: none, reset: none, retry-after: none, policy: none)" || fail "rate limit"

out=$("$bin" "$base/blocked" --allow-private-network)
echo "$out" | grep -qx "Blocked: yes (firewall_rule, code 1020, cf-ray 8abc-SJC)" || fail "blocking"
echo "$out" | grep -qx "Sitemap: blocked by antibot" || fail "blocked sitemap"
echo "$out" | grep -qx "Antibot: Cloudflare (all: Cloudflare)" || fail "block blamed on the cdn"

# A Shopify store whose products.json answers: the verdict names the shortcut.
out=$("$bin" "$base/store" --allow-private-network)
echo "$out" | grep -qx "Technology: Shopify" || fail "shopify technology: $out"
echo "$out" | grep -qx "Strategy: use the platform API (use Shopify products.json at /products.json: it answers with JSON, no scraping needed)" || fail "platform api verdict: $out"
echo "$out" | grep -qx "Platform API: Shopify products.json works (/products.json); Shopify collections.json answered 404" || fail "platform api line: $out"

# Saved block pages: each must still name its vendor and the reason.
for expect in "$here"/blockpages/*.expect; do
    name=$(basename "$expect" .expect)
    out=$("$bin" "$base/fixture/$name" --allow-private-network --json)
    echo "$out" | python3 -I -c "
import json, sys
want = dict(line.rstrip('\n').split('=', 1) for line in open(sys.argv[1]) if '=' in line)
d = json.load(sys.stdin)
got = {'antibot': d['antibot']['name'], 'reason': (d['blocking'] or {}).get('reason')}
bad = {k: (v, got.get(k)) for k, v in want.items() if got.get(k) != v}
assert not bad, bad
" "$expect" || fail "block page $name: $out"
done

# A meta refresh is followed like a redirect; a JavaScript bounce is named in the verdict.
out=$("$bin" "$base/bounce" --allow-private-network)
echo "$out" | grep -qx "Final URL: $base/cdn (1 redirect: 200 $base/bounce (meta refresh))" || fail "meta refresh followed: $out"
out=$("$bin" "$base/jsbounce" --allow-private-network)
echo "$out" | grep -qx "Client redirect: JavaScript to $base/shop" || fail "javascript bounce line: $out"
echo "$out" | grep -q "^Strategy: static fetch OK (this page is a bounce: it sends the browser to $base/shop by JavaScript" || fail "javascript bounce verdict: $out"

# --urls-from and --ndjson: a report a line as each URL finishes, so the slow page comes last.
list=$(mktemp)
printf '# sites\n%s\n\n%s\n%s\n' "$base/slow1" "$base/cdn" "$base/blocked" > "$list"
out=$("$bin" --urls-from "$list" --allow-private-network --ndjson --workers 3)
echo "$out" | python3 -I -c "
import json, sys
lines = sys.stdin.read().splitlines()
d = [json.loads(l) for l in lines]
assert len(d) == 3 and d[-1]['url'].endswith('/slow1'), [x['url'] for x in d]
assert {x['url'].rsplit('/', 1)[1] for x in d} == {'slow1', 'cdn', 'blocked'}
" || fail "ndjson batch: $out"
out=$(printf '%s\n' "$base/cdn" | "$bin" --urls-from - --allow-private-network --ndjson)
[ "$(printf '%s\n' "$out" | wc -l | tr -d ' ')" = 1 ] || fail "urls from standard input: $out"
rm -f "$list"

# A 429 with a short Retry-After is waited out and asked again once; a long one is not.
out=$("$bin" "$base/limited" --allow-private-network)
echo "$out" | grep -qx "Status: 200" || fail "429 retried: $out"
echo "$out" | grep -qx "Retried: once, 1000 ms after a 429 with Retry-After" || fail "retry line: $out"
out=$("$bin" "$base/limited-long" --allow-private-network --timeout 5)
echo "$out" | grep -qx "Status: 429" || fail "long Retry-After not waited: $out"
# robots.txt answers 429: no sitemap or platform API request follows.
out=$("$bin" http://127.0.0.1:8769/ --allow-private-network)
echo "$out" | grep -q "the site answered 429 to robots.txt or a sitemap, so sitescry stopped asking" || fail "side 429 reason: $out"
[ "$(sort -u "$rllog" | tr '\n' ' ')" = "/ /robots.txt " ] || fail "requests after a 429: $(cat "$rllog")"
# --respect-robots: fetch refuses a disallowed page; --search skips a disallowed search page.
set +e
err=$("$bin" fetch "$base/private/notes" --allow-private-network --respect-robots 2>&1); code=$?
set -e
[ $code -eq 1 ] && echo "$err" | grep -q "robots.txt disallows /private/notes (Disallow: /private), and --respect-robots is set" || fail "fetch --respect-robots: $err"
out=$("$bin" "$base/shop" --allow-private-network --json --search "brake pads" --respect-robots)
echo "$out" | python3 -I -c "
import json, sys
s = json.load(sys.stdin)['search']
assert s['outcome'] == 'failed' and 'robots.txt disallows /find' in s['error'], s
" || fail "search --respect-robots: $out"

# --fail-if-blocked: status 3 on a blocked page, 0 when every page can be scraped.
set +e
"$bin" "$base/" "$base/blocked" --allow-private-network --fail-if-blocked >/dev/null; code=$?
set -e
[ $code -eq 3 ] || fail "--fail-if-blocked on a blocked page: $code"
"$bin" "$base/" "$base/cdn" --allow-private-network --fail-if-blocked >/dev/null || fail "--fail-if-blocked on scrapeable pages"

# Behind Cloudflare with nothing challenged: a CDN, not an antibot.
out=$("$bin" "$base/cdn" --allow-private-network)
echo "$out" | grep -qx "Antibot: none (all: )" || fail "cdn is not antibot: $out"
echo "$out" | grep -qx "CDN: Cloudflare" || fail "cdn line: $out"
echo "$out" | grep -qx "Strategy: static fetch OK (plain HTML with no protection in the way)" || fail "static verdict: $out"
out=$("$bin" "$base/blocked" --allow-private-network --json)
echo "$out" | python3 -c "import json,sys; v=json.load(sys.stdin)['verdict']; assert v['strategy']=='residential_ip' and v['reasons'], v" || fail "blocked verdict: $out"

out=$("$bin" "$base/account" --allow-private-network --json)
echo "$out" | python3 -c "import json,sys; d=json.load(sys.stdin); r=d['redirects']; assert d['final_url'].startswith('$base/login') and r[0]['status']==302 and r[0]['location']==d['final_url'] and d['timing']['total_ms']>=0, d" || fail "login redirect json: $out"
out=$("$bin" "$base/account" --allow-private-network)
echo "$out" | grep -qx "Login wall: detected: redirect (login available: true)" || fail "login redirect"

if "$bin" "$base/" >/dev/null; then fail "private address allowed without the flag"; fi

n=$("$bin" "$base/slow1" "$base/blocked" "$base/slow2" --allow-private-network --json | python3 -c "import json,sys; d=json.load(sys.stdin); print(','.join(x['url'].rsplit('/',1)[1] for x in d))")
[ "$n" = "slow1,blocked,slow2" ] || fail "multi-URL order: $n"

out=$("$bin" "$base/" --allow-private-network --json)
echo "$out" | python3 -c "import json,sys; d=json.load(sys.stdin); assert d['schema_version']==1 and d['status']==200 and d['technology']=='Next.js' and d['blocked'] is False and d['sitemap']['found']" || fail "plain page json"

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
echo "$err" | python3 -c "import json,sys; d=json.load(sys.stdin); e=d[1]; assert set(e)=={'schema_version','url','error'} and e['schema_version']==1 and e['url']=='http://127.0.0.1:1/'" || fail "error object shape"

out=$("$bin" http://127.0.0.1:8766/ --allow-private-network --json)
echo "$out" | grep -q '"url": "http://127.0.0.1:8766/sitemap_index.xml"' || fail "raw gzip sitemap"

# A sitemap declared at a REST path (like Wikipedia's): an index whose first gzip child is checked.
out=$("$bin" http://127.0.0.1:8767/ --allow-private-network --json)
echo "$out" | python3 -c "
import json,sys; s=json.load(sys.stdin)['sitemap']
assert s['found'] and s['urls']==['http://127.0.0.1:8767/w/rest.php/site/v1/sitemap/0'] and s['declared_in_robots']==1, s
c=s['checked']; assert c[0]['kind']=='sitemapindex' and c[0]['declared'], c
child=[x for x in c if x['from_index']]; assert len(child)==1 and child[0]['valid'] and child[0]['kind'] in ('urlset','gzip'), c
assert s['sitemap_count']==1 and s['url_count']==2 and s['url_count_complete'] and s['newest_lastmod']=='2026-12-20', s
" || fail "sitemap index with a gzip child: $out"
# The same sitemap refused: the text line says why.
out=$("$bin" http://127.0.0.1:8768/ --allow-private-network)
echo "$out" | grep -qx "Sitemap: none (0 valid, 1 declared in robots; http://127.0.0.1:8768/w/rest.php/site/v1/sitemap/0 answered 403)" || fail "declared sitemap refused: $out"

# --search: a search form, an OpenSearch description, no search, a blocked search page.
out=$("$bin" "$base/shop" --allow-private-network --json --search "brake pads")
echo "$out" | python3 -c "
import json,sys; s=json.load(sys.stdin)['search']
assert s['outcome']=='ok' and s['source']=='form', s
assert s['search_url']=='$base/find?lang=en&q=brake%20pads', s
assert [r['url'] for r in s['results']]==['$base/p/1','$base/p/2'] and s['results'][0]['title']=='brake pads front', s
" || fail "search through a form: $out"
out=$("$bin" "$base/os" --allow-private-network --json --search rotors)
echo "$out" | python3 -c "import json,sys; s=json.load(sys.stdin)['search']; assert s['outcome']=='ok' and s['source']=='opensearch' and s['search_url'].endswith('from=os') and len(s['results'])==2, s" || fail "opensearch search: $out"
out=$("$bin" "$base/shop" --allow-private-network --json --search nothing)
echo "$out" | python3 -c "import json,sys; s=json.load(sys.stdin)['search']; assert s['outcome']=='no_results' and s['results']==[] and s['status']==200, s" || fail "search with no results: $out"
out=$("$bin" "$base/login" --allow-private-network --json --search pads)
echo "$out" | python3 -c "import json,sys; s=json.load(sys.stdin)['search']; assert s['outcome']=='no_search_found' and s['tried']==[] and s['error'], s" || fail "no search found: $out"
out=$("$bin" "$base/blockedsearch" --allow-private-network --json --search pads)
echo "$out" | python3 -c "import json,sys; s=json.load(sys.stdin)['search']; assert s['outcome']=='blocked' and s['tried'][0]['blocked'], s" || fail "blocked search: $out"
out=$("$bin" "$base/blocked" --allow-private-network --json --search pads)
echo "$out" | python3 -c "import json,sys; s=json.load(sys.stdin)['search']; assert s['outcome']=='blocked' and s['tried']==[], s" || fail "blocked page search: $out"
out=$("$bin" "$base/shop" --allow-private-network --search "brake pads")
echo "$out" | grep -qx "Search \"brake pads\": ok via form ($base/find?lang=en&q=brake%20pads), 2 results" || fail "search text: $out"
echo "$out" | grep -qx "  1. brake pads front - $base/p/1" || fail "search text results: $out"
out=$("$bin" "$base/" --allow-private-network --json)
echo "$out" | python3 -c "import json,sys; assert json.load(sys.stdin)['search'] is None" || fail "search null without --search"

# mcp: the same scan, search and fetch as tools over standard input and output.
mcp_run() { printf '%s\n' \
  '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"it","version":"1"}}}' \
  '{"jsonrpc":"2.0","method":"notifications/initialized"}' \
  '{"jsonrpc":"2.0","id":2,"method":"tools/list"}' \
  "{\"jsonrpc\":\"2.0\",\"id\":3,\"method\":\"tools/call\",\"params\":{\"name\":\"scan\",\"arguments\":{\"url\":\"$base/cdn\"}}}" \
  "{\"jsonrpc\":\"2.0\",\"id\":4,\"method\":\"tools/call\",\"params\":{\"name\":\"search\",\"arguments\":{\"url\":\"$base/shop\",\"query\":\"brake pads\"}}}" \
  "{\"jsonrpc\":\"2.0\",\"id\":5,\"method\":\"tools/call\",\"params\":{\"name\":\"fetch\",\"arguments\":{\"url\":\"$base/cdn\",\"format\":\"text\"}}}" \
  '{"jsonrpc":"2.0","id":6,"method":"tools/call","params":{"name":"scan","arguments":{}}}' \
  | "$bin" mcp "$@"; }
out=$(mcp_run --allow-private-network)
printf '%s\n' "$out" | python3 -c "
import json,sys
m={x['id']:x for x in map(json.loads, sys.stdin.read().splitlines())}
assert m[1]['result']['serverInfo']['name']=='sitescry', m[1]
assert [t['name'] for t in m[2]['result']['tools']]==['scan','search','fetch'], m[2]
r=json.loads(m[3]['result']['content'][0]['text']); assert r['verdict']['strategy']=='static_fetch' and r['cdn']==['Cloudflare'] and not r['antibot']['detected'], r
s=json.loads(m[4]['result']['content'][0]['text']); assert s['search']['outcome']=='ok' and len(s['search']['results'])==2, s
assert 'Example Domain' in m[5]['result']['content'][0]['text'], m[5]
assert m[6]['result']['isError'] and 'url is missing' in m[6]['result']['content'][0]['text'], m[6]
" || fail "mcp tools: $out"
out=$(mcp_run)
printf '%s\n' "$out" | python3 -c "
import json,sys
m={x['id']:x for x in map(json.loads, sys.stdin.read().splitlines())}
assert m[3]['result']['isError'] and 'private' in m[3]['result']['content'][0]['text'], m[3]
" || fail "mcp keeps the private network guard: $out"

# Cookies for a page behind a login: --cookie, a cookies.txt, and a file for another site.
out=$("$bin" "$base/members" --allow-private-network)
echo "$out" | grep -qx "Login wall: detected: redirect (login available: true)" || fail "members without a cookie: $out"
out=$("$bin" "$base/members" --allow-private-network --cookie "session=letmein")
echo "$out" | grep -qx "Login wall: none (login available: false)" || fail "members with --cookie: $out"
cdir=$(mktemp -d)
printf '127.0.0.1\tFALSE\t/\tFALSE\t0\tsession\tletmein\n' > "$cdir/c.txt"
printf '[{"name":"session","value":"letmein","domain":"other.test","path":"/"}]' > "$cdir/other.json"
out=$("$bin" "$base/members" --allow-private-network --cookies "$cdir/c.txt")
echo "$out" | grep -qx "Login wall: none (login available: false)" || fail "members with --cookies: $out"
out=$("$bin" fetch "$base/members" --allow-private-network --cookies "$cdir/c.txt" --dump text)
echo "$out" | grep -q "Welcome back" || fail "fetch with --cookies: $out"
out=$("$bin" "$base/members" --allow-private-network --cookies "$cdir/other.json")
echo "$out" | grep -qx "Login wall: detected: redirect (login available: true)" || fail "a cookie of another site was sent: $out"
rm -rf "$cdir"

# fetch --browser: the plumbing around Chrome's helper, with a stand-in helper (no Chrome here).
bdir=$(mktemp -d)
cat > "$bdir/helper.py" <<'PY'
import sys
assert sys.argv[1] == "https://shop.test/app" and sys.argv[2] == "7", sys.argv
sys.stdout.write("https://shop.test/app/home\n<html><head><title>App</title></head><body><h1>Rendered by JS</h1><a href=next>Next page</a></body></html>")
PY
out=$(SITESCRY_BROWSER_HELPER="$bdir/helper.py" "$bin" fetch https://shop.test/app --browser --timeout 7 --dump links)
[ "$out" = "https://shop.test/app/next" ] || fail "--browser output resolved on the final URL: $out"
printf 'import sys\nprint("sitescry: Install Playwright for Python.", file=sys.stderr); sys.exit(1)\n' > "$bdir/fails.py"
set +e
SITESCRY_BROWSER_HELPER="$bdir/fails.py" "$bin" fetch https://shop.test/app --browser >/dev/null 2>&1; code=$?
err=$(SITESCRY_BROWSER_HELPER="$bdir/nowhere.py" "$bin" fetch http://shop.test/ --browser 2>&1); code2=$?
set -e
[ $code -eq 1 ] || fail "--browser helper failure exit code: $code"
[ $code2 -eq 1 ] && echo "$err" | grep -q "public HTTPS" || fail "--browser on plain http: $err"
rm -rf "$bdir"
# Without $SITESCRY_BROWSER_HELPER the helper built into the binary runs, from any folder, with no
# file beside the binary. It refuses shop.test, which has no public address (or, before that,
# says Playwright is missing): both messages are the helper's own, not the binary's.
if ! python3 -c "import playwright" 2>/dev/null; then
    lone=$(mktemp -d); cp "$bin" "$lone/sitescry"
    set +e
    err=$(cd "$lone" && env -u SITESCRY_BROWSER_HELPER ./sitescry fetch https://shop.test/app --browser --timeout 3 2>&1); code=$?
    set -e
    rm -rf "$lone"
    [ $code -eq 1 ] && echo "$err" | grep -Eq "Install Playwright|Chrome needs a public HTTPS" || fail "built-in browser helper did not run: $err"
fi

# --repeat: the page is asked for again, and a site that refuses every second visit is unstable.
out=$("$bin" "$base/flaky" --allow-private-network --repeat 3)
echo "$out" | grep -qx "Repeat: 3 scans, blocked 1/3, verdict unstable (static_fetch, residential_ip, static_fetch)" || fail "repeat line: $out"
echo "$out" | grep -q "^Strategy: needs residential IP (blocked in 1 of 3 scans: the site judges requests one by one" || fail "repeat verdict: $out"
out=$("$bin" "$base/cdn" --allow-private-network --repeat 2 --json)
echo "$out" | grep -q '"stable": true' || fail "repeat stable in JSON: $out"
# Scan engines. The local site is plain http, so Chrome's pass is refused before it starts, and the
# report says so; Chrome itself is covered by the stand-in helper in browser_tests.blood.
out=$("$bin" "$base/fixture/cloudflare-challenge" --allow-private-network --try-browser)
echo "$out" | grep -qx "Engines: static 403 (refused: js_challenge), browser (Chrome opens only public HTTPS links without credentials)" || fail "engines line: $out"
echo "$out" | grep -q "the browser pass did not run: Chrome opens only public HTTPS links" || fail "engines verdict: $out"
out=$("$bin" "$base/" --allow-private-network --try-browser --json)
echo "$out" | grep -q '"engine": "static"' || fail "attempts in JSON: $out"
echo "$out" | grep -q '"engine": "browser"' && fail "auto ran Chrome on a page that needs none: $out"
out=$("$bin" "$base/" --allow-private-network)
echo "$out" | grep -q "^Engines:" && fail "an Engines line without Chrome: $out"
set +e
"$bin" "$base/" --screenshot /tmp/shot.png >/dev/null 2>&1; code=$?
"$bin" "$base/" --try-browser --proxy http://127.0.0.1:9 >/dev/null 2>&1; code2=$?
set -e
[ $code -eq 2 ] && [ $code2 -eq 2 ] || fail "--screenshot without Chrome, or Chrome with a proxy, was accepted: $code $code2"

# The accessibility tree, through fetch and parse.
out=$("$bin" fetch "$base/shop" --allow-private-network --accessibility)
printf '%s\n' "$out" | grep -q '^  - banner$' || fail "accessibility banner: $out"
printf '%s\n' "$out" | grep -q '^      - searchbox' || fail "accessibility searchbox: $out"
out=$(printf '<nav aria-label=Main><a href=/tea>Tea</a></nav>' | "$bin" parse https://shop.test/ --dump accessibility)
printf '%s\n' "$out" | grep -qx '  - navigation "Main"' || fail "accessibility via parse: $out"
printf '%s\n' "$out" | grep -qx '    - link "Tea" url="https://shop.test/tea"' || fail "accessibility link: $out"

# fetch and parse: one page as html, text, links, JSON or Markdown.
out=$("$bin" fetch "$base/find?q=pads" --allow-private-network --dump links --select main)
[ "$out" = "$(printf '%s\n' "$base/p/1" "$base/p/2" "$base/find?q=x&page=2")" ] || fail "fetch links: $out"
out=$("$bin" fetch "$base/find?q=pads" --allow-private-network --select "main li" --dump text)
[ "$out" = "$(printf 'pads front\npads rear')" ] || fail "fetch text: $out"
out=$("$bin" fetch "$base/shop" --allow-private-network --json)
# printf, not echo: dash's echo turns the \n inside JSON strings into line breaks.
printf '%s\n' "$out" | python3 -c "import json,sys; d=json.load(sys.stdin); assert d['title']=='Parts shop' and d['url']=='$base/shop' and 'Welcome' in d['text'], d" || fail "fetch json: $out"
out=$("$bin" fetch "$base/find?q=pads" --allow-private-network --markdown --select main)
echo "$out" | grep -qx "# Results" || fail "fetch markdown heading: $out"
echo "$out" | grep -q "\[pads front\]($base/p/1)" || fail "fetch markdown link: $out"
# From Vein 0.7.0: --main-content, text an inline style hides, control characters, --accept-markdown.
out=$("$bin" fetch "$base/find?q=pads" --allow-private-network --dump text --main-content)
echo "$out" | grep -q "pads front" && ! echo "$out" | grep -q "Shop home" && ! echo "$out" | grep -q "About us" || fail "fetch --main-content: $out"
out=$("$bin" fetch "$base/find?q=pads" --allow-private-network --dump text)
echo "$out" | grep -q "Shop home" || fail "fetch text keeps the menu without --main-content: $out"
out=$("$bin" fetch "$base/hidden" --allow-private-network --dump text)
echo "$out" | grep -q "Shown text" && ! echo "$out" | grep -q "Secret text" || fail "fetch leaves out hidden text: $out"
printf '%s' "$out" | python3 -c "import sys; d=sys.stdin.buffer.read(); assert b'\x1b' not in d and b'\x07' not in d and b'Ring  ]0;owned bell' in d, d" || fail "fetch text without control characters: $out"
out=$("$bin" fetch "$base/hidden" --allow-private-network --dump text --select "p[style]")
echo "$out" | grep -q "Secret text" || fail "fetch --select prints what it names, hidden or not: $out"
out=$("$bin" fetch "$base/docs" --allow-private-network --markdown --accept-markdown)
echo "$out" | grep -q "The site's own Markdown." || fail "fetch --accept-markdown: $out"
out=$("$bin" fetch "$base/docs" --allow-private-network --markdown)
echo "$out" | grep -q "The HTML page." || fail "fetch markdown without --accept-markdown: $out"
out=$("$bin" fetch "$base/nomd" --allow-private-network --markdown --accept-markdown)
echo "$out" | grep -q "The HTML page." || fail "fetch --accept-markdown falls back to HTML: $out"
set +e
"$bin" fetch "$base/shop" --allow-private-network --require table >/dev/null 2>&1; [ $? -eq 1 ] || fail "fetch require exit code"
"$bin" fetch "$base/blocked" --allow-private-network --markdown >/dev/null 2>&1; [ $? -eq 1 ] || fail "fetch blocked markdown exit code"
"$bin" fetch "$base/" >/dev/null 2>&1; [ $? -eq 1 ] || fail "fetch private address allowed without the flag"
set -e
"$bin" fetch "$base/blocked" --allow-private-network --dump text 2>/dev/null | grep -q "1020" || fail "fetch blocked page as text"
dir=$(mktemp -d)
"$bin" fetch "$base/robots.txt" --allow-private-network -o "$dir/robots.txt"
grep -q "Crawl-delay: 2" "$dir/robots.txt" || fail "fetch output file"
rm -rf "$dir"
out=$(printf '<base href="https://other.test/x/"><h1>Saved</h1><a href="y">Y</a>' | "$bin" parse https://saved.test/ --require h1 --dump links)
[ "$out" = "https://other.test/x/y" ] || fail "parse links: $out"
out=$(printf '<h1>Saved</h1>' | "$bin" parse https://saved.test/ --select h1 --dump text)
[ "$out" = "Saved" ] || fail "parse text: $out"

set +e
"$bin" --workers 0 x >/dev/null 2>&1; [ $? -eq 2 ] || fail "usage exit code"
"$bin" "$base/" --allow-private-network --timeout 0.000001 >/dev/null; [ $? -eq 1 ] || fail "timeout exit code"
set -e
# Proxy SSRF guard: a local proxy must not become a way to reach private addresses.
proxydir=$(mktemp -d)
cat > "$proxydir/proxy.py" <<'PY'
import select, socket, sys, urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))

class Proxy(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *args):
        pass

    def do_GET(self):
        try:
            with opener.open(self.path, timeout=10) as r:
                body, status, headers = r.read(), r.status, r.headers
        except urllib.error.HTTPError as e:
            body, status, headers = e.read(), e.code, e.headers
        except Exception:
            self.send_error(502)
            return
        self.send_response(status)
        for k, v in headers.items():
            if k.lower() not in ("transfer-encoding", "connection", "content-length"):
                self.send_header(k, v)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Connection", "close")
        self.end_headers()
        self.wfile.write(body)

    def do_CONNECT(self):
        host, _, port = self.path.rpartition(":")
        try:
            upstream = socket.create_connection((host.strip("[]"), int(port)), timeout=10)
        except Exception:
            self.send_error(502)
            return
        self.wfile.write(b"HTTP/1.1 200 Connection Established\r\n\r\n")
        self.wfile.flush()
        socks = [self.connection, upstream]
        try:
            while True:
                ready, _, _ = select.select(socks, [], [], 30)
                if not ready:
                    break
                for s in ready:
                    data = s.recv(65536)
                    if not data:
                        return
                    (upstream if s is self.connection else self.connection).sendall(data)
        finally:
            upstream.close()

ThreadingHTTPServer(("127.0.0.1", int(sys.argv[1])), Proxy).serve_forever()
PY
# A stand-in for a public site that answers with redirects into the private network, served as
# an HTTP proxy so that the public address 1.1.1.1 needs no internet. Every request is logged:
# a private address in the log means the client followed a redirect it should have refused.
cat > "$proxydir/rproxy.py" <<'PY'
import sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlsplit
LOG = sys.argv[2]
TO = {"/hop": "http://169.254.169.254/latest/meta-data/", "/hop6": "http://[::ffff:a9fe:a9fe]/latest/meta-data/",
      "/hopname": "http://localtest.me/", "/robots.txt": "http://169.254.169.254/robots.txt",
      "/robot.txt": "http://169.254.169.254/robot.txt",
      "/sitemap.xml": "http://10.0.0.1/sitemap.xml"}
class R(BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def do_GET(self):
        with open(LOG, "a") as f: f.write(self.path + "\n")
        path = urlsplit(self.path).path
        if path in TO:
            self.send_response(302); self.send_header("Location", TO[path])
            self.send_header("Content-Length", "0"); self.end_headers(); return
        body = b"<html><body><h1>Public page</h1><p>Nothing to see.</p></body></html>"
        self.send_response(200); self.send_header("Content-Type", "text/html")
        self.send_header("Content-Length", str(len(body))); self.end_headers(); self.wfile.write(body)
ThreadingHTTPServer(("127.0.0.1", 8797), R).serve_forever()
PY
# A proxy that refuses every login, in the shape providers hand out: HOST:PORT:USER:PASS.
cat > "$proxydir/deny.py" <<'PY'
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
class D(BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def refuse(self):
        self.send_response(407); self.send_header("Proxy-Authenticate", 'Basic realm="p"')
        self.send_header("Content-Length", "0"); self.end_headers()
    do_GET = do_CONNECT = refuse
ThreadingHTTPServer(("127.0.0.1", 8796), D).serve_forever()
PY
python3 -I "$proxydir/proxy.py" 8799 & s3=$!
python3 -I "$proxydir/rproxy.py" 8797 "$proxydir/requests.log" & s6=$!
python3 -I "$proxydir/deny.py" & s8=$!
trap 'kill $s1 $s2 $s3 $s4 $s5 $s6 $s7 $s8 2>/dev/null || true; rm -rf "$proxydir" "$rllog"' EXIT
for port in 8796 8797 8799; do wait_port $port; done

for target in http://1.1.1.1/ https://1.1.1.1/; do
    set +e
    out=$("$bin" --proxy "127.0.0.1:8796:user:p@ss:word" "$target" 2>&1); code=$?
    set -e
    [ $code -eq 1 ] && echo "$out" | grep -q "the proxy refused the credentials (407)" || fail "407 from the proxy ($target): $out"
    echo "$out" | grep -q "p@ss" && fail "the proxy password was shown: $out"
done

# A public page that redirects to the cloud metadata address, plain or written as IPv6, is refused.
for hop in hop hop6; do
    set +e
    out=$("$bin" --proxy http://127.0.0.1:8797 "http://1.1.1.1/$hop" 2>&1); code=$?
    set -e
    [ $code -ne 0 ] || fail "redirect to a private address followed ($hop): $out"
    echo "$out" | grep -q "private network" || fail "redirect to a private address not refused as private ($hop): $out"
done
# robots.txt and the sitemaps redirect into the private network too: the scan goes on without them.
out=$("$bin" --proxy http://127.0.0.1:8797 http://1.1.1.1/ 2>&1) || fail "public page through the redirecting site: $out"
echo "$out" | grep -qx "robots.txt: not found (crawl-delay: none)" || fail "robots.txt redirect into the private network: $out"
grep -q "/robots.txt" "$proxydir/requests.log" || fail "robots.txt was not asked for"
if grep -Eq "169\.254|a9fe|10\.0\.0\.1" "$proxydir/requests.log"; then fail "a redirect into the private network was followed: $(cat "$proxydir/requests.log")"; fi

set +e
out=$("$bin" --proxy http://127.0.0.1:8799 http://localtest.me/ 2>&1); code=$?
set -e
[ $code -ne 0 ] || fail "proxy: localtest.me allowed through the local proxy"
echo "$out" | grep -q "private network" || fail "proxy: localtest.me not refused as private network: $out"

set +e
out=$("$bin" --proxy http://127.0.0.1:8799 http://1.1.1.1/ 2>&1)
set -e
echo "$out" | grep -q "private network" && fail "proxy: local proxy host blocked: $out"

set +e
out=$("$bin" http://localtest.me/ 2>&1); code=$?
set -e
[ $code -ne 0 ] || fail "localtest.me allowed without a proxy"
echo "$out" | grep -q "private network" || fail "localtest.me not refused as private network: $out"

# A redirect to a name that resolves to a private address is refused when the name is looked up.
set +e
out=$("$bin" --proxy http://127.0.0.1:8797 http://1.1.1.1/hopname 2>&1); code=$?
set -e
[ $code -ne 0 ] || fail "redirect to localtest.me followed: $out"
echo "$out" | grep -q "private network" || fail "redirect to localtest.me not refused as private network: $out"

echo "integration: ok"
