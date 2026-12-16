#!/usr/bin/env bash
# One-shot setup for the DCC dev container (Linux). Run as YOURSELF, not root:
#
#   curl -fsSL https://raw.githubusercontent.com/DCC-BS/dcc-devcontainer/main/install.sh | bash
#
# What it does (safe to re-run):
#   1. checks the prerequisites and tells you what is missing
#   2. sudo scripts/setup-host.sh: sandbox user devbox-$USER with its own
#      rootless docker daemon + the workspace root (see README → How it works)
#   3. clones this repo into <workspace-root>/.devcontainer (or pulls it)
#   4. asks whether to switch your docker CLI to the sandbox (context "devbox")
#   5. asks for your chezmoi dotfiles repo and adds DOTFILES_REPO to your
#      shell config
#   6. prints the remaining manual steps (Proton Pass secrets, first start)
#
# Settings (environment variables, all optional):
#   DCC_WORKSPACE      workspace root            (default /srv/devbox-$USER/workspace)
#   DCC_REF            branch/tag of this repo   (default main)
#   DOTFILES_REPO      skip the dotfiles question and use this repo
#   DCC_USE_CONTEXT    yes|no: switch to the devbox context without asking
#   DCC_YES=1          non-interactive: accept all defaults
set -euo pipefail

REPO_URL=https://github.com/DCC-BS/dcc-devcontainer.git
REF=${DCC_REF:-main}
WS=${DCC_WORKSPACE:-/srv/devbox-$USER/workspace}

bold() { printf '\n\033[1m==> %s\033[0m\n' "$*"; }
warn() { printf '\033[33mwarning:\033[0m %s\n' "$*" >&2; }
die() { printf '\033[31merror:\033[0m %s\n' "$*" >&2; exit 1; }

# `curl | bash` feeds this script on stdin: read answers from the terminal.
ask() { # ask <prompt> <default> -> answer on stdout
    local answer=""
    if [[ -z ${DCC_YES:-} && -r /dev/tty ]]; then
        read -r -p "$1 " answer </dev/tty 2>/dev/tty || true
    fi
    echo "${answer:-$2}"
}

# --- 1. prerequisites -------------------------------------------------------
bold "Checking prerequisites"
[[ $(uname -s) == Linux ]] || die "Linux only."
[[ $EUID -ne 0 ]] || die "run as your own user, not root (the script uses sudo where needed)."

missing=()
for cmd in git sudo docker dockerd-rootless-setuptool.sh machinectl loginctl setfacl newuidmap newgidmap; do
    command -v "$cmd" >/dev/null 2>&1 || missing+=("$cmd")
done
if ((${#missing[@]})); then
    echo "Missing: ${missing[*]}"
    if command -v rpm-ostree >/dev/null 2>&1; then
        echo "Fedora Atomic (add the Docker CE repo to /etc/yum.repos.d first, then reboot after layering):"
        echo "  sudo rpm-ostree install docker-ce docker-ce-cli docker-ce-rootless-extras"
    elif command -v dnf >/dev/null 2>&1; then
        echo "Fedora/RHEL (Docker CE repo: https://docs.docker.com/engine/install/fedora/):"
        echo "  sudo dnf install git docker-ce docker-ce-cli docker-ce-rootless-extras systemd-container acl shadow-utils"
    elif command -v apt-get >/dev/null 2>&1; then
        echo "Debian/Ubuntu (Docker CE repo: https://docs.docker.com/engine/install/ubuntu/):"
        echo "  sudo apt-get install git docker-ce docker-ce-cli docker-ce-rootless-extras systemd-container acl uidmap"
    fi
    die "install the missing tools, then run this again."
fi
if ! command -v devcontainer >/dev/null 2>&1 && ! command -v code >/dev/null 2>&1; then
    warn "neither the devcontainer CLI nor VS Code found: install one to start the container (npm i -g @devcontainers/cli)."
fi
echo "ok"

# --- 2. sandbox + workspace root ------------------------------------------
bold "Setting up the sandbox (sudo) for workspace $WS"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
git clone -q --depth 1 --branch "$REF" "$REPO_URL" "$tmp/repo"
sudo DCC_INSTALLER=1 "$tmp/repo/scripts/setup-host.sh" "$WS"

# --- 3. this repo in the workspace -----------------------------------------
bold "Installing the dev container config into $WS/.devcontainer"
if [[ -d $WS/.devcontainer/.git ]]; then
    git -C "$WS/.devcontainer" pull -q --ff-only || warn "could not update $WS/.devcontainer (local changes?), left as is."
else
    git clone -q --branch "$REF" "$REPO_URL" "$WS/.devcontainer"
fi
echo "ok"

# --- 4. docker context --------------------------------------------------------
bold "Docker context"
current=$(docker context show 2>/dev/null || echo "?")
if [[ $current == devbox ]]; then
    echo "already using the devbox context"
else
    choice=${DCC_USE_CONTEXT:-$(ask "Switch your docker CLI (and VS Code) to the sandbox now? Current: $current. [Y/n]" y)}
    if [[ $choice =~ ^[Yy] ]]; then
        docker context use devbox >/dev/null
        echo "switched. Back to your own daemon: docker context use $current"
    else
        echo "not switched. Before starting the container: docker context use devbox"
    fi
fi

# --- 5. dotfiles --------------------------------------------------------------
bold "Dotfiles"
case ${SHELL##*/} in
    zsh) rc=$HOME/.zshrc ;;
    bash) rc=$HOME/.bashrc ;;
    *) rc=$HOME/.profile ;;
esac
existing=$(grep -sE '^export DOTFILES_REPO=' "$rc" | tail -1 | sed -E 's/^export DOTFILES_REPO=//; s/^"//; s/"$//' || true)
repo=${DOTFILES_REPO:-$(ask "Your chezmoi dotfiles repo (URL, empty = none)${existing:+ [$existing]}:" "$existing")}
if [[ -n $repo && $repo != "$existing" ]]; then
    sed -i '/^export DOTFILES_REPO=/d' "$rc" 2>/dev/null || true
    printf '\n# DCC dev container: personal dotfiles (chezmoi)\nexport DOTFILES_REPO="%s"\n' "$repo" >>"$rc"
    echo "added DOTFILES_REPO to $rc. Open a new terminal (and restart VS Code) to pick it up."
elif [[ -n $repo ]]; then
    echo "DOTFILES_REPO already set in $rc"
else
    echo "none. The container works without dotfiles, but then has no secrets. Example: https://github.com/swordbreaker/dotfiles-bs-dev"
fi

# --- 6. what is left ------------------------------------------------------
cat <<EOF

$(printf '\033[1m')Done.$(printf '\033[0m') Remaining manual steps (README → Quick start, steps 4–7):

  Proton Pass (once per person):
    - vault "Devcontainer", item "env", one custom field per secret:
      CLAUDE_CODE_OAUTH_TOKEN (claude setup-token), GH_TOKEN, ZAI_API_KEY, …
    - a token that can only read that vault:
        pass-cli personal-access-token create --name devcontainer --expiration 1y
        pass-cli personal-access-token access grant --personal-access-token-name devcontainer --vault-name Devcontainer

  Start the container (from a NEW terminal):
    devcontainer up   --workspace-folder $WS
    devcontainer exec --workspace-folder $WS zsh
    or VS Code: open $WS → "Reopen in Container"

  Inside, once per machine:
    pass-cli login --pat '<token>' && chezmoi apply && exec zsh
EOF
