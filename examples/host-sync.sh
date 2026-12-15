#!/usr/bin/env bash
# Example personal settings sync. To opt in, copy it to
#   ~/.config/devcontainer/host-sync.sh
# and keep only the agents you use. host-init.sh runs it on the HOST before
# every container start, with the staging directory as $1.
#
# Stage SETTINGS ONLY — never credentials. Anything staged is readable inside
# the container. Log in to your agents inside the container instead; that
# login stays in a docker volume of your sandbox (see README).
set -euo pipefail

DEST=${1:?usage: host-sync.sh <staging-dir>}

# Skip a settings file that looks like it embeds secrets (e.g. an "env" block
# with API keys) rather than leak it into the container.
looks_secret() {
    grep -qiE '"[A-Z0-9_]*(API_KEY|TOKEN|SECRET|PASSWORD)[A-Z0-9_]*"[[:space:]]*:' "$1"
}

stage() { # stage <src-dir> <dest-subdir> <file>...
    local from=$1 to=$DEST/$2
    shift 2
    [[ -d $from ]] || return 0
    mkdir -p "$to"
    for f in "$@"; do
        [[ -f $from/$f ]] || continue
        if looks_secret "$from/$f"; then
            echo "host-sync: skipping $from/$f — it looks like it contains secrets" >&2
            continue
        fi
        cp "$from/$f" "$to/$f"
    done
}

# Claude Code: memory, settings, keybindings. NOT .credentials.json or
# ~/.claude.json (OAuth session, MCP server config with tokens).
stage "$HOME/.claude" claude CLAUDE.md settings.json keybindings.json

# omp (oh-my-pi): settings and model catalog. NOT agent.db (provider keys).
stage "$HOME/.omp/agent" omp config.yml models.db
