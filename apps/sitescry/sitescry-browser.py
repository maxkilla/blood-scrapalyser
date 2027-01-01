"""Opens a page in Chrome and pipes its address and DOM to sitescry. The session is empty and ends with the page,
unless a profile is given.

    python3 sitescry-browser.py URL SECONDS [--show-browser] [--report] [--screenshot FILE]

With --report, the first line is JSON instead of the address: the address, the status, the headers, the
XHR and fetch calls the page made, and whether the page settled. A refused page is then reported, not an
error. --screenshot writes a PNG of the window.

Vein's apps/vein/vein-browser.py (https://github.com/ferdiunal/vein, commit afcb3d7, Vein 0.8.0), Apache License 2.0,
with its messages renamed. It needs Python 3.11+, Playwright for Python and Google Chrome.
"""
import ipaddress
import json
import os
import re
import shutil
import socket
import socketserver
import sqlite3
import sys
import threading
from contextlib import closing, contextmanager, suppress
from glob import glob
from tempfile import TemporaryDirectory
from time import monotonic, sleep, time
from urllib.parse import urlsplit


def is_public(address):
    """Follows pkg/ssrf, which does this for the native client."""
    ip = ipaddress.ip_address(address)
    if ip.version == 6:
        if int(ip) >> 32 in (0, 0xFFFF, 0x64FF9B << 64):  # ::1.2.3.4, ::ffff:1.2.3.4 and 64:ff9b::1.2.3.4
            ip = ipaddress.IPv4Address(int(ip) & 0xFFFFFFFF)
        elif ip.sixtofour or ip.teredo or ip.is_site_local:
            return False
    return ip.is_global and not ip.is_multicast


def public_addresses(host):
    """The addresses of `host`, or none at all if one of them is not public."""
    try:
        found = [row[4][0] for row in socket.getaddrinfo(host, 443, type=socket.SOCK_STREAM)]
        return found if all(is_public(address) for address in found) else []
    except (OSError, ValueError):
        return []


def connect(host):
    for address in public_addresses(host):
        try:
            return socket.create_connection((address, 443), timeout=5)
        except OSError:
            continue
    return None


def pump(source, sink):
    try:
        while data := source.recv(65536):
            sink.sendall(data)
        sink.shutdown(socket.SHUT_WR)
    except OSError:
        pass


class Tunnel(socketserver.StreamRequestHandler):
    """The proxy that Chrome sends everything through.

    It looks a name up, checks the addresses and connects to one of those. So neither a redirect nor a
    name that changes its answer leads to a private network.
    """
    rbufsize = 0  # What follows the request belongs to TLS.

    def handle(self):
        try:
            method, target, _ = self.rfile.readline(4096).decode("ascii").split()
            while self.rfile.readline(4096).strip():
                pass
            address = urlsplit("//" + target)
            is_allowed = self.server.is_open.is_set() and method == "CONNECT" and address.port == 443
            server = connect(address.hostname) if is_allowed else None
            if server is None:
                self.wfile.write(b"HTTP/1.1 403 Forbidden\r\nContent-Length: 0\r\n\r\n")
                return
            with server:
                server.settimeout(None)
                self.wfile.write(b"HTTP/1.1 200 Connected\r\n\r\n")
                threading.Thread(target=pump, args=(self.connection, server), daemon=True).start()
                pump(server, self.connection)
        except (OSError, ValueError):
            pass


class Proxy(socketserver.ThreadingTCPServer):
    daemon_threads = True

    def __init__(self, *args):
        self.is_open = threading.Event()
        super().__init__(*args)


# Where browsers of this family keep the folders that they work in, each with its channels.
LIVE = [name + channel for name, channels in {
    "google-chrome": ["-beta", "-unstable", "-canary", "-for-testing"], "chromium": ["-browser", "-dev"],
    "BraveSoftware/Brave-Browser": ["-Beta", "-Dev", "-Nightly"], "microsoft-edge": ["-beta", "-dev", "-canary"],
    "vivaldi": ["-snapshot"], "opera": ["-beta", "-developer"]}.items() for channel in ["", *channels]]


def live_folders():
    """The folders that browsers of this person work in, without links."""
    bases = [os.environ.get("CHROME_CONFIG_HOME"), os.environ.get("XDG_CONFIG_HOME"), os.path.expanduser("~/.config"),
             *glob(os.path.expanduser("~/.var/app/*/config")), *glob(os.path.expanduser("~/snap/*/common"))]
    for folder in [os.path.join(base, name) for base in bases if base for name in LIVE]:
        if os.path.isdir(folder):
            yield os.path.realpath(folder)
            # A profile in it can be a link to somewhere else.
            if os.access(folder, os.R_OK | os.X_OK):
                yield from (os.path.realpath(entry) for entry in os.scandir(folder) if entry.is_symlink())


