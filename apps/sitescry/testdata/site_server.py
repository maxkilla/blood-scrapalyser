# Local test site for integration.sh: a Next.js-like page, robots.txt, sitemaps, redirects,
# a Cloudflare block page and a slow page. Port 8765, and 8766 with "gz" (a raw gzip sitemap).
import gzip, http.server, sys
SITEMAP = (b'<?xml version="1.0"?><urlset><url><loc>http://127.0.0.1:8765/a</loc><lastmod>2026-12-20</lastmod></url>'
           b'<url><loc>http://127.0.0.1:8765/b</loc></url></urlset>')
PAGES = {
  "/": (200, {"Content-Type": "text/html; charset=utf-8", "X-RateLimit-Limit": "60", "Set-Cookie": "sess=abc; Path=/"},
        b'<html><head><title>Shop</title><script type="application/ld+json">{"@type":"Product"}</script></head>'
        b'<body><div id="__next"><p>Hello</p></div><script id="__NEXT_DATA__" type="application/json">{"props":{"api":"https://api.shop.test/v1/items"}}</script>'
        b'<a href="/login">Sign in</a></body></html>'),
  "/robots.txt": (200, {"Content-Type": "text/plain"}, b"User-agent: *\nDisallow: /private\nDisallow: /find\nCrawl-delay: 2\nSitemap: /sitemap-products.xml\nSitemap: /dead.xml\n"),
  "/sitemap-products.xml": (200, {"Content-Type": "application/xml"}, SITEMAP),
  "/old": (301, {"Location": "/"}, b""),
  "/account": (302, {"Location": "/login?next=/account"}, b""),
  "/login": (200, {"Content-Type": "text/html"}, b'<form><input name=u><input type=password></form>'),
  "/shop": (200, {"Content-Type": "text/html"},
        b'<html><head><title>Parts shop</title></head><body><header><a href="/">Home</a>'
        b'<form role="search" action="/find"><input type="hidden" name="lang" value="en"><input type="search" name="q"></form></header>'
        b'<main><p>Welcome to the parts shop.</p></main></body></html>'),
  "/os": (200, {"Content-Type": "text/html"},
        b'<html><head><link rel="search" type="application/opensearchdescription+xml" href="/opensearch.xml" title="Parts">'
        b'</head><body><p>Search us from your browser bar.</p></body></html>'),
  "/opensearch.xml": (200, {"Content-Type": "application/opensearchdescription+xml"},
        b'<?xml version="1.0"?><OpenSearchDescription xmlns="http://a9.com/-/spec/opensearch/1.1/"><ShortName>Parts</ShortName>'
        b'<Url type="text/html" template="http://127.0.0.1:8765/find?q={searchTerms}&amp;lang=en&amp;from=os"/></OpenSearchDescription>'),
  "/blockedsearch": (200, {"Content-Type": "text/html"}, b'<form action="/blocked"><input type="search" name="q"></form>'),
  "/cdn": (200, {"Content-Type": "text/html", "cf-ray": "8f1e-SJC", "Server": "cloudflare", "cf-cache-status": "HIT"},
        b"<html><head><title>Example Domain</title></head><body><h1>Example Domain</h1><p>For use in examples.</p></body></html>"),
  "/store": (200, {"Content-Type": "text/html"},
        b'<html><head><title>Candles</title><script src="https://cdn.shopify.com/s/files/1/theme.js"></script></head>'
        b'<body><p>Hand-poured candles.</p></body></html>'),
  "/products.json?limit=1": (200, {"Content-Type": "application/json; charset=utf-8"}, b'{"products":[{"id":1,"title":"Fig candle"}]}'),
  "/bounce": (200, {"Content-Type": "text/html"}, b'<html><head><meta http-equiv="refresh" content="0; url=/cdn"></head><body>Moved.</body></html>'),
  "/jsbounce": (200, {"Content-Type": "text/html"}, b'<html><body><p>One moment...</p><script>window.location.href = "/shop";</script></body></html>'),
  "/hidden": (200, {"Content-Type": "text/html"},
        b'<html><body><main><h1>Seen</h1><p>Shown text, long enough to be the page.</p><p style="display: none">Secret text</p>'
        b'<p>Ring \x1b]0;owned\x07bell</p></main></body></html>'),
  "/blocked": (403, {"Content-Type": "text/html", "cf-ray": "8abc-SJC", "Server": "cloudflare"}, b"<title>Attention Required!</title>error code: 1020"),
}
LIMITED = {}
class H(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        p = self.path
        if p.startswith('/slow'):
            import time; time.sleep(2); p = '/'
        if p.startswith('/blocked?'):
            p = '/blocked'
        if p.startswith('/find?'):
            from urllib.parse import urlsplit, parse_qs
            q = parse_qs(urlsplit(p).query).get('q', [''])[0]
            items = [] if q == 'nothing' else [('/p/1', q + ' front'), ('/p/2', q + ' rear')]
            links = ''.join('<li><a href="%s">%s</a></li>' % (h, t.replace('<', '')) for h, t in items)
            body = ('<html><body><nav><a href="/shop">Shop home</a></nav><main><h1>Results</h1><ul>%s</ul>'
                    '<a href="/find?q=x&page=2">Next</a></main><footer><a href="/about">About us</a></footer></body></html>' % links).encode()
            self.send_response(200); self.send_header("Content-Type", "text/html"); self.send_header("Content-Length", str(len(body)))
            self.end_headers(); self.wfile.write(body); return
        if p in ('/docs', '/nomd'):
            # /docs answers Markdown of its own to who asks for it; /nomd has no such page (406).
            wants = 'text/markdown' in (self.headers.get('Accept') or '')
            if wants and p == '/nomd':
                self.send_response(406); self.send_header("Content-Length", "0"); self.end_headers(); return
            if wants:
                body, kind = b'# Docs\n\nThe site\'s own Markdown.\n', 'text/markdown; charset=utf-8'
            else:
                body, kind = b'<html><body><h1>Docs</h1><p>The HTML page.</p></body></html>', 'text/html'
            self.send_response(200); self.send_header("Content-Type", kind); self.send_header("Content-Length", str(len(body)))
            self.end_headers(); self.wfile.write(body); return
        if p == '/members':
            if 'session=letmein' in (self.headers.get('Cookie') or ''):
                body = b'<html><body><h1>Members</h1><p>Welcome back.</p></body></html>'
                self.send_response(200); self.send_header("Content-Type", "text/html"); self.send_header("Content-Length", str(len(body)))
                self.end_headers(); self.wfile.write(body); return
            self.send_response(302); self.send_header("Location", "/login?next=/members"); self.send_header("Content-Length", "0"); self.end_headers(); return
        if p in ('/limited', '/limited-long'):
            # 429 with Retry-After the first time, the page the second.
            LIMITED[p] = LIMITED.get(p, 0) + 1
            if LIMITED[p] == 1 or p == '/limited-long':
                self.send_response(429); self.send_header("Retry-After", "1" if p == '/limited' else "60")
                self.send_header("Content-Length", "0"); self.end_headers(); return
            p = '/cdn'
        if p == '/flaky':
            # Every second visit is refused, as a site that judges each request on its own.
            LIMITED[p] = LIMITED.get(p, 0) + 1
            if LIMITED[p] % 2 == 0:
                body = b'<p>Access denied</p>'
                self.send_response(403); self.send_header("Content-Type", "text/html"); self.send_header("Content-Length", str(len(body)))
                self.end_headers(); self.wfile.write(body); return
            p = '/cdn'
        if p.startswith('/fixture/'):
            # A saved response from testdata/blockpages, replayed with its status and headers.
            import os, re
            name = p[len('/fixture/'):]
            path = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'blockpages', name + '.http')
            if not re.fullmatch(r'[a-z0-9-]+', name) or not os.path.isfile(path):
                self.send_response(404); self.send_header("Content-Length", "0"); self.end_headers(); return
            raw = open(path, 'rb').read()
            head, _, body = raw.replace(b'\r\n', b'\n').partition(b'\n\n')
            lines = head.decode('latin-1').split('\n')
            # send_response_only: no Server header of Python's own ahead of the saved one.
            self.send_response_only(int(lines[0].split()[1]))
            for line in lines[1:]:
                k, _, v = line.partition(':')
                if k.lower() in ('content-length', 'transfer-encoding', 'content-encoding', 'connection'): continue
                if k.lower() == 'set-cookie':
                    v = re.sub(r';\s*(Secure|Domain=[^;]*)', '', v, flags=re.I)
                self.send_header(k, v.strip())
            self.send_header("Content-Length", str(len(body))); self.end_headers(); self.wfile.write(body); return
        if p not in PAGES:
            self.send_response(404); self.send_header("Content-Length", "0"); self.end_headers(); return
        code, hdrs, body = PAGES[p]
        self.send_response(code)
        for k, v in hdrs.items(): self.send_header(k, v)
        self.send_header("Content-Length", str(len(body))); self.end_headers(); self.wfile.write(body)
    def log_message(self, *a): pass
