#!/usr/bin/env bash
# postStartCommand: runs INSIDE the container on every start.
# Copies the non-secret agent settings staged by host-init.sh into the agent
# volumes. Logins/credentials are never staged — they live only in the
# volumes, created by logging in once inside the container.
set -euo pipefail

SRC=${DEVCONTAINER_WORKSPACE:?}/.host/agent-settings
[[ -d $SRC ]] || exit 0

copy() { # copy <src-subdir> <dest-dir> <file>...
    local from=$SRC/$1 to=$2
    shift 2
    [[ -d $from ]] || return 0
    mkdir -p "$to"
    for f in "$@"; do
        [[ -f $from/$f ]] && install -m 600 "$from/$f" "$to/$f"
    done
    return 0
}

copy claude "${CLAUDE_CONFIG_DIR:-/root/.claude}" CLAUDE.md settings.json keybindings.json
copy omp /root/.omp/agent config.yml models.db
