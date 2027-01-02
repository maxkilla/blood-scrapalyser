#!/bin/sh
# Install sitescry from a GitHub release: the binary, and optionally the agent skill and the MCP
# server for the coding agents on this machine.
#
#   curl -fsSL https://raw.githubusercontent.com/maxkilla/sitescry/main/install.sh | sh
#   curl -fsSL https://raw.githubusercontent.com/maxkilla/sitescry/main/install.sh | sh -s -- --all
#   curl -fsSL https://raw.githubusercontent.com/maxkilla/sitescry/main/install.sh | sh -s -- --agent codex
#
# Run with --help for the options.
set -eu

REPO="maxkilla/sitescry"
RELEASES="${SITESCRY_RELEASES:-https://github.com/$REPO/releases}"
RAW="${SITESCRY_RAW:-https://raw.githubusercontent.com/$REPO}"
VERSION="${SITESCRY_VERSION:-latest}"
BIN_DIR="${SITESCRY_BIN_DIR:-$HOME/.local/bin}"
SKILLS=""
AGENTS=""
AGENTS_MD=""
MCP_CLAUDE=0
BINARY=1

usage() {
    cat <<'EOF'
Install sitescry (https://github.com/maxkilla/sitescry).

Usage: install.sh [options]

  --all             The skill and MCP server for every agent found on this machine, plus the
                    shared ~/.agents/skills folder
  --agent NAME      The skill and MCP server for one agent. Repeat for several:
                      claude    ~/.claude/skills, claude mcp add
                      codex     ~/.agents/skills, codex mcp add (or ~/.codex/config.toml)
                      gemini    ~/.agents/skills, gemini mcp add (or ~/.gemini/settings.json)
                      cursor    ~/.agents/skills, ~/.cursor/mcp.json
                      copilot   ~/.agents/skills, ~/.copilot/mcp-config.json (Copilot CLI, VS Code)
                      kiro      ~/.kiro/skills (MCP: printed for you to add)
                      agents    ~/.agents/skills only: OpenCode, Windsurf/Devin, Goose, Cline,
                                Roo Code, Amp, Zed, Warp and the others that read it
  --claude          Same as --agent claude
  --skill WHERE     The skill only: claude, agents or a directory. Repeat for several.
  --mcp-claude      The MCP server in Claude Code only
  --agents-md FILE  Add a short sitescry section to an AGENTS.md-style file, for agents that
                    read instructions but not skills (skipped if the file already has it)
  --version TAG     Release to install, such as v0.3.0 (default: the latest published release)
  --bin-dir DIR     Where the binary goes (default: ~/.local/bin)
  --no-binary       Skip the binary; set up agents for the sitescry already on PATH
  -h, --help        This help

Binaries exist for Linux x86-64 and macOS arm64 (Apple silicon). Existing MCP entries named
sitescry are left as they are; a config file is backed up to FILE.bak before it is changed.
EOF
}

say() { printf '%s\n' "$*"; }
die() { printf 'install.sh: %s\n' "$*" >&2; exit 1; }

while [ $# -gt 0 ]; do
    case "$1" in
        --version) [ $# -ge 2 ] || die "--version needs a tag"; VERSION="$2"; shift 2 ;;
        --bin-dir) [ $# -ge 2 ] || die "--bin-dir needs a directory"; BIN_DIR="$2"; shift 2 ;;
        --skill) [ $# -ge 2 ] || die "--skill needs claude, agents or a directory"; SKILLS="$SKILLS
$2"; shift 2 ;;
        --mcp-claude) MCP_CLAUDE=1; shift ;;
        --claude) AGENTS="$AGENTS claude"; shift ;;
        --agent) [ $# -ge 2 ] || die "--agent needs a name (see --help)"; AGENTS="$AGENTS $2"; shift 2 ;;
        --all) AGENTS="$AGENTS all"; shift ;;
        --agents-md) [ $# -ge 2 ] || die "--agents-md needs a file"; AGENTS_MD="$2"; shift 2 ;;
        --no-binary) BINARY=0; shift ;;
        -h|--help) usage; exit 0 ;;
        *) usage >&2; die "unknown option: $1" ;;
    esac
done

has() { command -v "$1" >/dev/null 2>&1; }
CODEX_DIR="${CODEX_HOME:-$HOME/.codex}"
COPILOT_DIR="${COPILOT_HOME:-$HOME/.copilot}"
CLAUDE_DIR="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"