# "wiki": robots.txt declares one sitemap at a REST path, like Wikipedia's. Port 8767 serves it
# as an index whose first child is raw gzip; port 8768 ("wiki403") refuses it with 403.
WIKI_INDEX = (b'<?xml version="1.0" encoding="UTF-8"?><sitemapindex xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">'
              b'<sitemap><loc>/w/rest.php/site/v1/sitemap/0/page/0</loc></sitemap></sitemapindex>')
if len(sys.argv) > 1 and sys.argv[1] in ("wiki", "wiki403"):
    robots = b"User-agent: *\nAllow: /w/rest.php/site/v1/sitemap\nDisallow: /w/\nSitemap: /w/rest.php/site/v1/sitemap/0\n"
    PAGES = {"/": (200, {"Content-Type": "text/html"}, b'<html><body class="mediawiki"><p>Main page</p></body></html>'),
             "/robots.txt": (200, {"Content-Type": "text/plain"}, robots)}
    if sys.argv[1] == "wiki":
        PAGES["/w/rest.php/site/v1/sitemap/0"] = (200, {"Content-Type": "application/xml; charset=utf-8"}, WIKI_INDEX)
        PAGES["/w/rest.php/site/v1/sitemap/0/page/0"] = (200, {"Content-Type": "application/octet-stream"}, gzip.compress(SITEMAP))
        http.server.ThreadingHTTPServer(("127.0.0.1", 8767), H).serve_forever()
    PAGES["/w/rest.php/site/v1/sitemap/0"] = (403, {"Content-Type": "text/html"}, b"<p>Please set a user-agent</p>")
    http.server.ThreadingHTTPServer(("127.0.0.1", 8768), H).serve_forever()
# "ratelimit": robots.txt answers 429. Port 8769. Every request is logged to the file in argv[2],
# so the test can check that nothing more was asked for.
if len(sys.argv) > 1 and sys.argv[1] == "ratelimit":
    LOG = sys.argv[2]
    class RL(H):
        def do_GET(self):
            with open(LOG, "a") as f: f.write(self.path + "\n")
            super().do_GET()
    PAGES = {"/": (200, {"Content-Type": "text/html"}, b'<html><head><meta name="generator" content="WordPress 6.6"></head><body><p>A blog.</p></body></html>'),
             "/robots.txt": (429, {"Retry-After": "120"}, b"")}
    http.server.ThreadingHTTPServer(("127.0.0.1", 8769), RL).serve_forever()
if len(sys.argv) > 1 and sys.argv[1] == "gz":
    PAGES = {"/": (200, {"Content-Type": "text/html"}, b"<p>static page</p>"),
             "/sitemap_index.xml": (200, {"Content-Type": "text/plain"}, gzip.compress(SITEMAP))}
    http.server.ThreadingHTTPServer(("127.0.0.1", 8766), H).serve_forever()
http.server.ThreadingHTTPServer(("127.0.0.1", 8765), H).serve_forever()
