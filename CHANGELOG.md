# Changelog

## Unreleased

### Faster side phase
- The OpenAPI spec hunt runs in waves of eight probes and stops early: a found spec or a 429 ends
  it, and so do eight empty addresses (404, 410 or a failed request) in a row, since the
  conventional paths are ordered likeliest first. An address that answers with a page, a login or a
  redirect keeps the hunt going. The report's `openapi.checked` says how many addresses were tried.
  Scans of sites without a spec at a conventional path get faster (measured 602 vs 643 ms on
  wikipedia.org, 258-295 vs 361-371 ms on github.com); discovery is unchanged.

### Config and doctor
- A config file at `$XDG_CONFIG_HOME/sitescry/config.toml` (or `~/.config/sitescry/config.toml`;
  `$SITESCRY_CONFIG` names another) sets defaults for `proxy`, `timeout`, `workers`, `user_agent`,
  `allow_private_network`, `engine`, `respect_robots`, `fail_if_blocked`, `ndjson` and `cookies`.
  Unknown keys, duplicate keys, tables and values of the wrong type are refused with a line number.
  `SITESCRY_*` environment variables override the file, and command line flags override both.
- `sitescry doctor` checks the machine: `config` (the file reads), `browser` (Python 3.11+,
  Playwright and Chrome, for `--engine auto` and `--browser`), `network` (a public HTTPS page
  answers, through the proxy when one is set) and `proxy` (the setting parses). `--check` runs only
  the named checks, `--strict` (or a named check that fails) makes the exit status 1, and `--json`
  prints the checks as JSON.

### Agents
- `install.sh --all` gives every coding agent on the machine the skill and the MCP server: Claude
  Code, Codex, Gemini CLI (with their own `mcp add` commands, or their config files when the
  command is missing), Cursor, GitHub Copilot and Kiro, plus the shared `~/.agents/skills` read by
  OpenCode, Windsurf/Devin, Goose, Cline, Roo Code and others. `--agent NAME` does one.
- `--agents-md FILE` adds a short sitescry section to an AGENTS.md-style file.
- Config files are backed up before they change; an existing sitescry entry, or a file with
  comments, is left alone. Commands that install.sh runs no longer read its standard input, which
  under `curl | sh` is the rest of the script.

## v0.3.0

### Pages (from Vein 0.7.0 and 0.8.0)
- `fetch` and `parse` take `--main-content`: menus, side bars, headers and footers are left out, by
  what HTML and ARIA say about the parts of a page. For text, JSON, Markdown and accessibility. The
  MCP `fetch` tool takes `main_content`.
- `fetch --accept-markdown` (with Markdown output) asks the site for Markdown of its own, and asks
  again for HTML when it has no such page (a 4xx other than 401, 407 and 429).
- Text that an inline style hides is left out of text, JSON, Markdown and accessibility, unless a
  reader can open it (a closed section, a tab, an answer under its question) or such boxes hold most
  of the text. `--select` prints what it names, hidden or not.
