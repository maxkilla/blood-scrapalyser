"""A stand-in for GitHub releases and raw files, for tools/install-test.sh.

    python3 -I tools/fake-releases.py ROOT TAG PORTFILE

Serves ROOT on 127.0.0.1 at a free port, written to PORTFILE. /releases/latest redirects to
/releases/tag/TAG, as GitHub does (TAG "none" answers 404, as with no published release);
/releases/download/... and /raw/... are files under ROOT.
"""
import http.server
import os
import sys

root, tag, portfile = sys.argv[1], sys.argv[2], sys.argv[3]


class Handler(http.server.SimpleHTTPRequestHandler):
    def __init__(self, *args, **kwargs):
        super().__init__(*args, directory=root, **kwargs)

    def do_GET(self):
        if self.path == "/releases/latest":
            if tag == "none":
                self.send_error(404)
                return
            self.send_response(302)
            self.send_header("Location", f"/releases/tag/{tag}")
            self.end_headers()
            return
        if self.path.startswith("/releases/tag/"):
            self.send_response(200)
            self.end_headers()
            self.wfile.write(b"release page")
            return
        super().do_GET()

    def log_message(self, *args):
        pass


server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
with open(portfile + ".tmp", "w") as f:
    f.write(str(server.server_address[1]))
os.replace(portfile + ".tmp", portfile)
server.serve_forever()
