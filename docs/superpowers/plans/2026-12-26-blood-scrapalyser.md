# Blood Scrapalyser Implementation Plan

> **For agentic workers:** REQUIRED: Use superpowers:subagent-driven-development (if subagents available) or superpowers:executing-plans to implement this plan. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Rewrite `codesme34/scrapalyser` as a Blood-native scanner inside the vein workspace: a pure `pkg/scrapalyser` detector library and a `apps/scrapalyser` CLI using vein's `wire`/`net`/`html`/`dom`/`encoding` — no Chrome/Playwright, full detector parity, clean-room English CLI and report.

**Architecture:** `pkg/scrapalyser` (`caps: []`) holds `ScanInput`/`Report` models, detector modules, `scan()` orchestration, and the text renderer. `apps/scrapalyser` owns option/proxy parsing, `wire.Client` page/robots/sitemap fetching with one per-URL deadline, bounded concurrency, JSON/text rendering, saving, and exit codes. Normative parity source is `codesme34/scrapalyser` at `df095d85b525b9ef5401b63c28997f78c8210b52`; the design spec is `docs/superpowers/specs/2026-12-26-blood-scrapalyser-design.md`.

**Tech Stack:** Blood 0.0.23 (`~/Repos/vein` workspace), vein packages `dom`, `html`, `encoding`, `net`, `wire`, `ssrf`, `selectors`, vendored `pkg/regex`, `pkg/verify`; `std.json`, `std.text`, `std.time`, `std.compress.gzip`, `std.sys.{Fs,Stdio,Env,Clock,Host}`, `scope`/`fork` tasks.

**Conventions:** every file starts with its `namespace` (`scrapalyser` for library, `scrapapp` for the CLI). Data tables are ported verbatim from the pinned upstream files under `/tmp/scrapalyser` (copy them, do not paraphrase); exact upstream paths are listed per task. Run commands from `~/Repos/vein`.

---

## Chunk 0: Baseline commit

### Task 0: Commit the Blood 0.0.23 port, vendored packages, and spec

> Done in this repository by vendoring the vein packages at 69159ebe (dom, html with its dom dep, encoding, net, selectors, ssrf, wire, brotli, h2). `blood check` passes and the html tests pass 95/95. `vein.main` is not part of this repository; it was built separately from the same vein commit.

**Files:**
- Modified: `workspace.blood`, `README.md`, `docs/DESIGN.md`, `pkg/html/package.blood`, `pkg/wire/{package.blood,native.blood,wait.blood,lookup.c}`
- Added: `pkg/regex/`, `pkg/verify/`, `docs/superpowers/specs/2026-12-26-blood-scrapalyser-design.md`, `docs/superpowers/plans/2026-12-26-blood-scrapalyser.md`

- [x] **Step 1: Verify the baseline builds and checks**

Run: `cd ~/Repos/vein && blood check && blood test pkg/html && blood build vein.main -o /tmp/vein-bin`
Expected: `ok: check`; html tests `passed=95 failed=0 refused=0`; `ok: built vein.main -> /tmp/vein-bin`.

- [x] **Step 2: Commit**

```bash
cd ~/Repos/vein
git add workspace.blood README.md docs/DESIGN.md pkg/html/package.blood pkg/wire pkg/regex pkg/verify docs/superpowers
git commit -m "chore: port vein workspace to Blood 0.0.23 on macOS and add scrapalyser design"
```

---

## Chunk 1: Pure library foundation, blocking, antibot

### Task 1: Package skeleton, model types, DOM helpers

**Files:**
- Create: `pkg/scrapalyser/package.blood`
- Create: `pkg/scrapalyser/model.blood`
- Create: `pkg/scrapalyser/dom_util.blood`
- Test: `pkg/scrapalyser/model_tests.blood`

- [x] **Step 1: Create `pkg/scrapalyser/package.blood`**

```blood
Package {
    name: "scrapalyser"
    caps: []
    deps: [
        Dep { name: "dom" }
        Dep { name: "html" }
        Dep { name: "regex" }
        Dep { name: "selectors" }
    ]
}
```

- [x] **Step 2: Create `pkg/scrapalyser/model.blood`**