- Verification pages are recognised by their structure (Cloudflare, HUMAN, Imperva and DataDome
  markers, Cloudflare's challenge script on a short page), not only `#challenge-form`. A page whose
  words only sound like a check gets a warning. When a site refuses `fetch` (403, 503, antibot or
  verification), the message says that `fetch --browser` may help, if nothing the user set would be
  lost in Chrome. The Chrome helper waits for the same markers to go.
- Control characters from a page or a server can no longer change a terminal's colours or fake a
  prompt: text, Markdown, links, messages and the scan's text report get a space for each, JSON
  escapes U+007F to U+009F as well, and HTML loses them only when standard output is a terminal.
- Cookies with bytes outside ASCII are sent back as browsers do, and a redirect to an address with
  such bytes is followed with them written as `%XX`.
- `fetch --respect-robots` allows nothing at a site whose robots.txt cannot be read (a 5xx or no
  answer), as RFC 9309 says, and names the reason. A missing robots.txt still allows everything.
- The HTTP client reads a `Retry-After` too large for a number as a very long pause, not as none.
- Scans and the MCP server keep a host's addresses for a minute, as Chrome does. Only addresses that
  passed the private-network guard are kept.

### Build
- Built with Blood 0.0.30 (was 0.0.24). The vendored `pkg/wire` asks for `std.os.Libc` where it
  makes a descriptor from a number, and `pkg/verify/conform.blood` is Blood 0.0.30's. Building for
  Apple silicon now needs Clang 18+ or Apple Clang 17+.
- The vendored Brotli package is `vein_brotli`, as in Vein 0.8.0, so that it can be linked beside
  Blood's own `brotli`.

### Releases
- The Linux binary is built for any x86-64 processor (`BLOOD_CPU=generic`); Blood's default needed
  AVX2.

### Agents
- An agent skill, `skills/sitescry`: when to scan a site, what to do for each verdict, the
  commands and MCP tools, and the report fields to read (`references/report.md`). Release
  archives carry it.
- `install.sh` installs the release binary for Linux x86-64 or Apple silicon after checking its
  SHA-256, and with `--skill` or `--claude` the skill and the MCP server in Claude Code. CI tests it
  against a local stand-in for GitHub releases (`tools/install-test.sh`), and checks that the skill
  names every MCP tool the binary serves.

## v0.2.0

### Renamed to sitescry
- The tool is now **sitescry**: the binary, the help and version output, the MCP server's name,
  the release archives (`sitescry-vX.Y.Z-...tar.gz`) and the source folders (`pkg/sitescry`,
  `apps/sitescry`, entry `sitescryapp.main`). It began as a Blood port of the Python scrapalyser,
  and has grown well past it.
- `$SITESCRY_PROXY` and `$SITESCRY_BROWSER_HELPER` replace `$SCRAPALYSER_PROXY` and
  `$SCRAPALYSER_BROWSER_HELPER`; the old names are still read when the new ones are unset.
- The README is rewritten around what the tool does now.

### Build
- Built with Blood 0.0.24 (was 0.0.23): CI and the release workflow install the version pinned
  in `workspace.blood`. The vendored `pkg/h2` copies two static HPACK buffers that 0.0.24's
  stricter borrow check refused to hand out as views.

### Scanning
- Platform APIs: on Shopify, WordPress, WooCommerce, Ghost, Drupal and Squarespace, the public
  JSON API is tried, and when it answers the verdict is `platform_api` ("use the platform API"),
  naming the endpoint. Ghost and Squarespace are new technologies.
- robots.txt names the path it judged and the rule that decided it: `allowed for / (crawl-delay:
  2.0)`, `disallowed for /private/notes by Disallow: /private`. JSON gains `robots_txt.path` and
  `robots_txt.rule`.
- Antibot: Wordfence is new. DataDome (Server header, captcha-delivery.com, its `dd` page
  object), HUMAN (renamed from PerimeterX; px-cloud and px-cdn hosts, Press & Hold), Imperva
  (reese84, the Incapsula resource script, incident pages) and Sucuri (Cloudproxy server,
  challenge cookie, block page) read more of their markers, including iframe sources and block
  page text.
- Block reasons from vendor pages: DataDome's interstitial and hard block, Sucuri's country
  block and JavaScript challenge, Wordfence's block and rate limit.
- Block page fixtures in `apps/scrapalyser/testdata/blockpages`, checked by the integration
  test, with a script to capture real ones.
- Sitemap depth: how many URLs the first sitemap holds (an index's first child for an index, with
  the number of sitemaps it lists), its newest `<lastmod>`, and whether that is over a year old.
  Sitemaps are read up to 8 MiB (16 MiB decompressed) to count; past that the count is
  "at least". New text line `Sitemap contents:`; JSON `sitemap.url_count`,
  `url_count_complete`, `sitemap_count`, `newest_lastmod`, `stale`.
- A meta refresh of 5 seconds or less is followed like a redirect (`via: "meta_refresh"` on the
  hop). A slower one, or a script that sets the location on a page with little text, is reported
  as `client_redirect` and leads the verdict: "this page is a bounce: it sends the browser to ...,
  so fetch that address instead". A bounce to an address only its script works out needs JS
  rendering.
- A 429 with a `Retry-After` of 10 seconds or less is waited out and the page asked for again,
  once (`retry` in JSON). A 429 to robots.txt or a sitemap stops the scan's other side requests
  to that site (`side_rate_limited`), and the verdict says to pace requests.
- `--respect-robots`: `fetch` refuses, and `--search` skips, a page that robots.txt disallows.

- Documented APIs: when no platform API answers, the conventional OpenAPI and Swagger addresses
  (`/openapi.json`, `/swagger.json`, `/v3/api-docs` and 17 more) are tried all at once. A spec that
  answers makes the verdict `platform_api` ("use the documented API: an OpenAPI spec answers at
  ..."), with its version. Text line `OpenAPI:`, JSON `openapi: {found, url, version, checked}`. A
  429 from them stops the side requests like any other.

### Scans
- `--repeat N` scans each page N times, a second apart (the repeats fetch the page only), and
  reports whether the answer holds: `Repeat: 3 scans, blocked 2/3, verdict unstable (...)`, JSON
  `repeat: {runs, blocked, statuses, strategies, stable}`. Blocked some of the time leads the
  verdict and makes it `residential_ip`: the site judges requests one by one.
- The text report's embedded data names each source's selector, rounded size and JSON-LD schema
  types: `JSON-LD (schema.org) in script[type="application/ld+json"] (~21 KB; ItemList,
  BreadcrumbList)`.

### Proxies
- `--proxy` and `$SCRAPALYSER_PROXY` take the shapes providers hand out: `USER:PASS@HOST:PORT`,
  `HOST:PORT:USER:PASS` and `HOST:PORT`, with or without a scheme. The host starts after the last
  `@`, so a password may hold `@` and `:`.
- A proxy that answers 407 is reported as "the proxy refused the credentials (407)", or that it
  wants them when none were given; a SOCKS proxy that refuses the login says so too.
### Engines
- `--try-browser` (`--engine auto`) opens the page in Chrome when the plain fetch is blocked or
  the page needs JavaScript, and `--engine browser` every time. Each try is in the report
  (`attempts: [{engine, status, passed, blocking, note}]`, text line `Engines:`), and Chrome's
  result decides the verdict: through where the plain fetch was refused is `js_rendering`, refused
  too is `residential_ip`, a captcha in Chrome is `blocked`. The MCP `scan` tool takes `engine`.
- The XHR and fetch calls the page makes in Chrome go in `observed_api` (text line `Observed
  API:`), its own site first; first-party JSON endpoints are named in the verdict.
- `--screenshot FILE` saves Chrome's window, in a scan with Chrome and with `fetch --browser`.
- Each call in `observed_api` has a `kind`: `same_site` (by registrable domain or brand, the
  redirect chain included), `data_backend` (a hosted search backend such as Algolia, queried from
  the browser with a public key), `third_party` or `tracker`. Trackers are counted in the text line,
  not listed. `replay_headers` and `replay_query` name the public keys the page sent on every call
  to that host, which a direct call has to send too; their values stay out of the report.
- In Chrome, once the page has shown a JSON API of its own, its tabs and buttons are clicked so
  that lazy parts load and their calls are seen. Nothing navigates away, submits a form or touches
  a check.

### fetch --browser
- The Chrome helper is built into the binary and run with `python3 -c`: the binary alone is
  enough, with no `scrapalyser-browser.py` beside it. `$SCRAPALYSER_BROWSER_HELPER` still names
  another copy to run.

### Releases
- An Apple silicon macOS binary (`macos-arm64`) beside the Linux one, built on a macOS runner with
  OpenSSL linked statically. CI builds and tests it on every push.

### Security
- Through an HTTP or `socks5h` proxy, a name that cannot be looked up locally is refused instead
  of passed to the proxy, which might resolve it to an internal address.
- Integration tests for redirects into the private network: a public page redirecting to the cloud
  metadata address (plain or as IPv6), and robots.txt and sitemaps that do.

### Output
- `--urls-from FILE` (or `-` for standard input) scans a list of URLs, and `--ndjson` prints each
  report as one line of JSON as soon as its URL is done.
- `schema_version` (now 1) opens every JSON report and error. It goes up when a field is renamed
  or removed or changes meaning.

## v0.1.0

The first release of the Blood port of scrapalyser.

### Scanning
- Detects blocking (with the reason, Cloudflare error code and ray ID), antibot products, CDNs,
  technology, JavaScript-only pages, API endpoints, embedded data, robots.txt, sitemaps, rate
  limits and login walls, from one fetch with browser-like headers and no JavaScript.
- A verdict: `static fetch OK`, `needs JS rendering`, `needs residential IP` or
  `blocked, don't bother`, with the reasons.
- CDN presence (Cloudflare, Akamai, CloudFront, Fastly) is reported apart from antibot
  protection, which is named only on a challenge, a mitigation header, bot-manager cookies or a
  block.
- Final URL, each redirect, and response and first-byte times.
- Sitemaps: what each declared sitemap answered, and the first file of a sitemap index.
- Technology signatures read in context (attributes, ids, classes, scripts), with MediaWiki.
- `--search QUERY` finds the site's own search (OpenSearch, schema.org, a form or the
  platform's path) and lists its result links, from the result list only.
- `--fail-if-blocked` exits 3 when a page is blocked, for pipelines.
- `--cookie` and `--cookies` (a browser export or cookies.txt) for pages behind a login.
- Text or JSON output, several URLs at once, proxies, and a private-network guard.

### Pages
- `fetch` and `parse` print one page as HTML, text, links, JSON, Markdown or the
  accessibility tree, as Vein does.
- `fetch --browser` opens the page in Chrome through Vein's helper, for pages that need
  JavaScript (needs Python 3.11+, Playwright and Chrome).

### Agents
- `scrapalyser mcp`: `scan`, `search` and `fetch` as Model Context Protocol tools.