def find_profile(folder):
    """The folder of one profile. `folder` is that itself, or a data folder of Chrome with profiles in it."""
    folder = os.path.realpath(folder)
    if not os.path.isfile(os.path.join(folder, "Preferences")):
        names = os.listdir(folder) if os.path.isdir(folder) else []
        found = sorted(n for n in names if re.fullmatch(r"Default|Profile \d+", n)
                       and os.path.isfile(os.path.join(folder, n, "Preferences")))
        if not found:
            raise RuntimeError("--profile found no Chrome profile there.")
        if len(found) > 1 and "Default" not in found:
            raise RuntimeError(f"--profile needs one of the profiles in that folder: {', '.join(found)}.")
        folder = os.path.realpath(os.path.join(folder, found[0]))
    # Chrome refuses to be driven in its own folder, to protect the sessions there.
    if any(folder == live or folder.startswith(live + os.sep) for live in live_folders()):
        raise RuntimeError("That is the browser's own folder. Close it, copy the folder and give --profile the copy.")
    if not os.access(folder, os.R_OK | os.W_OK | os.X_OK):
        raise RuntimeError("--profile needs a folder that you can write to.")
    return folder


def has_open(profile):
    """Whether the Chrome that locked the folder really works there. A copied folder still has the old lock."""
    try:
        pid = os.readlink(os.path.join(os.path.dirname(profile), "SingletonLock")).rpartition("-")[2]
        files = f"/proc/{int(pid)}/fd"
        return any(os.path.realpath(os.path.join(files, n)).startswith(profile + os.sep) for n in os.listdir(files))
    except (OSError, ValueError):
        return False


def encrypted_cookies(file, seconds):
    """The cookies in a copy that Chrome needs a key for and that are good for so many seconds."""
    until = int((time() + 11_644_473_600 + seconds) * 1_000_000)  # Chrome counts from 1601.
    try:
        with closing(sqlite3.connect(file)) as db, db:
            # In a copy without the rest of the profile, Chrome would drop those that end with the session.
            db.execute("UPDATE cookies SET expires_utc = ?, has_expires = 1, is_persistent = 1 WHERE expires_utc = 0",
                       (until + 86_400_000_000,))
            return set(db.execute("SELECT host_key, name, path, creation_utc FROM cookies"
                                  " WHERE expires_utc > ? AND length(encrypted_value) > 0", (until,)))
    except sqlite3.Error:
        raise RuntimeError("The cookies of this profile are damaged. Close Chrome and copy the folder again.") from None


@contextmanager
def persistent(pw, profile, options):
    """Chrome with a profile. Its data folder is a new one that links to the profile, so that nothing else is
    written next to it.
    """
    with TemporaryDirectory(prefix="vein-", ignore_cleanup_errors=True) as data:
        state = os.path.join(os.path.dirname(profile), "Local State")
        if os.path.isfile(state):
            shutil.copyfile(state, os.path.join(data, "Local State"))
        os.symlink(profile, os.path.join(data, "Default"))
        context = pw.chromium.launch_persistent_context(
            # Many sign-ins are cookies that end with the session, so it has to go on.
            data, **{**options, "args": [*options["args"], "--profile-directory=Default", "--restore-last-session"]},
            # With these, Chrome cannot read the cookies of a person, and deletes them.
            ignore_default_args=["--password-store=basic", "--use-mock-keychain"])
        try:
            yield context
        finally:
            context.close()


def check_cookies(pw, profile, options):
    """Chrome deletes cookies that it has no key for. So it has to show on a copy that it keeps them all."""
    for name in ("Cookies", "Network/Cookies"):
        file = os.path.join(profile, name)
        if not os.path.isfile(file) or not os.path.getsize(file):
            continue
        with TemporaryDirectory(prefix="vein-", ignore_cleanup_errors=True) as folder:
            copy = os.path.join(folder, "Default", name)
            os.makedirs(os.path.dirname(copy))
            # What Chrome was writing when the folder was copied is still in the other files.
            for end in ("", "-journal", "-wal"):
                if os.path.isfile(file + end):
                    shutil.copyfile(file + end, copy + end)
            state = os.path.join(os.path.dirname(profile), "Local State")
            if os.path.isfile(state):
                shutil.copyfile(state, os.path.join(folder, "Local State"))
            encrypted = encrypted_cookies(copy, 120)  # One that ends meanwhile proves nothing.
            if not encrypted:
                continue
            with persistent(pw, os.path.join(folder, "Default"), {**options, "headless": True}) as context:
                has_cookies = bool(context.cookies())  # Chrome does not look for them everywhere.
            if not has_cookies or not encrypted <= encrypted_cookies(copy, 0):
                raise RuntimeError("Chrome cannot read all cookies of this profile and would delete them. Their key is in the "
                                   "keyring of the computer and user they come from. Unlock it, or export the cookies there "
                                   "and use --cookies.")


