#!/usr/bin/env bash
# One-shot setup for the DCC dev container (Linux). Run as YOURSELF, not root:
#
#   curl -fsSL https://raw.githubusercontent.com/DCC-BS/dcc-devcontainer/main/install.sh | bash
#
# What it does (safe to re-run):
#   1. checks the prerequisites and tells you what is missing
#   2. sudo scripts/setup-host.sh: sandbox user devbox-$USER with its own
#      rootless docker daemon + the workspace root (see README → How it works)
#   3. clones this repo into <workspace-root>/.devcontainer (or pulls it) and
#      installs the `dccdev` command (~/.local/bin/dccdev: dccdev up, dccdev zsh)
#   4. asks whether to switch your docker CLI to the sandbox (context "devbox")
#   5. asks for your chezmoi dotfiles repo and adds DOTFILES_REPO to your
#      shell config
#   6. asks whether to add "Host dccdev" to ~/.ssh/config (ssh into the
#      container: Zed, VS Code Remote-SSH, terminal)
#   7. prints the remaining manual steps (Proton Pass secrets, first start)
#
# Settings (environment variables, all optional):
#   DCC_WORKSPACE      workspace root            (default /srv/devbox-$USER/workspace)
#   DCC_REF            branch/tag of this repo   (default main)
#   DOTFILES_REPO      skip the dotfiles question and use this repo
#   DCC_USE_CONTEXT    yes|no: switch to the devbox context without asking
#   DCC_SSH_CONFIG     yes|no: add the ssh config entry without asking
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

# Package manager, for the install hints below.
if command -v rpm-ostree >/dev/null 2>&1; then
    PKG="sudo rpm-ostree install" UIDMAP=shadow-utils
    DOCKER_NOTE="Docker CE: add its repo to /etc/yum.repos.d (https://docs.docker.com/engine/install/fedora/), layer the packages, then reboot."
elif command -v dnf >/dev/null 2>&1; then
    PKG="sudo dnf install" UIDMAP=shadow-utils
    DOCKER_NOTE="Docker CE: add its repo first (https://docs.docker.com/engine/install/fedora/)."
elif command -v apt-get >/dev/null 2>&1; then
    PKG="sudo apt-get install" UIDMAP=uidmap
    DOCKER_NOTE="Docker CE: add its repo first (https://docs.docker.com/engine/install/ubuntu/)."
else
    PKG="install" UIDMAP=uidmap DOCKER_NOTE="Docker CE: https://docs.docker.com/engine/install/"
fi

has() { local c; for c; do command -v "$c" >/dev/null 2>&1 || return 1; done; }
has_vscode() { has code || has codium || flatpak info com.visualstudio.code >/dev/null 2>&1; }
has_cdi() { [[ -e /etc/cdi/nvidia.yaml || -e /var/run/cdi/nvidia.yaml ]]; }

failed=0
check() { # check required|optional <label> <hint> <test command…>
    local kind=$1 label=$2 hint=$3
    shift 3
    if "$@"; then
        printf '  \033[32m✓\033[0m %s\n' "$label"
    elif [[ $kind == required ]]; then
        printf '  \033[31m✗\033[0m %-28s %s\n' "$label" "$hint"
        failed=1
    else
        printf '  \033[33m!\033[0m %-28s %s\n' "$label" "$hint"
    fi
}

echo "Required:"
check required "git" "$PKG git" has git
check required "sudo" "$PKG sudo" has sudo
check required "docker CLI" "$PKG docker-ce-cli" has docker
check required "rootless docker" "$PKG docker-ce docker-ce-rootless-extras" has dockerd-rootless-setuptool.sh
check required "systemd-container" "$PKG systemd-container" has machinectl loginctl
check required "acl" "$PKG acl" has setfacl
check required "uidmap" "$PKG $UIDMAP" has newuidmap newgidmap
check required "devcontainer CLI (dccdev)" "npm i -g @devcontainers/cli  (or: mise use -g devcontainer-cli)" has devcontainer
echo "Optional:"
check optional "VS Code" "only for \"Reopen in Container\": https://code.visualstudio.com" has_vscode
check optional "pass-cli (host)" "to create the Proton Pass token: mise use -g aqua:protonpass/pass-cli" has pass-cli
check optional "claude (host)" "to create CLAUDE_CODE_OAUTH_TOKEN: curl -fsSL https://claude.ai/install.sh | bash" has claude
if has nvidia-smi; then
    check optional "NVIDIA CDI spec (GPUs)" "sudo nvidia-ctk cdi generate --output=/etc/cdi/nvidia.yaml" has_cdi
