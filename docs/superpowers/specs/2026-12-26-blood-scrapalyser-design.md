# Blood Scrapalyser — Design Spec

Date: 2026-12-26
Working checkout: `~/Repos/vein` (fork/checkout of `ferdiunal/vein` at upstream `69159ebe0ed4a75843a96740ca6b955d0db789bf`, bumped to Blood 0.0.23)
Normative parity source: `codesme34/scrapalyser` at `df095d85b525b9ef5401b63c28997f78c8210b52` — specifically `scrapalyser/blocking.py`, `scrapalyser/modules/{antibot,technology,js_check,embedded_data,api,robots,rate_limit,login_wall}.py`, `scrapalyser/output/txt_output.py`, and `tests/{test_detectors,test_blocking,test_robots}.py`. Signature tables, exclusion lists, canonical strings, and detection rules are ported verbatim from those files; the clean-room differences are the CLI, JSON schema, and text layout defined below. Upstream is MIT License ("Copyright (c) 2026 alex34500"); vendored/ported fixture data keeps that attribution in `apps/scrapalyser/testdata/README.md`.

## Goal

Rewrite `codesme34/scrapalyser` in Blood inside the vein workspace, reusing vein's `pkg/html`, `pkg/dom`, `pkg/encoding`, `pkg/net` and `pkg/wire` packages. No Chrome, no Playwright, no Python: one native binary built on vein's `wire` HTTP client with browser-like headers. Full detector parity with scrapalyser, clean-room CLI and report design, English only.

## Prerequisites completed

- `workspace.blood` toolchain bumped `0.0.22` → `0.0.23`; `README.md` and `docs/DESIGN.md` updated.
- `pkg/html/package.blood` declares `deps: [Dep { name: "dom" }]`; this resolved all 117 `dom.DomTree` method refusals under 0.0.23 (`blood check` passes).
- macOS port of `pkg/wire`: `macos: Link` with Homebrew OpenSSL 3 headers/libs, `lookup.c` self-pipe event replacement for Linux `eventfd`, `vwire_event_close` + `wire.Cancel.close` updated. `blood build vein.main -o /tmp/vein-bin` succeeds and `vein-bin fetch https://example.com --dump text` works natively on macOS arm64.
- `pkg/regex` and `pkg/verify` vendored from `anomalyco/blood` at `cef26b699a9cc886debfe1e842d4b9fa73d66277` (MIT License, "Copyright (c) 2026 Anomaly", upstream `LICENSE` kept in-repo), for regex patterns and their unit tests. `pkg/regex` is pure Blood with no capabilities or FFI.

## Architecture

Two new workspace members:

- `pkg/scrapalyser` — pure, capability-free (`caps: []`) analysis library with `deps: [Dep { name: "dom" }, Dep { name: "html" }, Dep { name: "regex" }, Dep { name: "selectors" }]` (`html` is used only by tests/fixtures to build trees; production code receives an already parsed `dom.DomTree`). `pub fn scan(input: ScanInput) -> Report` orchestrates all detectors over the given tree and assembles the report; it never parses HTML itself. No network, no host services, no clock access: unit-testable from fixture data.
- `apps/scrapalyser` — CLI and I/O shell with `deps` on `scrapalyser`, `dom`, `encoding`, `html`, `net`, `regex`, `selectors`, `ssrf`, `wire` and `caps: [.Net, .Stdio, .Env, .Clock, .Random, .Fs]` (plus `allow_ffi: true` on `wire`, matching `apps/vein/package.blood`). Owns option/proxy parsing, `wire.Client` HTTP requests, `net.CookieJar` and `net.CHROME_MAJOR` browser headers (following `apps/vein/visit.blood`), robots/sitemap side requests, the UTC timestamp, stamping `Report.proxy`, concurrency, rendering, and file output. `net.RobotsCache` is not used: the pure layer implements the RFC 9309 rules needed for the report directly from fetched robots.txt text.