def close_others(chrome):
    """Closes the tabs of the last time before they load anything. Playwright learns of them one by one, so this asks
    Chrome itself.
    """
    own = chrome.send("Target.getTargetInfo")["targetInfo"]["targetId"]
    quiet = 0
    for _ in range(200):
        others = [t["targetId"] for t in chrome.send("Target.getTargets")["targetInfos"]
                  if t["type"] == "page" and t["targetId"] != own]
        for other in others:
            with suppress(Exception):  # It may be gone by now.
                chrome.send("Target.closeTarget", {"targetId": other})
        quiet = 0 if others else quiet + 1
        if quiet == 3:
            return
        sleep(0.05)
    raise RuntimeError("Chrome keeps the tabs of the last time open. Close them in Chrome first.")


@contextmanager
def session(pw, profile, gate, **options):
    """A page in Chrome. The way out opens at `gate`, once there is no other page."""
    limits = {"service_workers": "block", "accept_downloads": False}
    if profile is None:
        browser = pw.chromium.launch(**options)
        try:
            gate.set()
            yield browser.new_context(**limits).new_page()
        finally:
            browser.close()
        return
    import fcntl
    profile = find_profile(profile)
    lock = os.open(profile, os.O_RDONLY)
    try:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            raise RuntimeError("Another Vein uses this profile.") from None
        if has_open(profile):
            raise RuntimeError("Chrome uses this profile. Close it first.")
        check_cookies(pw, profile, options)
        with persistent(pw, profile, {**options, **limits}) as context:
            page = context.new_page()
            close_others(context.new_cdp_session(page))
            gate.set()
            yield page
    finally:
        os.close(lock)


# What only the check of a visitor has. verification.blood knows the same ones.
# Single quotes, so that the copy built into sitescry can hold this file as it is.
CHECKS = ('#challenge-form, #challenge-error-text, #px-captcha, iframe[src*=\'_Incapsula_Resource\'], '
          'iframe[src*=\'captcha-delivery.com\']')

# Nothing here clicks a check or submits a form. In a window, the visitor can do that. The status is the one
# of the document that is shown now. After `patience` milliseconds, an image that never arrives no longer
# holds up the page.
READY = r"""
patience => (document.readyState === 'complete'
        || document.readyState === 'interactive' && performance.now() > patience)
    && !document.querySelector(CHECKS)
    && document.title !== 'Just a moment...'
    && performance.getEntriesByType('navigation')[0].responseStatus < 400
""".replace("CHECKS", f'"{CHECKS}"')

# Pages load some parts only when they come into view. This goes down until the end stays the end and
# nothing more arrives, or for `most` milliseconds, since a feed may never end. What a page draws only
# around the visible part is back once it is at the top again.
SCROLL = r"""
async most => {
  const pause = () => new Promise(done => setTimeout(done, 200))
  const until = performance.now() + most
  const root = document.scrollingElement ?? document.documentElement
  let still = 0, size = 0
  while (still < 4 && performance.now() < until) {
    scrollBy({top: innerHeight, behavior: 'instant'})
    await pause()
    const now = document.getElementsByTagName('*').length
    still = now === size && root.scrollTop + innerHeight >= root.scrollHeight - 1 ? still + 1 : 0
    size = now
  }
  scrollTo({top: 0, behavior: 'instant'})
  await pause()
  return true
}
"""

