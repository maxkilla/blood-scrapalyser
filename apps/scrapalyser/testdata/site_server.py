# Local test site for integration.sh: a Next.js-like page, robots.txt, sitemaps, redirects,
# a Cloudflare block page and a slow page. Port 8765, and 8766 with "gz" (a raw gzip sitemap).
import gzip, http.server, sys
SITEMAP = b'<?xml version="1.0"?><urlset><url><loc>http://127.0.0.1:8765/a</loc></url></urlset>'
PAGES = {
  "/": (200, {"Content-Type": "text/html; charset=utf-8", "X-RateLimit-Limit": "60", "Set-Cookie": "sess=abc; Path=/"},
        b'<html><head><title>Shop</title><script type="application/ld+json">{"@type":"Product"}</script></head>'
        b'<body><div id="__next"><p>Hello</p></div><script id="__NEXT_DATA__" type="application/json">{"props":{"api":"https://api.shop.test/v1/items"}}</script>'
        b'<a href="/login">Sign in</a></body></html>'),
  "/robots.txt": (200, {"Content-Type": "text/plain"}, b"User-agent: *\nDisallow: /private\nCrawl-delay: 2\nSitemap: /sitemap-products.xml\nSitemap: /dead.xml\n"),
  "/sitemap-products.xml": (200, {"Content-Type": "application/xml"}, SITEMAP),
  "/old": (301, {"Location": "/"}, b""),
  "/account": (302, {"Location": "/login?next=/account"}, b""),
  "/login": (200, {"Content-Type": "text/html"}, b'<form><input name=u><input type=password></form>'),
  "/blocked": (403, {"Content-Type": "text/html", "cf-ray": "8abc-SJC", "Server": "cloudflare"}, b"<title>Attention Required!</title>error code: 1020"),
}
class H(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        p = self.path
        if p.startswith('/slow'):
            import time; time.sleep(2); p = '/'
        if p not in PAGES:
            self.send_response(404); self.send_header("Content-Length", "0"); self.end_headers(); return
        code, hdrs, body = PAGES[p]
        self.send_response(code)
        for k, v in hdrs.items(): self.send_header(k, v)
        self.send_header("Content-Length", str(len(body))); self.end_headers(); self.wfile.write(body)
    def log_message(self, *a): pass
if len(sys.argv) > 1 and sys.argv[1] == "gz":
    PAGES = {"/": (200, {"Content-Type": "text/html"}, b"<p>static page</p>"),
             "/sitemap_index.xml": (200, {"Content-Type": "text/plain"}, gzip.compress(SITEMAP))}
    http.server.ThreadingHTTPServer(("127.0.0.1", 8766), H).serve_forever()
http.server.ThreadingHTTPServer(("127.0.0.1", 8765), H).serve_forever()