# --all: each agent with its command or its folder on this machine, and the shared folder.
picked=""
for a in $AGENTS; do
    case "$a" in
        all)
            { has claude || [ -d "$CLAUDE_DIR" ]; } && picked="$picked claude"
            { has codex || [ -d "$CODEX_DIR" ]; } && picked="$picked codex"
            { has gemini || [ -d "$HOME/.gemini" ]; } && picked="$picked gemini"
            { has cursor || has cursor-agent || [ -d "$HOME/.cursor" ]; } && picked="$picked cursor"
            { has copilot || [ -d "$COPILOT_DIR" ]; } && picked="$picked copilot"
            { has kiro-cli || [ -d "$HOME/.kiro" ]; } && picked="$picked kiro"
            picked="$picked agents" ;;
        claude|codex|gemini|cursor|copilot|kiro|agents) picked="$picked $a" ;;
        *) die "unknown agent: $a (claude, codex, gemini, cursor, copilot, kiro, agents or all)" ;;
    esac
done
AGENTS=""
for a in $picked; do
    case " $AGENTS " in *" $a "*) ;; *) AGENTS="$AGENTS $a" ;; esac
done
for a in $AGENTS; do
    case "$a" in
        claude) SKILLS="$SKILLS
claude"; MCP_CLAUDE=1 ;;
        kiro) SKILLS="$SKILLS
$HOME/.kiro/skills" ;;
        *) SKILLS="$SKILLS
agents" ;;
    esac
done

if command -v curl >/dev/null 2>&1; then
    get() { curl -fsSL --retry 3 -o "$2" "$1"; }
    resolve() { curl -fsSL --retry 3 -o /dev/null -w '%{url_effective}' "$1"; }
elif command -v wget >/dev/null 2>&1; then
    get() { wget -q -O "$2" "$1"; }
    resolve() { wget -q -O /dev/null --server-response "$1" 2>&1 | sed -n 's/^ *[Ll]ocation: *//p' | tail -n 1 | tr -d '\r'; }
else
    die "needs curl or wget"
fi

sha256() {
    if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | cut -d ' ' -f 1
    elif command -v shasum >/dev/null 2>&1; then shasum -a 256 "$1" | cut -d ' ' -f 1
    else die "needs sha256sum or shasum to check the download"
    fi
}

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT INT TERM

# The tag: as given, or where /releases/latest redirects (drafts are never "latest").
tag="$VERSION"
if [ "$tag" = "latest" ]; then
    where=$(resolve "$RELEASES/latest" || true)
    tag=${where##*/tag/}
    case "$where" in
        */tag/v[0-9]*) ;;
        *) tag="" ;;
    esac
fi
case "$tag" in v[0-9]*) ;; *) tag="" ;; esac

skill_src=""
if [ "$BINARY" = 1 ]; then
    [ -n "$tag" ] || die "no published release found at $RELEASES (or --version is not like v0.3.0). Build from source: https://github.com/$REPO#build-from-source"
    os=$(uname -s)
    arch=$(uname -m)
    case "$os/$arch" in
        Linux/x86_64|Linux/amd64) target=linux-x64 ;;
        Darwin/arm64|Darwin/aarch64) target=macos-arm64 ;;
        *) die "no release binary for $os $arch (there are Linux x86-64 and macOS arm64). Build from source: https://github.com/$REPO#build-from-source" ;;
    esac
    name="sitescry-$tag-$target.tar.gz"
    say "Downloading $name"
    get "$RELEASES/download/$tag/$name" "$tmp/$name" || die "cannot download $RELEASES/download/$tag/$name (is $tag published with a $target archive?)"
    get "$RELEASES/download/$tag/$name.sha256" "$tmp/$name.sha256" || die "cannot download the checksum $name.sha256"
    want=$(cut -d ' ' -f 1 "$tmp/$name.sha256")
    have=$(sha256 "$tmp/$name")
    [ -n "$want" ] && [ "$want" = "$have" ] || die "checksum mismatch for $name: expected $want, got $have"
    mkdir "$tmp/x"
    tar -xzf "$tmp/$name" -C "$tmp/x"
    [ -f "$tmp/x/sitescry" ] || die "$name holds no sitescry binary"
    mkdir -p "$BIN_DIR"
    cp "$tmp/x/sitescry" "$BIN_DIR/sitescry.new"
    chmod 0755 "$BIN_DIR/sitescry.new"
    mv -f "$BIN_DIR/sitescry.new" "$BIN_DIR/sitescry"
    say "Installed $("$BIN_DIR/sitescry" --version 2>/dev/null || echo sitescry) to $BIN_DIR/sitescry"
    case ":$PATH:" in
        *":$BIN_DIR:"*) ;;
        *) say "Note: $BIN_DIR is not on PATH. Add it, for example: export PATH=\"$BIN_DIR:\$PATH\"" ;;
    esac
    [ -f "$tmp/x/skills/sitescry/SKILL.md" ] && skill_src="$tmp/x/skills/sitescry"
    bin="$BIN_DIR/sitescry"