`ScanInput` contains everything detectors need, with the DOM tree, side-request payloads, and timestamp supplied by the CLI:

```
pub struct ScanInput {
    pub url: str                   // requested URL (also the report's "url")
    pub final_url: str             // URL after redirects
    pub scanned_at: str            // UTC RFC3339 captured at the start of the URL scan
    pub status: u16                // HTTP status of the successful page fetch
    pub headers: Vec<(str, str)>   // lowercased header names, trimmed values, duplicates preserved
    pub cookies: Vec<(str, str)>   // lowercased cookie names from the jar, duplicates preserved
    pub html: str                  // decoded response body (for substring/regex checks)
    pub tree: dom.DomTree          // parsed exactly once by the CLI via html.parse_html
    pub robots: Option<SidePage>   // first 200 non-empty response from /robots.txt, /robot.txt
    pub sitemap_candidates: Vec<str>   // exactly the URLs fetched for sitemap validation, in order
    pub sitemaps: Vec<SidePage>    // one-to-one with sitemap_candidates; failed fetch = placeholder
    pub sitemap_declared_count: u64   // unique declared Sitemap: lines in robots.txt
}
pub struct SidePage {
    pub url: str
    pub status: u16                // 0 for a failed fetch placeholder
    pub content_type: str          // lowercased, "" when absent
    pub text: str                  // UTF-8 lossy decoded body
    pub gzip_ok: bool              // true when raw gzip magic was decompressed by the CLI
}
```

`html.parse_html` is infallible; the CLI parses once and passes the same `dom.DomTree` to `blocking.is_blocked`, then to `scan` through `ScanInput.tree`, and every detector receives `tree: dom.DomTree` (never `Option`) and `html: str` for substring/regex checks. `Report.proxy` is `.None` from `scan`; `main.blood` sets it to the redacted proxy server on each successful `Report` before rendering or saving (error results keep only `url` and `error`). `js_required` is `Option<bool>` only because blocking sets it to `null`; when not blocked it is always `Some(bool)` from the infallible `js_check.detect -> bool` (so `unknown` never occurs in JSON, only in the hypothetical blocked-vs-unblocked text formatting rule).

Side requests resolve `/robots.txt`, `/robot.txt`, the usual sitemap paths, and `Sitemap:` values against the **origin of `final_url`** (`scheme://host[:port]`); unresolvable `Sitemap:` values are skipped. The CLI decides whether to fetch side data: it calls `blocking.is_blocked` first and, when true, skips the side phase entirely and passes `robots: .None`, empty candidate/sitemap vectors, `sitemap_declared_count: 0`. `scan` still recomputes `is_blocked` from `ScanInput` for the report branch.

Header/cookie normalization: names lowercased, values trimmed, duplicate entries kept in order; `get_header`/`get_cookie` take the first matching entry, signature scans iterate all entries. Invalid header bytes are dropped during collection. `Report.url` is always the **requested** URL; `final_url` is internal, used only for robots path evaluation and login-wall redirect detection.

Detector functions are infallible (Blood has no unchecked parser here): every detector always returns its normal result type, and malformed sub-data is skipped locally. `technology.detect -> str` returns a framework name or `"Static HTML"`. `blocking.diagnose` is only called when `blocking.is_blocked` is true (precondition); its return value is unspecified for non-blocked inputs and callers must not use it then.

### Pure library files and exported signatures