```blood
namespace scrapalyser

pub const BLOCKED: str = "blocked by antibot"

@derive(std.Json)
pub struct HeaderEntry { pub name: str, pub value: str }

@derive(std.Json)
pub struct Source {
    @std.Json(rename: "type") pub kind: str
    pub selector: str
    pub size: u64
    pub schema_types: Option<Vec<str>>
}

@derive(std.Json)
pub struct ApiInfo { pub detected: bool, pub endpoints: Vec<str> }

@derive(std.Json)
pub struct EmbeddedDataInfo { pub detected: bool, pub sources: Vec<Source> }

@derive(std.Json)
pub struct AntibotInfo { pub detected: bool, pub name: Option<str>, pub all: Vec<str> }

@derive(std.Json)
pub struct BlockingInfo { pub reason: str, pub code: Option<str>, pub ray_id: Option<str> }

@derive(std.Json)
pub struct RateLimitInfo { pub detected: bool, pub limit: Option<str>, pub remaining: Option<str>, pub reset: Option<str>, pub retry_after: Option<str>, pub policy: Option<str>, pub headers: Vec<HeaderEntry> }

@derive(std.Json)
pub struct LoginWallInfo { pub detected: bool, @std.Json(rename: "type") pub kind: Option<str>, pub login_available: bool }

@derive(std.Json)
pub struct RobotsInfo { pub found: bool, pub url: Option<str>, pub allowed: Option<bool>, pub crawl_delay: Option<f64> }

@derive(std.Json)
pub struct SitemapInfo { pub found: bool, pub url: Option<str>, pub urls: Vec<str>, pub declared_in_robots: u64 }

@derive(std.Json)
pub struct Report {
    pub url: str, pub scanned_at: str, pub status: u16, pub blocked: bool
    pub blocking: Option<BlockingInfo>, pub antibot: AntibotInfo
    pub technology: Option<str>, pub js_required: Option<bool>
    pub api: Option<ApiInfo>, pub embedded_data: Option<EmbeddedDataInfo>
    pub robots_txt: Option<RobotsInfo>, pub sitemap: Option<SitemapInfo>
    pub rate_limit: RateLimitInfo, pub login_wall: Option<LoginWallInfo>, pub proxy: Option<str>
}

pub struct SidePage { pub url: str, pub status: u16, pub content_type: str, pub text: str, pub gzip_ok: bool }
pub struct ScanInput { pub url: str, pub final_url: str, pub scanned_at: str, pub status: u16
    pub headers: Vec<(str, str)>, pub cookies: Vec<(str, str)>, pub html: str, pub tree: dom.DomTree
    pub robots: Option<SidePage>, pub sitemap_candidates: Vec<str>, pub sitemaps: Vec<SidePage>, pub sitemap_declared_count: u64 }

pub fn first_value(pairs: Vec<(str, str)>, name: str) -> Option<str> { ... }
pub fn has_name(pairs: Vec<(str, str)>, name: str) -> bool { ... }
```

- [x] **Step 3: Create `pkg/scrapalyser/dom_util.blood`**

Helper functions: `elements`, `element_attr`, `is_hidden_tag`, `visible_text`, `text_of`, `contains_ci`.

- [x] **Step 4: Write failing tests `pkg/scrapalyser/model_tests.blood`**

Tests for JSON contract, visible text skipping, element helpers, header helpers.

- [x] **Step 5: Run tests, expect compile failure for missing modules**

Run: `blood check pkg/scrapalyser` then `blood test pkg/scrapalyser`.
Expected: `passed=2 failed=0 refused=0`.

- [x] **Step 6: Commit**

```bash
git add pkg/scrapalyser
git commit -m "feat(scrapalyser): add pure model and DOM helpers"
```

### Task 2: Blocking detector

**Files:** Create `pkg/scrapalyser/blocking.blood`, `pkg/scrapalyser/blocking_tests.blood`. Port from `/tmp/scrapalyser/scrapalyser/blocking.py`.

- [x] **Step 1: Write failing tests** covering 403/429 blocks, CF `cf-mitigated: challenge`, strong markers, Akamai reference, weak markers, `diagnose` mapping.

- [x] **Step 2: Implement `blocking.blood`** — port constants and logic from upstream `scrapalyser/blocking.py`.

- [x] **Step 3: Run** `blood test pkg/scrapalyser`, commit `feat(scrapalyser): port blocking detection and diagnosis`.

### Task 3: Antibot detector

**Files:** Create `pkg/scrapalyser/antibot.blood`, `pkg/scrapalyser/antibot_tests.blood`. Data from `/tmp/scrapalyser/scrapalyser/modules/antibot.py`.

- [x] **Step 1: Write failing tests** for all 12 vendors, stacking, ordering, custom header, suspicious cookies + obfuscated script.

- [x] **Step 2: Implement `antibot.blood`** — port SIGNATURES, CUSTOM_ANTIBOT_HEADERS, SUSPICIOUS_COOKIE_PATTERN from upstream.

- [x] **Step 3: Run** `blood test pkg/scrapalyser`, commit `feat(scrapalyser): port antibot signature detection`.

---

## Chunk 2: Remaining pure detectors

Tasks 4-9 follow TDD: write fixture tests, run `blood test pkg/scrapalyser`, implement module, rerun tests, commit.

- [x] Task 4: Technology (`technology.blood`) — port 12 signatures.
- [x] Task 5: JS required (`js_check.blood`) — count scripts, visible text < 500, SPA mount IDs.
- [x] Task 6: Embedded data (`embedded_data.blood`) — JSON-LD, script IDs, window vars, Next Flight.
- [x] Task 7: API endpoints (`api.blood`) — CSP, `__NEXT_DATA__`, inline patterns, domain exclusion.
- [x] Task 8: Rate limit (`rate_limit.blood`) — 12-entry HEADERS map.
- [x] Task 9: Login wall (`login_wall.blood`) — 401, redirect, form, login available.