else
    bin=$(command -v sitescry || true)
fi

# The skill: from the release archive, else from the checkout this script sits in, else from
# GitHub at the tag (or main).
skill_dirs=""
if [ -n "$SKILLS" ] || [ -n "$AGENTS_MD" ]; then
    if [ -z "$skill_src" ]; then
        here=$(dirname "$0")
        if [ "$(basename "$0")" = install.sh ] && [ -f "$here/skills/sitescry/SKILL.md" ]; then
            skill_src="$here/skills/sitescry"
        else
            ref="${tag:-main}"
            mkdir -p "$tmp/skill/references"
            if ! get "$RAW/$ref/skills/sitescry/SKILL.md" "$tmp/skill/SKILL.md"; then
                [ "$ref" = main ] && die "cannot download the skill from $RAW/main"
                say "Note: $ref has no skill yet; taking it from main"
                ref=main
                get "$RAW/$ref/skills/sitescry/SKILL.md" "$tmp/skill/SKILL.md" || die "cannot download the skill from $RAW/main"
            fi
            get "$RAW/$ref/skills/sitescry/references/report.md" "$tmp/skill/references/report.md" || die "cannot download the skill's references/report.md"
            skill_src="$tmp/skill"
        fi
    fi
    done_dirs=" "
    old_ifs=$IFS
    IFS='
'
    for where in $SKILLS; do
        IFS=$old_ifs
        case "$where" in
            claude) dir="$CLAUDE_DIR/skills" ;;
            agents) dir="$HOME/.agents/skills" ;;
            *) dir="$where" ;;
        esac
        case "$done_dirs" in *" $dir "*) continue ;; esac
        done_dirs="$done_dirs$dir "
        mkdir -p "$dir/sitescry"
        cp -R "$skill_src/." "$dir/sitescry/"
        say "Installed the skill to $dir/sitescry"
        [ -n "$skill_dirs" ] || skill_dirs="$dir/sitescry"
    done
    IFS=$old_ifs
fi

# Adds sitescry to a JSON config's server table, keeping everything else. Exit 0 added, 3 there
# already, 4 not plain JSON (a file with comments, say), 5 no python3.
add_json() { # file, table, style (plain or copilot)
    has python3 || return 5
    python3 -I - "$1" "$2" "$3" "$bin" <<'PY'
import json, os, shutil, sys
path, table, style, binary = sys.argv[1:5]
data = {}
if os.path.exists(path):
    try:
        with open(path) as f:
            text = f.read()
        data = json.loads(text) if text.strip() else {}
    except ValueError:
        sys.exit(4)
    if not isinstance(data, dict):
        sys.exit(4)
servers = data.setdefault(table, {})
if not isinstance(servers, dict):
    sys.exit(4)
if "sitescry" in servers:
    sys.exit(3)
entry = {"command": binary, "args": ["mcp"]}
if style == "copilot":
    entry = {"type": "local", "command": binary, "args": ["mcp"], "env": {}, "tools": ["*"]}
servers["sitescry"] = entry
os.makedirs(os.path.dirname(path) or ".", exist_ok=True)
if os.path.exists(path):
    shutil.copy2(path, path + ".bak")
with open(path + ".tmp", "w") as f:
    json.dump(data, f, indent=2)
    f.write("\n")
os.replace(path + ".tmp", path)
PY
}

json_mcp() { # agent name, file, table, style
    if add_json "$2" "$3" "$4"; then say "$1: registered the MCP server in $2"
    else
        case $? in
            3) say "$1: $2 already has an MCP server named sitescry; left it as it is" ;;
            4) say "$1: $2 is not plain JSON, so it was left alone. Add sitescry to \"$3\" yourself (see below)" ;;
            5) say "$1: needs python3 to edit $2. Add sitescry to \"$3\" yourself (see below)" ;;
            *) say "$1: could not write $2" ;;
        esac
    fi
}