| File | Exported interface |
|---|---|
| `model.blood` | `ScanInput`, `SidePage`, `Report` and nested result structs (including `proxy: Option<str>`), `@derive(std.Json)` on output types, `BLOCKED = "blocked by antibot"` |
| `scan.blood` | `pub fn scan(input: ScanInput) -> Report` |
| `text.blood` | `pub fn render(report: Report) -> str` (plain-text English report) |
| `blocking.blood` | `pub fn is_blocked(status: u16, headers: Vec<(str, str)>, tree: dom.DomTree, html: str) -> bool`, `pub fn diagnose(status: u16, headers: Vec<(str, str)>, tree: dom.DomTree, html: str) -> BlockingInfo` |
| `antibot.blood` | `pub fn detect(headers: Vec<(str, str)>, cookies: Vec<(str, str)>, tree: dom.DomTree, html: str) -> AntibotInfo` |
| `technology.blood` | `pub fn detect(final_url: str, headers: Vec<(str, str)>, tree: dom.DomTree, html: str) -> str` |
| `js_check.blood` | `pub fn detect(tree: dom.DomTree, html: str) -> bool` |
| `embedded_data.blood` | `pub fn detect(tree: dom.DomTree, html: str) -> EmbeddedDataInfo` |
| `api.blood` | `pub fn detect(headers: Vec<(str, str)>, tree: dom.DomTree, html: str) -> ApiInfo` |
| `rate_limit.blood` | `pub fn detect(headers: Vec<(str, str)>) -> RateLimitInfo` |
| `login_wall.blood` | `pub fn detect(status: u16, requested_url: str, final_url: str, tree: dom.DomTree) -> LoginWallInfo` |
| `robots.blood` | `pub fn evaluate(robots: Option<SidePage>, final_url: str) -> RobotsInfo`, `pub fn declared_sitemaps(robots: Option<SidePage>) -> Vec<str>` |
| `sitemap.blood` | `pub fn evaluate(candidates: Vec<str>, pages: Vec<SidePage>, declared_count: u64) -> SitemapInfo`, `pub fn is_valid(page: SidePage) -> bool` |

### CLI files and exported interfaces

| File | Exported interface |
|---|---|
| `options.blood` | `pub struct Options { json: bool, proxy: Option<str>, timeout_s: f64, workers: u64, save: Option<str>, save_dir: Option<str>, user_agent: str, allow_private: bool, urls: Vec<str> }`, `pub enum Command { Help, Version, Run(Options) }`, `pub fn parse(args: Vec<str>) -> Command fails { UsageError }`, `pub fn proxy_server(setting: str) -> str` |
| `fetch.blood` | `pub struct Fetched { url: str, final_url: std.url.Url, status: u16, headers: Vec<(str, str)>, cookies: Vec<(str, str)>, html: str, tree: dom.DomTree }`, `pub fn fetch(client: wire.Client, deadline_ns: u64, o: Options) -> Fetched fails { FetchError }`; every request sets `request.timeout = std.time.Duration { ns: remaining_ns(deadline_ns).to_i64() }` |
| `side.blood` | `pub struct SideResults { robots: Option<SidePage>, candidates: Vec<str>, pages: Vec<SidePage>, declared_count: u64 }`, `pub fn side_phase(client: wire.Client, deadline_ns: u64, o: Options, origin: std.url.Url) -> SideResults` — fetches robots (≤2 requests), derives declared sitemaps itself via `robots.declared_sitemaps`, fetches sitemap candidates per strategy; every side request uses `min(remaining_ns(deadline_ns), 15s)` and one `wire.Client` |
| `render.blood` | `pub enum OutputItem { Report(Report), Error { url: str, message: str } }`, `pub fn render_text(items: Vec<OutputItem>) -> str`, `pub fn render_json(items: Vec<OutputItem>) -> str`, `pub fn save(path: str, content: str) needs { std.sys.Fs } fails { std.sys.IoError }` (creates parent dir when needed, writes atomically) |
| `main.blood` | `pub fn main() -> u8` — parses options, opens one shared `wire.Client`, computes `deadline_ns` per URL, runs `scope(max_concurrency = workers)` + `fork` per URL into an indexed `Vec<Option<OutputItem>>`, then renders (`render_text`/`render_json` call `scrapalyser.text.render` and `std.json.encode_pretty`), saves per URL, prints, returns exit code |

