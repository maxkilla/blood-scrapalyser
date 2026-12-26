# scrapalyser

CLI tool to scan web pages and report what a scraper would encounter: antibot protection,
blocking, technology, JavaScript, API endpoints, embedded data, robots.txt, sitemaps, rate
limits and login walls.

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
/tmp/scrapalyser <url> [url...] [options]
```

## Flags

From `USAGE`:

| Flag | Description |
|------|-------------|
| `--json` | Print JSON instead of the text report |
| `--search QUERY` | Find the site's own search and run QUERY through it; results go in the report |
| `--proxy URL` | Send requests through a proxy (`$SCRAPALYSER_PROXY` env var) |
| `--timeout SEC` | Time limit for each URL, page and side requests (default: 30) |
| `--workers N` | URLs scanned at the same time (default: 4) |
| `--save PATH` | Write the report of a single URL to PATH |
| `--save-dir DIR` | Write one report per URL into DIR |
| `--user-agent TEXT` | User-Agent header (default: a Chrome-like one) |
| `--allow-private-network` | Allow private and loopback addresses |
| `--version` | Print the version |
| `--help` | Print this help |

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

## Proxy and private-network behaviour

- If `--proxy` is set, requests go through the specified proxy.
- Otherwise, `$SCRAPALYSER_PROXY` environment variable is used if set.
- `--allow-private-network` allows resolving private/loopback addresses.
- Without the flag, private addresses (e.g. `127.0.0.1`) are rejected.

## Running tests

```bash
blood check
blood lint pkg/scrapalyser apps/scrapalyser
blood lint --dead --entry scrapapp.main pkg/scrapalyser apps/scrapalyser
blood test pkg/scrapalyser apps/scrapalyser
sh apps/scrapalyser/testdata/integration.sh
```
