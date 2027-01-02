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

# A PATH with only the tools install.sh uses, so that no real agent on this machine is touched,
# and stand-in agent commands that record what they are asked.
mkdir -p "$work/sysbin" "$work/fakebin" "$work/clibin"
for t in sh cat cp mv rm mkdir chmod cut sed grep tail tr dirname basename mktemp uname tar gzip \
    curl wget sha256sum shasum python3 env cmp; do
    for p in "/usr/bin/$t" "/bin/$t" "$(command -v "$t" 2>/dev/null)"; do
        [ -x "$p" ] && { ln -s "$p" "$work/sysbin/$t"; break; }
    done
done
stub() { # dir, name: answers "mcp get" with "none" and logs every other call
    cat > "$1/$2" <<EOF
#!/bin/sh
[ "\$1 \$2" = "mcp get" ] && exit 1
printf '%s\n' "\$*" >> "$work/$2.log"
EOF
    chmod +x "$1/$2"
}
stub "$work/fakebin" claude
stub "$work/clibin" codex
stub "$work/clibin" gemini

run() {
    env HOME="$work/home" PATH="$work/fakebin:$work/sysbin" SITESCRY_RELEASES="$base/releases" \
        SITESCRY_RAW="$base/raw" "$@"
}

# 1. --all on a machine with Claude Code (command), Codex, Gemini CLI, Cursor, Copilot and Kiro
# (folders only), with an AGENTS.md section.
home="$work/home"
mkdir -p "$home/.codex" "$home/.gemini" "$home/.cursor" "$home/.copilot" "$home/.kiro"
printf '[model]\nname = "x"\n' > "$home/.codex/config.toml"
printf '{"mcpServers": {"other": {"command": "other"}}, "theme": "dark"}\n' > "$home/.cursor/mcp.json"
printf '# Project notes\n' > "$work/AGENTS.md"
if run sh "$repo/install.sh" --all --agents-md "$work/AGENTS.md" --bin-dir "$work/bin" > "$work/out1" 2>&1; then
    ok "install.sh --all succeeds"
else
    bad "install.sh --all succeeds"; cat "$work/out1"
fi
b="$work/bin/sitescry"
json() { python3 -I -c "import json,sys; d=json.load(open(sys.argv[1])); sys.exit(0 if ($2) else 1)" "$1"; }
check "the binary is installed and runs" "'$b' --version >/dev/null"
check "the skill is in ~/.claude/skills" "[ -f '$home/.claude/skills/sitescry/SKILL.md' ] && [ -f '$home/.claude/skills/sitescry/references/report.md' ]"
check "the skill is in ~/.agents/skills" "[ -f '$home/.agents/skills/sitescry/SKILL.md' ]"
check "the skill is in ~/.kiro/skills" "[ -f '$home/.kiro/skills/sitescry/SKILL.md' ]"
check "claude: MCP server added with claude mcp add" "grep -qx 'mcp add --scope user sitescry -- $b mcp' '$work/claude.log'"
check "codex: MCP server appended to config.toml" "grep -qx '\[mcp_servers.sitescry\]' '$home/.codex/config.toml' && grep -qx 'command = \"$b\"' '$home/.codex/config.toml' && grep -q '^name = \"x\"' '$home/.codex/config.toml'"
check "gemini: MCP server in settings.json" "json '$home/.gemini/settings.json' 'd[\"mcpServers\"][\"sitescry\"] == {\"command\": \"$b\", \"args\": [\"mcp\"]}'"
check "cursor: MCP server in mcp.json, other settings kept" "json '$home/.cursor/mcp.json' 'd[\"mcpServers\"][\"sitescry\"][\"command\"] == \"$b\" and \"other\" in d[\"mcpServers\"] and d[\"theme\"] == \"dark\"'"
check "cursor: mcp.json backed up" "[ -f '$home/.cursor/mcp.json.bak' ]"
check "copilot: local MCP server with all tools" "json '$home/.copilot/mcp-config.json' 'd[\"mcpServers\"][\"sitescry\"] == {\"type\": \"local\", \"command\": \"$b\", \"args\": [\"mcp\"], \"env\": {}, \"tools\": [\"*\"]}'"
check "kiro: MCP snippet pointed to" "grep -q '^kiro: add the MCP server' '$work/out1'"
check "AGENTS.md gains a sitescry section, notes kept" "grep -q '^# Project notes' '$work/AGENTS.md' && grep -q '<!-- sitescry:start -->' '$work/AGENTS.md' && grep -q 'verdict.strategy' '$work/AGENTS.md'"
check "an MCP snippet for other clients is printed" "grep -q '\"command\": \"$b\"' '$work/out1'"

# 1b. Again: nothing is added twice.
run sh "$repo/install.sh" --all --agents-md "$work/AGENTS.md" --bin-dir "$work/bin" > "$work/out1b" 2>&1 || bad "second --all run succeeds"
check "codex: no second sitescry table" "[ \$(grep -c 'mcp_servers.sitescry' '$home/.codex/config.toml') = 1 ]"
check "codex, gemini, cursor, copilot: left as they are" "[ \$(grep -c 'already has an MCP server named sitescry' '$work/out1b') = 4 ]"
check "AGENTS.md: no second section" "[ \$(grep -c 'sitescry:start' '$work/AGENTS.md') = 1 ]"

# 1c. Codex and Gemini CLI installed: their own commands add the server.
if env HOME="$work/home2" PATH="$work/clibin:$work/bin:$work/sysbin" SITESCRY_RAW="$base/raw" \
    sh "$repo/install.sh" --no-binary --agent codex --agent gemini > "$work/out1c" 2>&1; then
    check "codex: codex mcp add" "grep -qx 'mcp add sitescry -- $b mcp' '$work/codex.log'"
    check "gemini: gemini mcp add --scope user" "grep -qx 'mcp add --scope user sitescry $b mcp' '$work/gemini.log'"
    check "the skill goes to ~/.agents/skills once" "[ -f '$work/home2/.agents/skills/sitescry/SKILL.md' ] && [ \$(grep -c 'Installed the skill' '$work/out1c') = 1 ]"
else
    bad "--agent codex --agent gemini with their commands"; cat "$work/out1c"
fi

# 1d. A config file with comments is left alone.
mkdir -p "$work/home3/.cursor"
printf '{\n  // mine\n  "mcpServers": {}\n}\n' > "$work/home3/.cursor/mcp.json"
cp "$work/home3/.cursor/mcp.json" "$work/jsonc"
env HOME="$work/home3" PATH="$work/bin:$work/sysbin" SITESCRY_RAW="$base/raw" \
    sh "$repo/install.sh" --no-binary --agent cursor > "$work/out1d" 2>&1 || bad "--agent cursor on a file with comments runs"
check "cursor: a file with comments is left alone" "grep -q 'is not plain JSON' '$work/out1d' && cmp -s '$work/jsonc' '$work/home3/.cursor/mcp.json'"

# 1e. An unknown agent is refused before anything is downloaded.
if run sh "$repo/install.sh" --agent nope --bin-dir "$work/bin5" > "$work/out1e" 2>&1; then
    bad "an unknown agent fails"
else
    check "an unknown agent fails" "grep -q 'unknown agent: nope' '$work/out1e' && [ ! -e '$work/bin5' ]"
fi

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
if env HOME="$work/home" PATH="$work/sysbin" SITESCRY_RELEASES="$base/nothing" sh "$repo/install.sh" --bin-dir "$work/bin3" > "$work/out3" 2>&1; then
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
        | "$b" mcp | python3 -I -c '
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
