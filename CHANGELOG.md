# Changelog

## Unreleased

### Scanning
- A meta refresh of 5 seconds or less is followed like a redirect (`via: "meta_refresh"` on the
  hop). A slower one, or a script that sets the location on a page with little text, is reported
  as `client_redirect` and leads the verdict: "this page is a bounce: it sends the browser to ...,
  so fetch that address instead". A bounce to an address only its script works out needs JS
  rendering.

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
