# Changelog

## Unreleased

### Scanning
- Platform APIs: on Shopify, WordPress, WooCommerce, Ghost, Drupal and Squarespace, the public
  JSON API is tried, and when it answers the verdict is `platform_api` ("use the platform API"),
  naming the endpoint. Ghost and Squarespace are new technologies.

### Security
- Through an HTTP or `socks5h` proxy, a name that cannot be looked up locally is refused instead
  of passed to the proxy, which might resolve it to an internal address.
- Integration tests for redirects into the private network: a public page redirecting to the cloud
  metadata address (plain or as IPv6), and robots.txt and sitemaps that do.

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
