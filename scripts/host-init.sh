#!/usr/bin/env bash
# initializeCommand: runs on the HOST, as you, before the container is
# created or started.
#
#   1. Refuses to continue unless setup-host.sh has run and the docker CLI
#      points at YOUR sandbox daemon — never silently falls back to your own
#      (or the rootful) daemon, which would undo the isolation.
#   2. Stages your git identity (user.name / user.email only) into .host/.
#   3. Stages your SSH PUBLIC keys (~/.ssh/*.pub and the agent's keys) as
#      .host/authorized_keys, for `ssh dccdev` (see container-ssh.sh).
#   (Personal settings and secrets come from your chezmoi dotfiles inside
#   the container, see README → "Dotfiles": nothing else is staged.)
#
# Everything staged lands in <workspace-root>/.host/, which the sandbox (and
# so the container) can read but not change.
set -euo pipefail

WS=${1:?usage: host-init.sh <workspace-root>}
HOSTDIR=$WS/.host
SETUP="sudo $WS/.devcontainer/scripts/setup-host.sh $WS"

die() {
    echo "" >&2
    echo "dcc-devcontainer: $*" >&2
    echo "" >&2
    exit 1
}

[[ -d $HOSTDIR && -L $HOSTDIR/docker.sock ]] || die "no sandbox set up for this workspace root. Run once:
    $SETUP"
[[ -S $HOSTDIR/docker.sock && -r $HOSTDIR/docker.sock && -w $HOSTDIR/docker.sock ]] || die "the sandbox docker daemon is not running or not accessible ($(readlink "$HOSTDIR/docker.sock")).
Re-run:  $SETUP"

sandbox_id=$(DOCKER_HOST="unix://$HOSTDIR/docker.sock" docker info --format '{{.ID}}' 2>/dev/null) ||
    die "cannot reach the sandbox docker daemon. Re-run:  $SETUP"
current_id=$(docker info --format '{{.ID}}' 2>/dev/null || true)
[[ $current_id == "$sandbox_id" ]] || die "docker currently points at a different daemon than your sandbox.
The container would be created there, with that daemon's rights. Switch first:
    docker context use devbox
or for this shell only:
    export DOCKER_HOST=unix://$(readlink "$HOSTDIR/docker.sock")"

umask 027 # files: you rw, sandbox group r (the dir is setgid to the sandbox group)

# --- git identity ------------------------------------------------------------
tmp=$(mktemp "$HOSTDIR/.gitconfig.XXXXXX")
for key in user.name user.email; do
    if val=$(git config --global --get "$key" 2>/dev/null); then
        git config --file "$tmp" "$key" "$val"
    fi
done
chmod 640 "$tmp"
mv -f "$tmp" "$HOSTDIR/gitconfig"

# --- SSH public keys (for ssh dccdev / editors over SSH) --------------------
# Public keys only: private keys never leave your account.
tmp=$(mktemp "$HOSTDIR/.authorized_keys.XXXXXX")
{
    cat "$HOME"/.ssh/*.pub 2>/dev/null || true
    ssh-add -L 2>/dev/null || true
} | grep -E '^(ssh|ecdsa|sk)-' | sort -u >"$tmp" || true
chmod 640 "$tmp"
mv -f "$tmp" "$HOSTDIR/authorized_keys"

# Left over from the removed agent-settings staging: drop it.
rm -rf "$HOSTDIR/agent-settings"