Detector decision rules (all ported from the normative upstream files):
- `blocking`: blocked when status is 403/429, `cf-mitigated: challenge`, strong markers in lowercased HTML, Akamai `Reference #<1-3 digits>.<6-8 hex>.<10 digits>.<4-8 hex>` in visible text, or a weak marker in `<title>` / in visible text shorter than 1500 chars. `diagnose` checks Cloudflare error codes first (`1005`/`1006`/`1007`/`1008` → `ip_banned`, `1009` → `country_blocked`, `1010` → `browser_signature`, `1012`/`1020` → `firewall_rule`, `1015` → `rate_limited`), then CloudFront "generated by cloudfront" + "request blocked" → `firewall_rule`, then `x-kpsdk-ct` → `js_challenge`, then 429 → `rate_limited`, challenge markers → `js_challenge`, captcha markers → `captcha`, else `access_denied`.
- `antibot`: 12 signature tables checked in upstream order (headers, cookie prefixes, script substrings), each needing evidence of a check or challenge (Cloudflare: `cf-mitigated`, `cf_clearance`, `_cf_chl_opt`, `/cdn-cgi/challenge-platform/h/`); CDN headers and cookies (`cf-ray`, `__cf_bm`, `akamai-grn`, `x-amz-cf-id`...) go to `cdn` instead, and a blocked page with no antibot of its own names its CDN; `name` is the first match in `all`; if both `Cloudflare Turnstile` and `Cloudflare` match, `Cloudflare` is removed. Fallback: custom header → `Unknown / Custom antibot`; otherwise ≥2 unknown long random cookies (≥20 name chars, >30 value chars) plus an obfuscated inline script (>500 chars with <5% spaces) → `Unknown / Custom antibot`.
- `technology`: first signature wins, in upstream order with `MediaWiki` first; within a signature check order is meta → headers → script `src` → own-asset URLs → attribute names, element ids and class names → inline script text. No marker is a bare HTML substring (page text and class names contain short markers like `ng-app`). No match → `Static HTML`.
- `js_required`: `None` only when `blocked` is true (text render shows `blocked by antibot`); otherwise always `Some(bool)` from the infallible `js_check.detect -> bool`. The unblocked cases are: `false` if zero scripts; otherwise `true` when visible text (excluding `script`, `style`, `noscript`, `template`) is <500 chars and either a SPA mount ID (`root`, `app`, `__next`, `__nuxt`, `nuxt`, `svelte`) exists or script count >3; else `false`.
- `embedded_data`: `sources` uses upstream `type` and `selector` strings verbatim from `SCRIPT_IDS`, `WINDOW_VARS`, `JSON-LD (schema.org)` (`script[type="application/ld+json"]`, `schema_types`), `JSON in <selector>` for `application/json` ≥1000 B, and `Next.js App Router (self.__next_f)` (`self.__next_f`, cumulative size); dedup by `type`, first occurrence wins.
- `api`: CSP URLs → `__NEXT_DATA__` URL strings → inline script `fetch`/`axios`/`url|endpoint|apiUrl|baseUrl` patterns, in that order, deduplicated preserving first-seen order, filtered by `EXCLUDED_DOMAINS`, `EXCLUDED_EXTENSIONS`, and the `_looks_like_api` host check for CSP/`__NEXT_DATA__` (inline URLs need only pass domain exclusion).
- `rate_limit`: always returns an object (never `null`); `headers` contains only recognized header names (lowercased, first value); `detected` is true when any recognized header is present; fields map first-present value among the upstream aliases.
- `login_wall`: `detected` is `type != None`; `type` is `http_401` (status 401), `redirect` (final path matches login segment pattern and requested path does not), `form` (password input and visible text <2000 chars), or `null`; `login_available` is true for 401/redirect/form or when a short login link/button or OAuth script exists.