# MCP servers, with each agent's own command where it has one. Commands get no standard input,
# which is this script itself under curl | sh.
mcp_for() {
    case "$1" in
        claude)
            if ! has claude; then say "claude: the claude command is not on PATH; MCP server skipped"
            elif claude mcp get sitescry >/dev/null 2>&1 </dev/null; then say "claude: already has an MCP server named sitescry; left it as it is"
            elif claude mcp add --scope user sitescry -- "$bin" mcp >/dev/null </dev/null; then say "claude: registered the MCP server (user scope)"
            else say "claude: claude mcp add failed"
            fi ;;
        codex)
            if grep -q '^\[mcp_servers\.sitescry\]' "$CODEX_DIR/config.toml" 2>/dev/null; then
                say "codex: $CODEX_DIR/config.toml already has an MCP server named sitescry; left it as it is"
            elif has codex; then
                if codex mcp add sitescry -- "$bin" mcp >/dev/null </dev/null; then say "codex: registered the MCP server"
                else say "codex: codex mcp add failed"
                fi
            else
                mkdir -p "$CODEX_DIR"
                [ -f "$CODEX_DIR/config.toml" ] && cp "$CODEX_DIR/config.toml" "$CODEX_DIR/config.toml.bak"
                esc=$(printf '%s' "$bin" | sed 's/\\/\\\\/g; s/"/\\"/g')
                printf '\n[mcp_servers.sitescry]\ncommand = "%s"\nargs = ["mcp"]\n' "$esc" >> "$CODEX_DIR/config.toml"
                say "codex: registered the MCP server in $CODEX_DIR/config.toml"
            fi ;;
        gemini)
            if has gemini; then
                if grep -q '"sitescry"' "$HOME/.gemini/settings.json" 2>/dev/null; then
                    say "gemini: ~/.gemini/settings.json already names sitescry; left it as it is"
                elif gemini mcp add --scope user sitescry "$bin" mcp >/dev/null </dev/null; then say "gemini: registered the MCP server (user scope)"
                else say "gemini: gemini mcp add failed"
                fi
            else json_mcp gemini "$HOME/.gemini/settings.json" mcpServers plain
            fi ;;
        cursor) json_mcp cursor "$HOME/.cursor/mcp.json" mcpServers plain ;;
        copilot) json_mcp copilot "$COPILOT_DIR/mcp-config.json" mcpServers copilot ;;
        kiro) say "kiro: add the MCP server in Kiro's MCP settings (snippet below)" ;;
        agents) ;;
    esac
}

[ "$MCP_CLAUDE" = 1 ] && case " $AGENTS " in *" claude "*) ;; *) AGENTS="$AGENTS claude" ;; esac
if [ -n "$AGENTS" ]; then
    if [ -z "$bin" ]; then
        say "MCP servers skipped: no sitescry binary installed or on PATH"
    else
        for a in $AGENTS; do mcp_for "$a"; done
    fi
fi

if [ -n "$AGENTS_MD" ]; then
    if grep -q '<!-- sitescry:start -->' "$AGENTS_MD" 2>/dev/null; then
        say "$AGENTS_MD already has a sitescry section; left it as it is"
    else
        skill_ref="${skill_dirs:-https://github.com/$REPO/blob/main/skills/sitescry}/SKILL.md"
        mkdir -p "$(dirname "$AGENTS_MD")"
        [ -s "$AGENTS_MD" ] && printf '\n' >> "$AGENTS_MD"
        cat >> "$AGENTS_MD" <<EOF
<!-- sitescry:start -->
## Scraping and site checks: sitescry

Before scraping a site or spending a browser on it, run \`sitescry URL --json\` (or the MCP tool
\`scan\`) and act on \`verdict.strategy\`: platform_api (call the API it names), static_fetch
(\`sitescry fetch URL --markdown\` or \`--json\`), js_rendering (rescan with \`--try-browser\`),
residential_ip (stop and ask), blocked (stop: a person must solve a captcha). Full guide:
$skill_ref
<!-- sitescry:end -->
EOF
        say "Added a sitescry section to $AGENTS_MD"
    fi
fi

if [ -n "$bin" ]; then
    cat <<EOF

For any other MCP client, add a local (stdio) server named sitescry that runs: $bin mcp
  Most clients (Windsurf/Devin, Kiro, Cline, Roo Code, Claude Desktop):
    { "mcpServers": { "sitescry": { "command": "$bin", "args": ["mcp"] } } }
  OpenCode (opencode.json, under "mcp", or "mcp"."servers" in newer versions):
    "sitescry": { "type": "local", "command": ["$bin", "mcp"] }
  Goose: goose configure, add a command-line extension that runs: $bin mcp
EOF
fi
