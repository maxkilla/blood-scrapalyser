#!/bin/sh
# Tests install.sh against a local stand-in for GitHub releases, and checks that the agent skill
# names what the binary serves. With $SITESCRY_BIN (a built sitescry) the release holds that
# binary and its MCP server is asked for its tools; without it, a stand-in binary.
#
#   sh tools/install-test.sh
set -eu

repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
server=""
cleanup() { [ -n "$server" ] && kill "$server" 2>/dev/null; rm -rf "$work"; }
trap cleanup EXIT INT TERM

fails=0
ok() { printf 'ok   %s\n' "$1"; }
bad() { printf 'FAIL %s\n' "$1"; fails=$((fails + 1)); }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }

case "$(uname -s)/$(uname -m)" in
    Linux/x86_64|Linux/amd64) target=linux-x64 ;;
    Darwin/arm64|Darwin/aarch64) target=macos-arm64 ;;
    *) echo "install-test: no release target for this machine; skipped"; exit 0 ;;
esac
sha() { if command -v sha256sum >/dev/null 2>&1; then sha256sum "$@"; else shasum -a 256 "$@"; fi; }

# The skill itself.
skill="$repo/skills/sitescry/SKILL.md"
check "the skill is named sitescry" "sed -n '2p' '$skill' | grep -qx 'name: sitescry'"
check "the skill has a description" "sed -n '3p' '$skill' | grep -q '^description: .'"
for s in platform_api static_fetch js_rendering residential_ip blocked; do
    check "the skill says what to do for $s" "grep -q '^| \`$s\`' '$skill'"
done

# A release, as release.yml packages it.
tag=v9.9.9
bin="${SITESCRY_BIN:-}"
if [ -z "$bin" ]; then
    bin="$work/stand-in"
    printf '#!/bin/sh\necho "sitescry 9.9.9"\n' > "$bin"
    chmod +x "$bin"
fi
pkg="$work/pkg"
mkdir -p "$pkg" "$work/root/releases/download/$tag"
cp "$bin" "$pkg/sitescry"
cp "$repo/README.md" "$repo/LICENSE" "$pkg/"
cp -R "$repo/skills" "$pkg/"
name="sitescry-$tag-$target.tar.gz"
tar -C "$pkg" -czf "$work/root/releases/download/$tag/$name" .
(cd "$work/root/releases/download/$tag" && sha "$name" > "$name.sha256")
# Raw files: main has the skill, the tag does not (as with a release from before the skill).
mkdir -p "$work/root/raw/main"
cp -R "$repo/skills" "$work/root/raw/main/"

python3 -I "$repo/tools/fake-releases.py" "$work/root" "$tag" "$work/port" 2> "$work/server.log" &
server=$!
i=0
while [ ! -f "$work/port" ]; do
    if ! kill -0 "$server" 2>/dev/null; then
        echo "install-test: the stand-in server stopped:"; cat "$work/server.log"; exit 1
    fi
    i=$((i + 1)); [ $i -lt 600 ] || { echo "install-test: the stand-in server did not start in 60 s"; cat "$work/server.log"; exit 1; }
    sleep 0.1
done
base="http://127.0.0.1:$(cat "$work/port")"

# A claude command that records what it is asked.
mkdir -p "$work/fakebin"
cat > "$work/fakebin/claude" <<EOF
#!/bin/sh
[ "\$1 \$2" = "mcp get" ] && exit 1
printf '%s\n' "\$*" >> "$work/claude.log"
EOF
chmod +x "$work/fakebin/claude"

run() {
    env HOME="$work/home" PATH="$work/fakebin:$PATH" SITESCRY_RELEASES="$base/releases" \
        SITESCRY_RAW="$base/raw" "$@"
}

# 1. Latest release, binary, skill for Claude Code and the shared agents folder, MCP.
if run sh "$repo/install.sh" --claude --skill agents --bin-dir "$work/bin" > "$work/out1" 2>&1; then
    ok "install.sh --claude --skill agents succeeds"
else
    bad "install.sh --claude --skill agents succeeds"; cat "$work/out1"
fi
check "the binary is installed and runs" "'$work/bin/sitescry' --version >/dev/null"
check "the skill is in ~/.claude/skills" "[ -f '$work/home/.claude/skills/sitescry/SKILL.md' ] && [ -f '$work/home/.claude/skills/sitescry/references/report.md' ]"
check "the skill is in ~/.agents/skills" "[ -f '$work/home/.agents/skills/sitescry/SKILL.md' ]"
check "the MCP server is registered with Claude Code" "grep -qx 'mcp add --scope user sitescry -- $work/bin/sitescry mcp' '$work/claude.log'"
check "an MCP snippet for other clients is printed" "grep -q '\"command\": \"$work/bin/sitescry\"' '$work/out1'"

# 2. A download that does not match its checksum is refused and installs nothing.
cp "$work/root/releases/download/$tag/$name.sha256" "$work/good.sha256"
printf '%s  %s\n' 0000000000000000000000000000000000000000000000000000000000000000 "$name" > "$work/root/releases/download/$tag/$name.sha256"
if run sh "$repo/install.sh" --bin-dir "$work/bin2" > "$work/out2" 2>&1; then
    bad "a checksum mismatch fails"
else
    check "a checksum mismatch fails" "grep -q 'checksum mismatch' '$work/out2' && [ ! -e '$work/bin2/sitescry' ]"
fi
cp "$work/good.sha256" "$work/root/releases/download/$tag/$name.sha256"

# 3. No published release: a clear message.
if env HOME="$work/home" SITESCRY_RELEASES="$base/nothing" sh "$repo/install.sh" --bin-dir "$work/bin3" > "$work/out3" 2>&1; then
    bad "no published release fails"
else
    check "no published release fails with a message" "grep -q 'no published release found' '$work/out3'"
fi

# 4. Piped to sh from elsewhere, skill only, at a tag without the skill: it comes from main.
if (cd "$work" && run sh -s -- --no-binary --version "$tag" --skill "$work/skilldir" < "$repo/install.sh" > "$work/out4" 2>&1); then
    check "skill-only install through a pipe takes the skill from main" "grep -q 'taking it from main' '$work/out4' && [ -f '$work/skilldir/sitescry/SKILL.md' ] && [ -f '$work/skilldir/sitescry/references/report.md' ]"
else
    bad "skill-only install through a pipe"; cat "$work/out4"
fi

# 5. With a real binary: its MCP tools are the ones the skill names.
if [ -n "${SITESCRY_BIN:-}" ]; then
    tools=$(printf '%s\n' \
        '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"install-test","version":"0"}}}' \
        '{"jsonrpc":"2.0","method":"notifications/initialized"}' \
        '{"jsonrpc":"2.0","id":2,"method":"tools/list"}' \
        | "$work/bin/sitescry" mcp | python3 -I -c '
import json, sys
for line in sys.stdin:
    m = json.loads(line)
    if m.get("id") == 2:
        print(" ".join(t["name"] for t in m["result"]["tools"]))
')
    check "the installed MCP server lists tools" "[ -n '$tools' ]"
    for t in $tools; do
        check "the skill names the MCP tool $t" "grep -q '\`$t\`' '$skill'"
    done
fi

[ "$fails" = 0 ] || { echo "install-test: $fails failed"; exit 1; }
echo "install-test: all passed"