`apps/scrapalyser` files: `main.blood` (CLI + concurrency), `fetch.blood` (`wire.Client` page fetch + redirects + cookies + header collection), `side.blood` (robots/sitemap fetches + decoding), `options.blood` (argument + proxy parsing + redaction), `render.blood` (calls `scrapalyser.text.render` for text output, `std.json.encode_pretty` for JSON, and owns `--save`/`--save-dir` writes). `text.blood` is the sole owner of the text report layout; `render.blood` never formats report fields itself.

### Text report layout (`scrapalyser.text.render`)

```
URL: <url>
Status: <status>
Blocked: yes (<blocking.reason>[, code <code>][, cf-ray <ray_id>]) | no
Antibot: <antibot.name or "none"> (all: <comma-joined antibot.all>)
Technology: <technology or "blocked by antibot">
JS required: <true|false|blocked by antibot>
API endpoints: <comma-joined or "none" | "blocked by antibot">
Embedded data: <comma-joined source types or "none" | "blocked by antibot">
robots.txt: <blocked by antibot | not found (crawl-delay: none) | allowed|disallowed|unknown (crawl-delay: <n|none>)>
Sitemap: <first url or "none" | "blocked by antibot"> (<count> valid, <declared_in_robots> declared in robots)
Rate limit: <detected|none> (limit: <..>, remaining: <..>, reset: <..>, retry-after: <..>, policy: <..>)
Login wall: <detected: <type>|none|blocked by antibot> (login available: <true|false>)
Proxy: <proxy server or "none">
```

`<url>` is always `report.url` (the requested URL). Multi-URL text output joins rendered items (reports and `[ERROR] <url>: <error>` entries) with a single blank line in input order. Rules:
- Blocked: `robots.txt: blocked by antibot` and `Sitemap: blocked by antibot` (no suffixes); other page-dependent lines use `blocked by antibot`.
- Non-blocked robots: `found: false` (or `allowed: null`) renders `not found (crawl-delay: none)`; `found: true` renders `allowed`/`disallowed` for `Some(true)`/`Some(false)` or `unknown` if `allowed` is null, followed by ` (crawl-delay: <f64|none>)`.
- `JS required: unknown` is unreachable in practice (non-blocked is always `true`/`false`; blocked is `blocked by antibot`); it documents the `null`-without-blocking fallback. Other unexpected `null` options render as `none`.
- Rate limit missing fields render `none` inside the parentheses. When `login_wall` is `null` (blocked), `login available` renders `false`.

## Report contract

Clean-room JSON object (all keys always present; typed `Option<T>` serializes as `null` when absent):

```
{
  "url": str, "scanned_at": str (UTC RFC3339 via std.time.format_rfc3339(std.sys.Clock.wall())),
  "status": u16,
  "blocked": bool,
  "blocking": { "reason": str, "code": Option<str>, "ray_id": Option<str> } | null,
  "antibot": { "detected": bool, "name": Option<str>, "all": Vec<str> },
  "technology": Option<str>,              // framework name or "Static HTML"
  "js_required": Option<bool>,
  "api": { "detected": bool, "endpoints": Vec<str> } | null,
  "embedded_data": { "detected": bool, "sources": Vec<Source> } | null,
  "robots_txt": { "found": bool, "url": Option<str>, "allowed": Option<bool>, "crawl_delay": Option<f64> } | null,
  "sitemap": { "found": bool, "url": Option<str>, "urls": Vec<str>, "declared_in_robots": u64 } | null,
  "rate_limit": { "detected": bool, "limit": Option<str>, "remaining": Option<str>,
                  "reset": Option<str>, "retry_after": Option<str>, "policy": Option<str>,
                  "headers": Vec<HeaderEntry> },
  "login_wall": { "detected": bool, "type": Option<str>, "login_available": bool } | null,
  "proxy": Option<str>                    // server without credentials, null when no proxy
}
Source = { "type": str, "selector": str, "size": u64, "schema_types": Option<Vec<str>> }
HeaderEntry = { "name": str, "value": str }
```

