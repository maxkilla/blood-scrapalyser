#!/bin/sh
# Install sitescry from a GitHub release: the binary, and optionally the agent skill and the MCP
# server in Claude Code.
#
#   curl -fsSL https://raw.githubusercontent.com/maxkilla/sitescry/main/install.sh | sh
#   curl -fsSL https://raw.githubusercontent.com/maxkilla/sitescry/main/install.sh | sh -s -- --claude
#
# Run with --help for the options.
set -eu

REPO="maxkilla/sitescry"
RELEASES="${SITESCRY_RELEASES:-https://github.com/$REPO/releases}"
RAW="${SITESCRY_RAW:-https://raw.githubusercontent.com/$REPO}"
VERSION="${SITESCRY_VERSION:-latest}"
BIN_DIR="${SITESCRY_BIN_DIR:-$HOME/.local/bin}"
SKILLS=""
MCP_CLAUDE=0
BINARY=1

usage() {
    cat <<'EOF'
Install sitescry (https://github.com/maxkilla/sitescry).

Usage: install.sh [options]

  --version TAG     Release to install, such as v0.2.0 (default: the latest published release)
  --bin-dir DIR     Where the binary goes (default: ~/.local/bin)
  --skill WHERE     Also install the agent skill. WHERE is claude (~/.claude/skills),
                    agents (~/.agents/skills, read by Codex, Cursor, OpenCode, Gemini CLI and
                    others) or a directory. Repeat for several.
  --mcp-claude      Register `sitescry mcp` with Claude Code (claude mcp add --scope user)
  --claude          Same as --skill claude --mcp-claude
  --no-binary       Skip the binary; install only the skill (uses the sitescry on PATH for MCP)
  -h, --help        This help

Binaries exist for Linux x86-64 and macOS arm64 (Apple silicon).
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
        --claude) SKILLS="$SKILLS
claude"; MCP_CLAUDE=1; shift ;;
        --no-binary) BINARY=0; shift ;;
        -h|--help) usage; exit 0 ;;
        *) usage >&2; die "unknown option: $1" ;;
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
    [ -n "$tag" ] || die "no published release found at $RELEASES (or --version is not like v0.2.0). Build from source: https://github.com/$REPO#build-from-source"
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
if [ -n "$SKILLS" ]; then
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
    printf '%s\n' "$SKILLS" | while IFS= read -r where; do
        [ -n "$where" ] || continue
        case "$where" in
            claude) dir="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/skills" ;;
            agents) dir="$HOME/.agents/skills" ;;
            *) dir="$where" ;;
        esac
        mkdir -p "$dir/sitescry"
        cp -R "$skill_src/." "$dir/sitescry/"
        say "Installed the skill to $dir/sitescry"
    done
fi

if [ "$MCP_CLAUDE" = 1 ]; then
    if [ -z "$bin" ]; then
        say "Skipped the MCP server: no sitescry binary installed or on PATH"
    elif ! command -v claude >/dev/null 2>&1; then
        say "Skipped the MCP server: the claude command is not on PATH"
    elif claude mcp get sitescry >/dev/null 2>&1; then
        say "Claude Code already has an MCP server named sitescry; left it as it is"
    else
        claude mcp add --scope user sitescry -- "$bin" mcp >/dev/null
        say "Registered the sitescry MCP server with Claude Code (user scope)"
    fi
fi

if [ -n "$bin" ]; then
    cat <<EOF

For other MCP clients (Claude Desktop, Cursor, ...):
  { "mcpServers": { "sitescry": { "command": "$bin", "args": ["mcp"] } } }
EOF
fi