fi

if ((failed)); then
    [[ $(has docker && has dockerd-rootless-setuptool.sh && echo ok) == ok ]] || echo "  $DOCKER_NOTE"
    die "install the missing (✗) tools, then run this again."
fi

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

bold "Installing the dccdev command"
BIN=$HOME/.local/bin
mkdir -p "$BIN"
ln -sfn "$WS/.devcontainer/scripts/dccdev" "$BIN/dccdev"
echo "$BIN/dccdev → $WS/.devcontainer/scripts/dccdev"
case ":$PATH:" in
    *":$BIN:"*) ;;
    *) warn "$BIN is not on your PATH: add  export PATH=\"\$HOME/.local/bin:\$PATH\"  to your shell config." ;;
esac

# --- 4. docker context --------------------------------------------------------
bold "Docker context"
current=$(docker context show 2>/dev/null || echo "?")
if [[ $current == devbox ]]; then
    echo "already using the devbox context"
else
    choice=${DCC_USE_CONTEXT:-$(ask "Switch your docker CLI and VS Code to the sandbox now? (dccdev works either way) Current: $current. [Y/n]" y)}
    if [[ $choice =~ ^[Yy] ]]; then
        docker context use devbox >/dev/null
        echo "switched. Back to your own daemon: docker context use $current"
    else
        echo "not switched. dccdev works anyway; for VS Code: docker context use devbox"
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
    echo "added DOTFILES_REPO to $rc. Load it with: source $rc  (and restart VS Code)."
elif [[ -n $repo ]]; then
    echo "DOTFILES_REPO already set in $rc"
else
    echo "none. The container works without dotfiles, but then has no secrets. Example: https://github.com/swordbreaker/dotfiles-bs-dev"
fi

# --- 6. SSH access --------------------------------------------------------
bold "SSH access (Zed, VS Code Remote-SSH, ssh dccdev)"
choice=${DCC_SSH_CONFIG:-$(ask "Add 'Host dccdev' to ~/.ssh/config? [Y/n]" y)}
if [[ $choice =~ ^[Yy] ]]; then
    "$WS/.devcontainer/scripts/dccdev" ssh-config
else
    echo "skipped. Later: dccdev ssh-config"
fi

# --- 7. what is left ------------------------------------------------------
cat <<EOF

$(printf '\033[1m')Done.$(printf '\033[0m') Remaining manual steps (README → Quick start, steps 4–7):

  Proton Pass (once per person):
    - vault "Devcontainer", item "env", one custom field per secret:
      CLAUDE_CODE_OAUTH_TOKEN (claude setup-token), GH_TOKEN, ZAI_API_KEY, …
    - a token that can only read that vault:
        pass-cli personal-access-token create --name devcontainer --expiration 1y
        pass-cli personal-access-token access grant --personal-access-token-name devcontainer --vault-name Devcontainer

  Start the container. Load your shell config first, so DOTFILES_REPO is set:
    source $rc
    dccdev up        # create/start, applies your dotfiles
    dccdev zsh       # shell inside (dccdev help: exec, rebuild, update, stop, status)
    ssh dccdev       # or connect over SSH (Zed: Project: Open Remote → SSH → dccdev)
    or VS Code (docker context devbox): open $WS → "Reopen in Container"

  Log in to Proton Pass, once per machine (asks for the token, hidden):
    dccdev login     # logs in inside the container and renders your secrets
EOF