`blocking` is `null` when not blocked; `antibot` and `rate_limit` are always computed objects (never `null`). Every listed key is always present; `Option<T>` serializes as `null`. When `blocked` is true, side requests are skipped and page-dependent fields (`technology`, `js_required`, `api`, `embedded_data`, `robots_txt`, `sitemap`, `login_wall`) are `null` in JSON and render as `blocked by antibot` in text; `blocking`, `antibot`, and `rate_limit` are still computed.

Per-detector malformed-input disposition (no detector ever fails the scan):
- `blocking`, `antibot`, `technology`, `js_check`, `login_wall`: always return a value; individual malformed JSON-LD/attribute strings are simply not matched.
- `embedded_data`: malformed JSON-LD or JSON blobs are skipped; a source with no valid JSON-LD `@type`s still reports `schema_types: null` or its parsed list; unreadable script text counts as empty.
- `api`: malformed JSON in `__NEXT_DATA__` is skipped; other sources still contribute; excluded domains/extensions and non-API-looking hosts are filtered.
- `rate_limit`: always an object; non-matching or non-text headers are ignored.
- `robots_txt` / `sitemap`: always objects when not blocked; missing/invalid robots or sitemaps yield their `found: false` form; invalid rules are ignored individually.

Canonical string values match scrapalyser verbatim:
- `blocking.reason`: `ip_banned`, `country_blocked`, `browser_signature`, `firewall_rule`, `rate_limited`, `js_challenge`, `captcha`, `access_denied`.
- `antibot.name` / `antibot.all`: `Cloudflare Turnstile`, `Cloudflare`, `DataDome`, `PerimeterX`, `Akamai`, `Kasada`, `Imperva`, `Fastly`, `AWS WAF`, `Sucuri`, `reCAPTCHA`, `hCaptcha`, or `Unknown / Custom antibot`.
- `technology`: `Next.js`, `Nuxt`, `React`, `Vue`, `Angular`, `Svelte`, `WordPress`, `Shopify`, `Drupal`, `Joomla`, `Wix`, `Webflow`, or `Static HTML`.
- `login_wall.type`: `http_401`, `redirect`, `form`, or `null`.
- `blocking.code`: Cloudflare error codes `1005`, `1006`, `1007`, `1008`, `1009`, `1010`, `1012`, `1015`, `1020`, or `null`.

## CLI contract

`scrapalyser <url> [url...] [--json] [--proxy URL] [--timeout SEC] [--workers N] [--save PATH] [--save-dir DIR] [--user-agent TEXT] [--allow-private-network] [--version] [--help]`; `SCRAPALYSER_PROXY` is used when `--proxy` is absent.

- `--json` prints a pretty JSON report (single URL: object; multiple URLs: array in URL order); otherwise prints the English text report(s). `--save` (single URL only) and `--save-dir` (multiple URLs only) are mutually exclusive; neither defaults to enabled. Each format written is the same as what would be printed for that URL: `--save` writes one file with the single report/text; `--save-dir` writes one file per input URL, each containing only that URL's report/object or text (not the full array). File names in `--save-dir` are `NNN_host.ext` where `NNN` is the 1-based URL index padded to 3 digits, `host` is the URL hostname with characters outside `[A-Za-z0-9.-]` replaced by `_` (`site` if none), and `ext` is `json` or `txt`; collisions append `_2`, `_3`, ….
- `--save PATH` (single URL only) / `--save-dir DIR` (multiple URLs only) are mutually exclusive; neither defaults to enabled. In `--save-dir`, file names are `NNN_host.ext` where `NNN` is the 1-based URL index padded to 3 digits, `host` is the URL hostname with characters outside `[A-Za-z0-9.-]` replaced by `_` (`site` if none), and `ext` is `json` or `txt`; collisions append `_2`, `_3`, …
- Defaults: `--timeout 30` (seconds, >0), `--workers 4` (≥1), `--user-agent` = vein's Chrome-like UA string from `apps/vein/options.blood`, proxy scheme `http` when omitted.
- `--allow-private-network` permits private/loopback addresses in all request phases: the initial URL, every redirect hop, and robots/sitemap side requests. Vein's `Guarded` resolver layer (ported from `apps/vein/visit.blood`) refuses private-origin targets when the flag is off; when the flag is on, `ssrf.env_allows_private_network()` logic applies and private targets are permitted. A per-URL `error` (exit 1) is only produced for invalid URLs or unrecoverable TLS failures, not for `--allow-private-network` interaction with side requests.
- `--help` and `--version` print to stdout and exit 0; `--version` prints `scrapalyser 0.1.0`.
- No `--engine`, `--headless`, `--screenshot`, or `--lang`.

