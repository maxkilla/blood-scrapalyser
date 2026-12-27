#!/bin/sh
# Saves a block page as a fixture: its status, headers and body as the server sent them.
#   sh apps/scrapalyser/testdata/capture-block-page.sh https://blocked.example/ datadome-captcha "DataDome" captcha
# Then check the .http file for anything of yours (an IP address, a session cookie) before committing it.
set -eu
[ $# -eq 4 ] || { echo "usage: $0 URL NAME ANTIBOT REASON" >&2; exit 2; }
url=$1; name=$2
case "$name" in *[!a-z0-9-]*|"") echo "NAME may hold only a-z, 0-9 and -" >&2; exit 2 ;; esac
dir=$(cd "$(dirname "$0")" && pwd)/blockpages
ua="Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"
curl -sS --compressed -i -A "$ua" -H "Accept: text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8" \
    -H "Accept-Language: en-US,en;q=0.9" "$url" > "$dir/$name.http"
printf 'antibot=%s\nreason=%s\n' "$3" "$4" > "$dir/$name.expect"
head -n 1 "$dir/$name.http"
echo "saved $dir/$name.http and $name.expect"