---

## Chunk 3: Robots, sitemaps, scan, text report

### Task 10: Robots evaluation (`robots.blood`)

- [x] Tests: `Sitemap:` parsing, `*` rules, `Crawl-delay`, empty/absent robots.
- [x] Implementation: `declared_sitemaps`, `evaluate` returning `RobotsInfo`.
- [x] Run tests, commit `feat(scrapalyser): add robots.txt evaluation`.

### Task 11: Sitemap evaluation (`sitemap.blood`)

- [x] Tests: valid XML, `.gz` validity, placeholder status 0, `urls` order.
- [x] Implementation: `is_valid`, `evaluate` with one-to-one candidate/page pairing.
- [x] Run tests, commit `feat(scrapalyser): add sitemap validation`.

### Task 12: Scan orchestration (`scan.blood`)

- [x] Tests: non-blocked fills all fields; blocked nulls page-dependent fields; `scanned_at` echoed.
- [x] Implementation: `scan(input: ScanInput) -> Report` with blocking check, detector orchestration, robots/sitemap.
- [x] Run tests, commit `feat(scrapalyser): assemble reports in scan`.

### Task 13: Text report (`text.blood`)

- [x] Tests: full report rendering, blocked `blocked by antibot` format; `unknown`/`none` for null options.
- [x] Implementation: `render(report: Report) -> str` following the spec's Text report layout.
- [x] Run tests, commit `feat(scrapalyser): render English text reports`.

---

## Chunk 4: CLI app

### Task 14: Package skeleton and options (`options.blood`)

- [x] `package.blood`, `options.blood`, `options_tests.blood`.
- [x] `Options` struct with `urls`, `json`, `proxy`, `timeout_s`, `workers`, `save`, `save_dir`, `user_agent`, `allow_private`.
- [x] `parse(args) -> Command` with `--json`, `--proxy`, `--timeout`, `--workers`, `--save`, `--save-dir`, `--user-agent`, `--allow-private-network`, `--version`, `--help`.
- [x] Run tests, commit `feat(scrapalyser): add CLI options and proxy parsing`.

### Task 15: Page fetch (`fetch.blood`)

- [x] `Fetched` struct, `FetchError`, `fetch(client, deadline_ns, o, url) -> Fetched`.
- [x] `Guarded` resolver layer from `apps/vein/visit.blood`.
- [x] Header collection, cookie jar, `read_all`, `html.parse_html`, `tree` snapshot.
- [x] Proxy password redaction (`Proxy.hide`).
- [x] Run tests, commit `feat(scrapalyser): page fetch`.

### Task 16: Side phase (`side.blood`)

- [x] `side_phase(client, deadline_ns, o, origin_url) -> SideResults`.
- [x] Robots fetch (`/robots.txt`, `/robot.txt`), sitemap candidates (`declared[:10]` or 5 usual paths), gzip handling.
- [x] 17 max side requests, 15s cap, 2 KiB peek, 64 KiB gzip decompression.
- [x] Run tests, commit `feat(scrapalyser): side phase`.

### Task 17: Render and save (`render.blood`)

- [x] `OutputItem { Report, Error }`, `render_json`, `render_text`, `save(path, content)`.
- [x] File name helper `out_name(index, url, ext)`.
- [x] Run tests, commit `feat(scrapalyser): render and save`.

### Task 18: Main wiring (`main.blood`) + integration tests

- [x] `main.blood`: parse args, open `wire.Client`, `scope(max_concurrency = workers)` + `fork`, stamp `report.proxy`, render, save, print, exit code.
- [x] Integration tests with local HTTP server or vein test rig.
- [x] Run `blood test apps/scrapalyser`, commit `feat(scrapalyser): wire CLI with fetch, side phase, rendering and concurrency`.

---

## Chunk 5: Verification and finish gate

### Task 19: Cross-check fixtures and live comparison

- [x] Ensure ported fixture cases from `/tmp/scrapalyser/tests/test_detectors.py`, `test_blocking.py`, `test_robots.py` exist as Blood tests.
- [x] Build `blood build scrapapp.main -o /tmp/scrapalyser`.
- [x] Manual comparison of live reports against Python scrapalyser on a few public sites (non-blocking sanity check). Matt ran the live scans on his machine on Dec 26 (example.com, nextjs.org, Wikipedia, quotes.toscrape.com/js and others). Two detector misses turned up and are fixed with regression tests: Angular reported on MediaWiki, and JS required missed on an inline-script shell.

### Task 20: Finish gate

- [x] Run `blood check`, `blood lint pkg/scrapalyser apps/scrapalyser`, `blood test pkg/scrapalyser` and `blood test apps/scrapalyser` (all pass, 0 refused).
- [x] Build binary `blood build scrapapp.main -o /tmp/scrapalyser`.
- [x] Commit final, e.g. `feat(scrapalyser): complete Blood scrapalyser rewrite`.