## Deadlines, concurrency, error handling

- `--timeout` is a **per-URL** overall deadline for the page fetch plus side phase, enforced as one wall-clock deadline token (`deadline = start + timeout_ns`). The deadline starts when the URL’s worker actually begins the scan (not when the slot is allocated); if the remaining time is ≤0 no request is made and the URL produces a per-URL `error` result (`{"url": ..., "error": "timeout exceeded"` in JSON; `[ERROR] <url>: timeout exceeded` in text). Every `wire.Request.timeout` is set to `max(0, deadline - now)`, and side requests additionally cap at `min(remaining, 15s)`. `--workers` bounds concurrent URL scans via `scope(max_concurrency = workers)` + `fork`, preserving input URL order.
- Page fetch: max 20 redirects; body cap 100 MiB (enforced by `request.max_body` in `wire`, covering decoded bytes). Each URL gets a fresh, per-scan `net.CookieJar`; `wire.Client` may be shared across concurrent URL scans. Exceeding the cap, exceeding redirects, or a network/TLS/invalid-URL error produces a per-URL `error` result (`{"url": ..., "error": ...}` in JSON; `[ERROR] <url>: <error>` in text). `scan` is never called on a failed fetch, so `ScanInput.status` is always a real HTTP status.
- Side-request phase (skipped when blocked): `side.blood` fetches robots (`/robots.txt`, `/robot.txt`, ≤2 requests) then sitemap candidates in order: `declared[:10]` when robots declared sitemaps, the 5 usual paths when none are declared, or a bounded second pass over the 5 usual paths when all declared candidates failed validation (all 5 are fetched to keep the budget deterministic; only the first valid one is kept, in usual-path order, and it is the sole entry in `sitemap.urls`). Authoritative worst-case budget: ≤17 side requests per URL (2 + 10 + 5), each with a 2 KiB body peek (64 KiB when raw gzip is decompressed) and a 15s cap within the URL deadline. `sitemap_candidates` and `sitemaps` are always one-to-one: a failed fetch contributes `SidePage { url: candidate, status: 0, content_type: "", text: "", gzip_ok: false }` at the same index, so `pages.len() == candidates.len()`; `side.blood` owns fetch strategy/ordering, `sitemap.blood` owns only validity checks and result assembly.
- `wire` already decodes `Content-Encoding` (`gzip`, `deflate`, `br`, `zstd`). For a `.gz` URL or gzip content type where the bytes are **still raw gzip** (magic `0x1f 0x8b`), the CLI attempts `std.compress.gzip` decompression capped at 64 KiB of decoded text and sets `SidePage.gzip_ok = true`; already-decoded XML passes through unchanged (`gzip_ok = false`), and decompression failure yields `SidePage { text: "", gzip_ok: false }`, which `sitemap.is_valid` rejects. `sitemap.is_valid` inspects `SidePage.text` (first 2 KiB for `<urlset`, `<sitemapindex`, `<?xml`), `content_type`, URL suffix, and `gzip_ok` — never raw bytes. All side bytes are decoded to text via `std.text.from_utf8_lossy`.
- Side-request failures/timeouts degrade `robots_txt`/`sitemap` to `found: false` and never fail the URL.
- robots semantics: first 200 response with non-empty body from `/robots.txt` then `/robot.txt` is `found: true`; `allowed` is evaluated for `*` on the final URL's path+query using strongest matching pattern length (Allow wins ties, default `true` when no rule matches); `crawl_delay` is the first positive numeric `Crawl-delay` for `*` as `f64` (negative/invalid/duplicate lines ignored), or `null`; invalid UTF-8 uses lossy decoding. All other statuses/failures give `found: false`, `url: null`, `allowed: null`, `crawl_delay: null`.
- sitemap semantics: a `SidePage` is valid when status is 200 and either `gzip_ok` is true, or the URL ends in `.gz` / content type contains `gzip`, or its first 2 KiB contains `<urlset`, `<sitemapindex`, `<?xml`, or content type contains `xml`. `sitemap.urls` lists all validated candidates in fetch order, `url` is `urls[0]` or `null`, `found` is `!urls.is_empty()`, `declared_in_robots` is the passed `declared_count` from `side.blood` (`scan` trusts it and does not recount `Sitemap:` lines).
- `scanned_at` is captured once per URL at the start of that URL's scan (before the page fetch), via `std.time.format_rfc3339(std.sys.Clock.wall())`, and passed through to the `ScanInput`.
- Invalid CLI values (zero URLs, bad `--proxy` or `SCRAPALYSER_PROXY`, `--timeout <= 0`, `--workers < 1`, `--save` with multiple URLs, `--save-dir` with one URL, both `--save` and `--save-dir`, unknown flags) print a message to stderr and exit 2. `--save`/`--save-dir` create a nonexistent parent/target directory with `std.sys.Fs.create_dir`; write failures exit 1.
- Concurrent scans write into preallocated indexed slots (`Vec<Option<OutputItem>>`), then `main.blood` reads the slots in URL order to render and save, so output order is deterministic regardless of fork completion order.
- A failed URL does not stop other URLs. Exit 0 if all URLs succeeded, 1 if any URL had an `error` or a `--save`/`--save-dir` write failed.
- Proxy passwords are redacted from all error messages and reports (`Proxy.hide` equivalent) and never included in the `proxy` field.

