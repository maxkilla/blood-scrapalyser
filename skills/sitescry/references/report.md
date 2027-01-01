# sitescry JSON report: fields an agent reads

Scan output (`sitescry URL --json`, MCP `scan`). `schema_version` goes up only when a field is
renamed, removed or changes meaning. An error report is `{"schema_version", "url", "error"}`.

| Field | What it holds | Use it for |
|---|---|---|
| `verdict.strategy` | `platform_api`, `static_fetch`, `js_rendering`, `residential_ip`, `blocked` | The decision |
| `verdict.reasons[]` | Plain-words reasons, most important first | What to tell the user |
| `status`, `final_url`, `redirects[]` | The page's HTTP status and where redirects ended | Fetch `final_url`, not the original |
| `blocked`, `blocking` | `blocking.reason` (`captcha`, `js_challenge`, `firewall_rule`, `ip_banned`, `country_blocked`, `rate_limited`, `access_denied`, ...), vendor `code`, `ray_id` | Why it was refused |
| `antibot` | `name`, `all[]` | Which bot protection; a CDN alone is in `cdn[]`, not here |
| `technology` | Next.js, Shopify, WordPress, ... | Picking a parser |
| `platform_api` | `platform`, `endpoints[]` of `{label, url, status, works, problem}`, `notes[]` | The API to call when `works` |
| `openapi` | `found`, `url`, `version`, `checked` | A documented API spec to read |
| `embedded_data.sources[]` | `{type, selector, size, schema_types}` | `fetch --select SELECTOR --dump content` to get the JSON |
| `api.endpoints[]` | API URLs written in the page's scripts | Candidates to try directly |
| `js_required` | Whether the HTML is a script-drawn shell | Confirms `js_rendering` |
| `client_redirect` | A slow meta refresh or JavaScript bounce: `kind`, `target`, `delay_s` | Fetch the target instead |
| `robots_txt` | `found`, `allowed`, `path`, `rule`, `crawl_delay` | Whether and how fast |
| `sitemap` | `found`, `url`, `urls[]`, `url_count`, `checked[]` | A page list without crawling |
| `rate_limit` | `detected`, `limit`, `remaining`, `reset`, `retry_after`, `policy` | Pacing |
| `side_rate_limited` | robots/sitemap answered 429, so they were skipped | Missing, not negative |
| `login_wall` | `detected`, `type`, `login_available` | Needs the user's account |
| `attempts[]` | `{engine, status, passed, blocking, note}` per engine (`static`, `browser`) | Did Chrome run, and did it pass |
| `observed_api[]` | Chrome's XHR/fetch calls: `{method, url, status, content_type, first_party, kind, replay_headers, replay_query}`; `kind` is `same_site`, `data_backend`, `third_party` or `tracker` | JSON endpoints to call without a browser; key names only, never values |
| `search` | `outcome`, `source`, `search_url`, `results[]` of `{title, url}`, `tried[]`, `error` | Only with `--search` / MCP `search` |
| `repeat` | With `--repeat N`: `runs`, `blocked`, `statuses[]`, `strategies[]` | Intermittent blocks |
| `screenshot` | Path of the PNG `--screenshot` wrote | Showing the user a block page |