# The HTML of the page. Vein does not read style sheets, so what `display: none` keeps off the screen gets an
# attribute that tells it, for as long as this takes. Messages, templates and menus go that way. A closed
# section goes without: it has a table, two headings or a control that opens it.
CAPTURE = r"""
() => {
  const MARK = 'data-vein-off-screen'
  const DATA = 'script, style, noscript, template, meta, link, input, area'
  const ASIDE = 'dialog, [role=dialog], [role=alertdialog], [role=alert], nav, [role=navigation], [role=menu]'
  const isOff = el => getComputedStyle(el).display === 'none'
  const found = []
  try {
    const closed = [...document.querySelectorAll('[aria-expanded=false][aria-controls]')].flatMap(button =>
      button.getAttribute('aria-controls').split(/\s+/).map(id => ({button, panel: document.getElementById(id)})))
    // What hides can also be a box around the panel, or one in a panel that is on the screen itself.
    const opens = (el, {button, panel}) => panel && !el.contains(button)
      && (el.contains(panel) || panel.contains(el) && !isOff(panel))
    const isSection = el => !el.closest(ASIDE) && (el.matches('[role=tabpanel]') || closed.some(pair => opens(el, pair))
      || el.querySelectorAll('h1, h2, h3, h4, h5, h6').length > 1
      || [...el.querySelectorAll('td, th')].some(cell => cell.textContent.trim()))
    const walk = document.createTreeWalker(document.body, NodeFilter.SHOW_ELEMENT, el => {
      if (el.matches(DATA)) return NodeFilter.FILTER_REJECT
      if (!isOff(el) || isSection(el)) return NodeFilter.FILTER_ACCEPT
      found.push(el)
      return NodeFilter.FILTER_REJECT
    })
    while (walk.nextNode());
    for (const el of found) el.setAttribute(MARK, '')
  } catch {}  // A page can break any of this. Then it comes as it is.
  const doctype = document.doctype ? new XMLSerializer().serializeToString(document.doctype) : ''
  const html = doctype + document.documentElement.outerHTML
  for (const el of found) el.removeAttribute(MARK)
  return html
}
"""


# The XHR and fetch calls a page makes, as the page answered them. At most this many, the first ones.
MOST_CALLS = 200


def record_call(calls, response):
    """Notes one response if the page asked for it from a script. Playwright calls this from its own loop,
    so it must not raise."""
    try:
        request = response.request
        if request.resource_type not in ("xhr", "fetch") or len(calls) >= MOST_CALLS:
            return
        calls.append({"method": request.method, "url": request.url.partition('#')[0][:2000], "status": response.status,
                      "content_type": response.headers.get("content-type", "").split(";")[0].strip().lower(),
                      "headers": [{"name": k.lower(), "value": v} for k, v in request.headers.items()]})
    except Exception:
        pass


# Trackers and page furniture, and the hosted search backends whose answers are the site's
# own data. The lists follow chetanty/machine_internet (Apache License 2.0).
TRACKER_MARKS = ("google-analytics", "googletagmanager", "doubleclick", "facebook.net",
                 "analytics", "tracking", "telemetry", "segment.io", "mixpanel", "amplitude",
                 "hotjar", "intercom", "onetrust", "moatads", "pubmatic", "adnxs", "criteo",
                 "taboola", "outbrain", "bidswitch", "scorecard", "quantserve", "adsystem",
                 "cdn.jsdelivr", "unpkg.com", "cdnjs.cloudflare", "/cdn-cgi/",
                 "challenges.cloudflare", "cloudflareinsights", "sentry.io", "newrelic",
                 "nr-data", "datadoghq", "clarity.ms", "recaptcha")
DATA_BACKENDS = ("algolia", "algolianet", "typesense")


def brand(host):
    """The second-to-last label of a host: api.tvmaze.com and tvmaze.com agree."""
    parts = (host or "").lower().split(".")
    return parts[-2] if len(parts) >= 2 else (host or "").lower()


def saw_own_json(calls, page_url):
    """Whether the page already called a JSON API of its own: its site's brand, or a hosted
    search backend. Trackers do not count."""
    own = brand(urlsplit(page_url).hostname)
    for call in calls:
        url = call["url"].lower()
        if "json" not in call["content_type"] or any(mark in url for mark in TRACKER_MARKS):
            continue
        host_brand = brand(urlsplit(call["url"]).hostname)
        if host_brand == own or host_brand in DATA_BACKENDS:
            return True
    return False


# Tabs and buttons that reveal more of the page. Nothing that navigates away, submits a form
# or solves a check: a scan reports the page it was given.
INTERACT = ("[role='tab']", "[data-tab]", "[aria-expanded='false'][aria-controls]",
            "button:not([type='submit']):not([disabled])")


def interact(page, deadline):
    """Clicks tabs and buttons so lazy parts load and their calls are seen. Only called once
    the page has shown a JSON API of its own; on a server-rendered page clicking around
    rarely changes that and can only wander off."""
    for selector in INTERACT:
        if monotonic() > deadline:
            return
        try:
            elements = page.query_selector_all(selector)
        except Exception:
            continue
        for element in elements[:5]:
            if monotonic() > deadline:
                return
            try:
                element.click(timeout=1500)
                sleep(0.5)
            except Exception:
                pass