## Best-effort parsing on hostile input

- HTML is parsed with vein's WHATWG parser; malformed markup cannot trap.
- Malformed JSON-LD, `__NEXT_DATA__`, or `window.*` blobs are skipped by that detector only.
- Header/cookie names are lowercased for matching; invalid or oversized headers are ignored rather than trapping.
- Visible-text calculations exclude `script`, `style`, `noscript`, `template`.

## Testing

- Port fixture cases from `tests/test_detectors.py`, `test_blocking.py`, `test_robots.py` into `apps/scrapalyser/testdata/` (small HTML/robots/header fixtures vendored as `.blood` constants or files read via `MemFs`), and write `*_tests.blood` next to each `pkg/scrapalyser` module. No network required for unit tests. Include cases for gzip sitemap decompression + size cap, duplicate/conflicting robots rules, and non-UTF8/invalid header bytes.
- `apps/scrapalyser` tests: option/proxy parsing, redaction, report rendering, multi-URL ordering, and local HTTP server integration (page + robots.txt + sitemap + redirect + blocking headers) using `--allow-private-network`.
- Finish gate: `blood check` + `blood lint pkg/scrapalyser apps/scrapalyser` clean for new members (baseline advice from vendored `pkg/regex`/`pkg/verify` is expected and not part of this gate), `blood test` passing. A live comparison of reports against Python scrapalyser on a handful of public sites is a non-blocking manual sanity check (not a test task), since public sites change and require network access.

## Explicitly out of scope

- `--engine`, `--headless`, `--screenshot`, `--lang` and all Playwright/Chrome code paths.
- TLS fingerprint impersonation beyond vein's OpenSSL client; browser-grade JS execution and DOM rendering.
