"""Writes apps/scrapalyser/browser_helper.blood from scrapalyser-browser.py, so the binary carries
the Chrome helper. Run after editing the helper; `--check` fails when the two differ (CI runs it)."""
import pathlib, sys

root = pathlib.Path(__file__).resolve().parent.parent
source = (root / "apps/scrapalyser/scrapalyser-browser.py").read_text(encoding="utf-8")
if '"#' in source:
    sys.exit("the helper holds \"#, which would end the raw string")
blood = (
    "/// Generated from scrapalyser-browser.py by tools/embed-browser-helper.py: do not edit.\n"
    "namespace scrapapp\n\n"
    "/// The Chrome helper's source, run with `python3 -c`, so the binary needs no file beside it.\n"
    f'pub const BROWSER_HELPER_SOURCE: str = r#"{source}"#\n'
)
target = root / "apps/scrapalyser/browser_helper.blood"
if "--check" in sys.argv:
    if not target.exists() or target.read_text(encoding="utf-8") != blood:
        sys.exit("apps/scrapalyser/browser_helper.blood is out of date: run python3 tools/embed-browser-helper.py")
else:
    target.write_text(blood, encoding="utf-8")
