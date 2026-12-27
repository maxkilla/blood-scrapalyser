# scrapalyser

Can I scrape this page, and how? scrapalyser fetches a page the way a browser would (no
JavaScript), looks at what came back, and answers in one line, with the facts behind it:
blocking, antibot protection and CDN, technology, JavaScript, API endpoints, embedded data,
robots.txt, sitemaps, rate limits, login walls, redirects and timing. One native binary, written
in [Blood](https://github.com/anomalyco/blood), with an MCP server mode for agents.

## What it tells you

A Next.js page whose data ships in the HTML, so a plain fetch is enough:

```text
$ scrapalyser https://shop.example/old
URL: https://shop.example/old
Final URL: https://shop.example/ (1 redirect: 301 https://shop.example/old)
Response time: 3 ms (first byte 0 ms)
Status: 200
Strategy: static fetch OK (the page is drawn by JavaScript, but its data is embedded (JSON-LD (schema.org), Next.js (__NEXT_DATA__)); the site sends rate limit headers (limit 60))
Blocked: no
Antibot: none (all: )
CDN: none
Technology: Next.js
JS required: true
API endpoints: https://api.shop.test/v1/items
Embedded data: JSON-LD (schema.org) in script[type="application/ld+json"] (<1 KB; Product), Next.js (__NEXT_DATA__) in script#__NEXT_DATA__ (<1 KB)
robots.txt: allowed for / (crawl-delay: 2.0)
Sitemap: https://shop.example/sitemap-products.xml (1 valid, 2 declared in robots)
Rate limit: detected (limit: 60, remaining: none, reset: none, retry-after: none, policy: none)
Login wall: none (login available: true)
Proxy: none
```

A page that a Cloudflare firewall rule refuses:

```text
$ scrapalyser https://shop.example/blocked
URL: https://shop.example/blocked
Final URL: https://shop.example/blocked (no redirects)
Response time: 1 ms (first byte 1 ms)
Status: 403
Strategy: needs residential IP (a firewall rule refuses this request by Cloudflare: a residential IP may pass)
Blocked: yes (firewall_rule, code 1020, cf-ray 8abc-SJC)
Antibot: Cloudflare (all: Cloudflare)
CDN: Cloudflare
...
```

A site that is only behind Cloudflare's CDN, with nothing challenging the request, reads
`Antibot: none` and `CDN: Cloudflare`. With `--json`, the same report is one object, and
`verdict.strategy` is `platform_api`, `static_fetch`, `js_rendering`, `residential_ip` or
`blocked`:

```json
{
  "schema_version": 1,
  "url": "https://example.test/",
  "status": 200,
  "blocked": false,
  "antibot": { "detected": false, "name": null, "all": [] },
  "cdn": ["Cloudflare"],
  "verdict": { "strategy": "static_fetch", "reasons": ["plain HTML with no protection in the way"] }
}
```

For a long list, `--urls-from sites.txt --ndjson --workers 16` streams one report a line as each
site finishes, instead of waiting for the slowest:

```bash
scrapalyser --urls-from sites.txt --ndjson | jq -r 'select(.verdict.strategy == "platform_api") | .url'
```

`schema_version` goes up when a field is renamed or removed or changes meaning; a new field leaves
it as it is. An error is `{"schema_version": 1, "url": ..., "error": ...}`.

### Platform APIs

When the page is built on a platform with a public API, scrapalyser tries it and, when it answers
with JSON, the verdict names the shortcut instead of a way to scrape:

```text
Technology: Shopify
Strategy: use the platform API (use Shopify products.json at /products.json: it answers with JSON, no scraping needed)
Platform API: Shopify products.json works (/products.json); Shopify collections.json answered 404
```

| Platform | Tried |
|---|---|
| Shopify | `/products.json`, `/collections.json` |
| WordPress | `/wp-json/wp/v2/posts`, at the API root the page links to |
| WooCommerce | the Store API `/wp-json/wc/store/v1/products`, then the WordPress REST API |
| Ghost | `/ghost/api/content/posts/` with the Content API key the theme puts on the page |
| Drupal | `/jsonapi` |
| Squarespace | the page with `?format=json` |

Each is one small request (`limit=1` where the API takes it), and a blocked page gets none.

These outputs come from the local test site in `apps/scrapalyser/testdata`, with its address
replaced by `shop.example`.

## Install

Each tagged release has a Linux x86-64 binary and an Apple silicon (arm64) macOS binary. Each is
one file, with the Chrome helper for `fetch --browser` built in:

```bash
tar -xzf scrapalyser-vX.Y.Z-macos-arm64.tar.gz    # or ...-linux-x64.tar.gz
sudo install scrapalyser /usr/local/bin/
```

The macOS binary has OpenSSL built in and needs no Homebrew. It isn't signed, so the first run
may need `xattr -d com.apple.quarantine scrapalyser` after a download in a browser. Elsewhere,
build it from source (below).

## Prerequisites

- [Blood 0.0.23](https://github.com/anomalyco/blood) — the programming language and build tool
- [clang/lld](https://llvm.org/) — for native builds
- [OpenSSL](https://www.openssl.org/) — `libssl`/`libcrypto` and their headers, for the HTTP client's TLS
  (Homebrew `openssl` on macOS, `libssl-dev` on Debian/Ubuntu)
- [python3](https://www.python.org/) — for integration tests

## Build

```bash
blood build scrapapp.main -o /tmp/scrapalyser
```

## Usage

```bash
/tmp/scrapalyser <url> [url...] [options]            # scan and report
/tmp/scrapalyser fetch <url> [page options]           # print one page
/tmp/scrapalyser parse <url> [page options] < page.html
```

## Flags

From `USAGE`:

| Flag | Description |
|------|-------------|
| `--json` | Print JSON instead of the text report |
| `--search QUERY` | Find the site's own search and run QUERY through it; results go in the report |
| `--proxy URL` | Send requests through a proxy (`$SCRAPALYSER_PROXY` env var); also `USER:PASS@HOST:PORT`, `HOST:PORT:USER:PASS` or `HOST:PORT` as providers hand them out |
| `--timeout SEC` | Time limit for each URL, page and side requests (default: 30) |
| `--workers N` | URLs scanned at the same time (default: 4) |
| `--save PATH` | Write the report of a single URL to PATH |
| `--save-dir DIR` | Write one report per URL into DIR |
| `--user-agent TEXT` | User-Agent header (default: a Chrome-like one) |
| `--cookie "name=value"` | A cookie for the site of each URL, for pages behind a login. Repeat it, or join several with `;` |
| `--cookies FILE` | A browser's cookies, as its JSON export or a cookies.txt; each goes only to its own domain |
| `--allow-private-network` | Allow private and loopback addresses |
| `--fail-if-blocked` | Exit with status 3 when a page is blocked, for a CI check that a target can still be scraped |
| `--urls-from FILE` | Scan the URLs in FILE too, one a line (`#` starts a comment); `-` reads them from standard input |
| `--ndjson` | One JSON report a line, printed as soon as each URL is done (in the order they finish) |
| `--respect-robots` | With `--search` (and for `fetch`), ask for no page that robots.txt disallows |
| `--repeat N` | Scan each page N times (at most 20), a second apart, and report whether the answer holds |
| `--engine ENGINE` | `static` (default): the plain fetch only; `auto`: Chrome too when the plain fetch is blocked or the page needs JavaScript; `browser`: Chrome every time |
| `--try-browser` | Same as `--engine auto` |
| `--screenshot FILE` | With Chrome, save a PNG of its window (one URL) |
| `--version` | Print the version |
| `--help` | Print this help |

## Printing a page: fetch and parse

`fetch` and `parse` do what [Vein](https://github.com/ferdiunal/vein)'s commands of the same names do,
without Vein's Chrome rendering: `fetch` gets one page with scrapalyser's client (browser headers,
cookies, redirects, the private-network guard and `--proxy`), and `parse` reads HTML from standard
input (up to 100 MiB) and uses the URL only to resolve links. Either prints the page to standard
output.

```bash
/tmp/scrapalyser fetch https://example.com --dump text
/tmp/scrapalyser fetch https://shop.example/search?q=pads --select 'main a' --dump links
/tmp/scrapalyser fetch https://shop.example/ --json            # title, text, headings, links, images, meta, JSON-LD, tables
/tmp/scrapalyser parse https://shop.example/ --require h1 --markdown < page.html
```

| Page option | What it does |
|---|---|
| `--dump html\|text\|content\|links\|json\|markdown\|accessibility` | Parsed HTML (default), visible text, DOM `textContent`, links, JSON, Markdown or the accessibility tree |
| `--json` | The page as one JSON value. Same as `--dump json` |
| `--markdown` | Markdown. Same as `--dump markdown` |
| `--accessibility` | The accessibility tree: role, name, ARIA states and tabindex of each element. Same as `--dump accessibility` |
| `--select CSS` | Print only the elements that match |
| `--require CSS` | Fail before printing if no element matches |
| `--output FILE`, `-o FILE` | Write to a file |

`fetch` also takes `--proxy`, `--timeout`, `--user-agent`, `--cookie`, `--cookies` and `--allow-private-network`. JSON,
Markdown and accessibility treat an HTTP error or an antibot page as a failure (exit 1); the other formats print the
page and warn on standard error. The text, Markdown and JSON code in `pkg/dump` is Vein's, under its
licence (see `LICENSE-vein` and `NOTICE-vein`).

## Pages that need JavaScript: fetch --browser

`fetch --browser` opens the page in Chrome without a window and prints the DOM it built, in any
`--dump` format; `--show-browser` opens a window, to pass a verification by hand. It runs Vein's
helper, `scrapalyser-browser.py`, which is built into the binary; `$SCRAPALYSER_BROWSER_HELPER`
can name another copy to run instead. After editing the helper, run
`python3 tools/embed-browser-helper.py` to rebuild `browser_helper.blood`. It needs Python
3.11+, Playwright for Python and Google Chrome. Chrome uses its own network, through the helper's guard that only lets public HTTPS
addresses through, so `--browser` takes no `--proxy`, cookies, `--user-agent` or
`--allow-private-network`.

```bash
/tmp/scrapalyser fetch https://app.example/catalogue --browser --markdown
```

### Trying the page in Chrome during a scan

`--try-browser` (`--engine auto`) opens the page in Chrome too when the plain fetch is blocked or
the page needs JavaScript; `--engine browser` does it every time. Each try goes in the report, so
the verdict says what happened instead of guessing: `attempts` in JSON, an `Engines:` line in
text.

```
Strategy: needs JS rendering (Chrome loaded the page (200) where the plain fetch was refused (403): scrape it with a real browser; plain fetch: a JavaScript challenge by Cloudflare must run in a real browser before the page shows)
Engines: static 403 (refused: js_challenge), browser 200 (passed)
Observed API: GET /api/products (200, application/json); 3 calls to other sites
```

When Chrome is refused too, the verdict moves to `residential_ip` (or `blocked` for a captcha):
from this IP even a real browser fails. While Chrome has the page, the XHR and fetch calls it
makes are recorded in `observed_api`, the page's own site first; JSON endpoints there lead the
verdict's last reason, since calling them directly may skip the browser. `--screenshot FILE`
saves Chrome's window, the block page included. Chrome uses this machine's own network, so these
take no `--proxy`, cookies or `--user-agent`; with `--allow-private-network`, the plain fetch may
reach a private address but Chrome still opens only public HTTPS pages.

## MCP server (for agents)

`scrapalyser mcp` serves the scanner to an agent over the Model Context Protocol, one JSON-RPC
message a line on standard input and output, so the agent can ask "can I scrape this, and how?"
before it spends a browser on a site. It takes `--proxy`, `--timeout`, `--user-agent`, `--cookie`,
`--cookies` and `--allow-private-network`, which apply to every call.

| Tool | Arguments | Returns |
|---|---|---|
| `scan` | `url`, optional `search`, `engine` (`static` by default, `auto`, `browser`) | The JSON report, ending in `verdict.strategy` with its reasons |
| `search` | `url`, `query` | The site's own search results, with the page's verdict |
| `fetch` | `url`, optional `format` (`markdown` by default, `text`, `content`, `links`, `json`, `accessibility`, `html`), `select`, `max_chars` (20000 by default, 0 for all) | The page without a browser |

```json
{ "mcpServers": { "scrapalyser": { "command": "/usr/local/bin/scrapalyser", "args": ["mcp"] } } }
```

The message handling is Vein's `pkg/mcp`, under its licence.

## Searching a site (for agents)

`--search QUERY` lets an agent get something from a site in one call, with no browser: after the
scan, scrapalyser finds the site's own search and runs the query through it.

```bash
/tmp/scrapalyser https://shop.example/ --search "brake pads" --json
```

It looks for a search in this order and tries at most 3: an OpenSearch description
(`<link rel="search">`), a schema.org `SearchAction` in JSON-LD, a GET search form on the page,
then the platform's usual search path for the detected technology (WordPress `/?s=`, Shopify
`/search?q=`, Drupal, Joomla, Webflow). POST forms and search boxes that only work with
JavaScript are not run.

The report gains a `search` object (`null` without `--search`):

| Key | Meaning |
|-----|---------|
| `outcome` | `ok`, `no_results`, `no_search_found`, `blocked` or `failed` |
| `source` | `opensearch`, `schema_org`, `form` or `platform` |
| `search_url` | The search request that gave the outcome |
| `status` | Its HTTP status |
| `js_required` | Whether the result page looks like it needs JavaScript |
| `results` | Up to 25 `{title, url}` result links on the same site, outside navigation |
| `tried` | Every search request made, with its status, hit count and any error |
| `error` | Why there are no results, for `no_search_found`, `blocked` and `failed` |

The exit code stays 0 when the page was scanned; read `search.outcome` for the search itself.

## Rate limits

A page that answers 429 with a `Retry-After` of 10 seconds or less is asked for again once, after
that wait, within `--timeout`; the report says so (`Retried:` and JSON `retry`). A longer wait, or
a date, is not waited out: the page reads as rate limited. When robots.txt or a sitemap answers
429, scrapalyser sends that site no more side requests (sitemaps, platform API probes, the search)
and the verdict says to pace requests (`side_rate_limited`).

## Proxy and private-network behaviour

- If `--proxy` is set, requests go through the specified proxy.
- Otherwise, `$SCRAPALYSER_PROXY` environment variable is used if set.
- `--allow-private-network` allows resolving private/loopback addresses.
- Without the flag, private addresses (e.g. `127.0.0.1`, `169.254.169.254`) are rejected: in the
  URL, after every redirect (the page's, robots.txt's, the sitemaps', the search's and the platform
  API probes'), and in every DNS answer before a connection is made.
- Through an HTTP proxy or `socks5h`, the proxy looks names up. scrapalyser looks each name up
  first and refuses it when it resolves to a private address or does not resolve here. The proxy's
  own lookup can still differ (a name whose answer changes); `socks5` and `socks4` proxies resolve
  locally and leave no such gap.
- `fetch --browser` sends Chrome through a local tunnel that checks every address Chrome connects to.

## Running tests

```bash
blood check
blood lint pkg/scrapalyser pkg/suffix pkg/dump apps/scrapalyser
blood lint --dead --entry scrapapp.main pkg/scrapalyser apps/scrapalyser
blood test pkg/scrapalyser pkg/suffix pkg/dump apps/scrapalyser
sh apps/scrapalyser/testdata/integration.sh
```

## License

MIT (see `LICENSE`). The detection rules come from the MIT-licensed Python
[scrapalyser](https://github.com/codesme34/scrapalyser); the code vendored from
[Vein](https://github.com/ferdiunal/vein) stays under the Apache License 2.0 (`LICENSE-vein`,
`NOTICE-vein`).