def render(url, seconds, visible, profile=None, report=False, screenshot=None):
    deadline = monotonic() + seconds
    calls, meta = [], {"status": 0, "headers": [], "settled": True, "screenshot": False}

    def left():
        return max(1, int((deadline - monotonic()) * 1000))

    parsed = urlsplit(url)
    if (parsed.scheme != "https" or parsed.username is not None or parsed.port not in (None, 443)
            or not public_addresses(parsed.hostname)):
        raise RuntimeError("Chrome needs a public HTTPS link without credentials.")
    if visible and not (os.environ.get("DISPLAY") or os.environ.get("WAYLAND_DISPLAY")):
        raise RuntimeError("--show-browser needs a desktop display.")
    try:
        from playwright.sync_api import Error, TimeoutError, sync_playwright
    except ImportError:
        raise RuntimeError("Install Playwright for Python.")
    proxy = Proxy(("127.0.0.1", 0), Tunnel)
    threading.Thread(target=proxy.serve_forever, daemon=True).start()
    try:
        with sync_playwright() as pw:
            with session(
                    pw, profile, proxy.is_open, channel="chrome", headless=not visible, chromium_sandbox=True, timeout=left(),
                    args=["--webrtc-ip-handling-policy=disable_non_proxied_udp"],  # Calls would go around the proxy.
                    proxy={"server": f"http://127.0.0.1:{proxy.server_address[1]}"}) as page:
                if visible and sys.stderr.isatty():
                    print("Complete any verification in the browser window.", file=sys.stderr)
                if report:
                    page.on("response", lambda answer: record_call(calls, answer))
                response = page.goto(url, wait_until="domcontentloaded", timeout=left())
                if response:
                    meta["status"], meta["headers"] = response.status, [{"name": k.lower(), "value": v} for k, v in response.headers.items()]
                refused = bool(response) and response.status >= 400 and not visible
                if refused and not report:
                    raise RuntimeError(f"The server answered {response.status}.")
                if not refused:
                    try:
                        page.wait_for_function(READY, arg=min(5, seconds / 2) * 1000, polling=200, timeout=left())
                    except TimeoutError:
                        # A challenge that never clears is what a report is about. Then the page goes as it is.
                        if not report:
                            raise
                        meta["settled"] = False
                born = page.evaluate("performance.timeOrigin")
                address, html = page.url, page.evaluate(CAPTURE)
                if screenshot:
                    try:
                        page.screenshot(path=screenshot, timeout=min(10_000, left()))
                        meta["screenshot"] = True
                    except Error:
                        pass
                # A page can reload or lead elsewhere meanwhile. Then the one from before is the one to print.
                try:
                    if refused or not meta["settled"]:
                        raise Error("nothing more to load")
                    most = min(10_000, left() // 2)
                    page.wait_for_function(SCROLL, arg=most, timeout=min(most + 1000, left()))
                    if report and saw_own_json(calls, address):
                        interact(page, deadline)
                        sleep(1)
                    scrolled = page.evaluate(CAPTURE)
                    if page.evaluate("performance.timeOrigin") == born:
                        html = scrolled
                except Error:
                    pass
                html = html.encode("utf-8")
                if len(html) > 32 * 1024 * 1024:
                    raise RuntimeError("Rendered HTML exceeds 32 MiB.")
                meta["url"], meta["calls"] = address, calls
                return (meta if report else address), html
    except TimeoutError:
        hint = "" if visible else " If verification is needed, try --show-browser."
        raise RuntimeError("The page timed out." + hint) from None
    except Error:
        raise RuntimeError("Could not open this page in Chrome. Check Chrome.") from None


if __name__ == "__main__":
    try:
        own = sys.argv[sys.argv.index("--profile") + 1] if "--profile" in sys.argv else None
        shot = sys.argv[sys.argv.index("--screenshot") + 1] if "--screenshot" in sys.argv else None
        report = "--report" in sys.argv
        head, html = render(sys.argv[1], int(sys.argv[2]), "--show-browser" in sys.argv, own, report, shot)
        line = json.dumps(head, ensure_ascii=True) if report else head
        sys.stdout.buffer.write(line.encode("utf-8") + b"\n")
        sys.stdout.buffer.write(html)
    except (RuntimeError, ValueError, OSError) as error:
        print(f"sitescry: {error}", file=sys.stderr)
        sys.exit(1)
    except KeyboardInterrupt:
        sys.exit(130)
