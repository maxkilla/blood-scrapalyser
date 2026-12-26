# Test data

`integration.sh` builds the CLI and checks it end to end against `site_server.py`, a small local
site (redirects, cookies, robots.txt, sitemaps including a raw gzip one, a Cloudflare block page and
slow pages for concurrency). It needs `blood` and `python3`.

The detector fixtures in `pkg/scrapalyser/*_tests.blood` are ported from
[codesme34/scrapalyser](https://github.com/codesme34/scrapalyser) at
`df095d85b525b9ef5401b63c28997f78c8210b52` (`tests/test_detectors.py`, `test_blocking.py`,
`test_robots.py`), MIT License, Copyright (c) 2026 alex34500.
