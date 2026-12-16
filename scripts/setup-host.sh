#!/usr/bin/env bash
# One-time host setup for the dev container's sandbox (Linux only).
#
#   sudo ./scripts/setup-host.sh /srv/devbox-$USER/workspace
#
# Creates, for the person running sudo (SUDO_USER):
#   - a sandbox user  devbox-<you>  with its own ROOTLESS docker daemon (GPUs
#     via the host's NVIDIA CDI spec). The dev container and the sidecars run
#     there, so a breakout reaches that empty account, not your home.
#   - the workspace root (outside your home), writable by the sandbox, with
#     the sticky bit so the sandbox cannot replace your .devcontainer/ or .host/
#   - <workspace-root>/.host/ (you own it, the sandbox can only read it):
#     docker.sock symlink, git identity
#   - a docker context "devbox" for your own account
#
# Safe to re-run. Per person, so it also works on shared GPU servers.
set -euo pipefail

die() { echo "setup-host: $*" >&2; exit 1; }
info() { echo "==> $*"; }

[[ $EUID -eq 0 ]] || die "run with sudo: sudo $0 <workspace-root>"
HUMAN=${SUDO_USER:-}
[[ -n $HUMAN && $HUMAN != root ]] || die "run via sudo from your own account, not as root"
[[ $# -eq 1 ]] || die "usage: sudo $0 <workspace-root>   (e.g. /srv/devbox-$HUMAN/workspace)"

HUMAN_HOME=$(getent passwd "$HUMAN" | cut -d: -f6)
WS=$(realpath -m "$1")
case "$WS/" in
    "$HUMAN_HOME"/*) die "workspace must be outside your home ($HUMAN_HOME): the sandbox would need access to it" ;;
esac

SANDBOX="devbox-$HUMAN"
SANDBOX=${SANDBOX:0:32}

# --- prerequisites ----------------------------------------------------------
for cmd in dockerd-rootless-setuptool.sh machinectl loginctl setfacl newuidmap newgidmap docker; do
    command -v "$cmd" >/dev/null || die "missing '$cmd' (packages: docker-ce-rootless-extras, systemd-container, acl, shadow-utils/uidmap)"
done
SETUPTOOL=$(command -v dockerd-rootless-setuptool.sh)

if grep -qx docker <<<"$(id -nG "$HUMAN" | tr ' ' '\n')"; then
    echo "WARNING: $HUMAN is in the 'docker' group — that is root on this host for anything" >&2
    echo "         running as you. Consider: sudo gpasswd -d $HUMAN docker" >&2
fi

# --- sandbox user -----------------------------------------------------------
if ! id "$SANDBOX" >/dev/null 2>&1; then
    info "creating sandbox user $SANDBOX"
    useradd --create-home --shell /bin/bash --comment "dev container sandbox for $HUMAN" "$SANDBOX"
fi
SANDBOX_UID=$(id -u "$SANDBOX")
SANDBOX_HOME=$(getent passwd "$SANDBOX" | cut -d: -f6)
chmod 700 "$SANDBOX_HOME"

grep -q "^$SANDBOX:" /etc/subuid || die "$SANDBOX has no /etc/subuid range — add one: usermod --add-subuids <from>-<to> $SANDBOX (and --add-subgids)"
grep -q "^$SANDBOX:" /etc/subgid || die "$SANDBOX has no /etc/subgid range — add one: usermod --add-subgids <from>-<to> $SANDBOX"

loginctl enable-linger "$SANDBOX"
# wait for the user manager (and /run/user/<uid>) to come up
for _ in $(seq 50); do [[ -d /run/user/$SANDBOX_UID ]] && break; sleep 0.2; done
[[ -d /run/user/$SANDBOX_UID ]] || die "/run/user/$SANDBOX_UID did not appear after enable-linger"

as_sandbox() { machinectl -q shell "$SANDBOX@" /bin/bash -lc "$1"; }

# --- rootless docker for the sandbox ---------------------------------------
install -d -o "$SANDBOX" -g "$SANDBOX" -m 700 "$SANDBOX_HOME/.config" "$SANDBOX_HOME/.config/docker"
if [[ ! -f $SANDBOX_HOME/.config/docker/daemon.json ]]; then
    # NVIDIA GPUs via CDI (nvidia-ctk cdi generate --output=/etc/cdi/nvidia.yaml);
    # compose `deploy.resources.reservations.devices: driver: nvidia` and
    # `devices: [nvidia.com/gpu=N]` both work. `runtime: nvidia` does not.
    printf '{\n    "cdi-spec-dirs": ["/etc/cdi", "/var/run/cdi"]\n}\n' >"$SANDBOX_HOME/.config/docker/daemon.json"
    chown "$SANDBOX:$SANDBOX" "$SANDBOX_HOME/.config/docker/daemon.json"
fi
[[ -e /etc/cdi/nvidia.yaml || -e /var/run/cdi/nvidia.yaml ]] || \
    echo "NOTE: no NVIDIA CDI spec found — for GPUs run: sudo nvidia-ctk cdi generate --output=/etc/cdi/nvidia.yaml" >&2

if [[ ! -f $SANDBOX_HOME/.config/systemd/user/docker.service ]]; then
    info "installing rootless docker for $SANDBOX"
    as_sandbox "$SETUPTOOL install"
fi

# Give YOU (only you) access to the sandbox daemon's socket. The socket is
# recreated on every daemon start, so the ACL is re-applied each time.
DROPIN_DIR=$SANDBOX_HOME/.config/systemd/user/docker.service.d
install -d -o "$SANDBOX" -g "$SANDBOX" -m 755 "$DROPIN_DIR"
cat >"$DROPIN_DIR/10-socket-acl.conf" <<EOF
# Managed by dcc-devcontainer scripts/setup-host.sh
[Service]
ExecStartPost=/bin/sh -c 'i=0; while [ ! -S %t/docker.sock ] && [ \$\$i -lt 120 ]; do sleep 0.5; i=\$\$((i+1)); done; setfacl -m u:$HUMAN:x %t && setfacl -m u:$HUMAN:rw %t/docker.sock'
EOF
chown "$SANDBOX:$SANDBOX" "$DROPIN_DIR/10-socket-acl.conf"
as_sandbox "systemctl --user daemon-reload; systemctl --user enable docker >/dev/null 2>&1; systemctl --user restart docker"

SOCK=/run/user/$SANDBOX_UID/docker.sock
for _ in $(seq 60); do sudo -u "$HUMAN" test -r "$SOCK" -a -w "$SOCK" && break; sleep 0.5; done
sudo -u "$HUMAN" test -r "$SOCK" -a -w "$SOCK" || die "$HUMAN cannot access $SOCK — check: machinectl shell $SANDBOX@ /bin/systemctl --user status docker"

# --- workspace root ---------------------------------------------------------
info "preparing workspace root $WS"
install -d -m 755 "$(dirname "$WS")"
install -d -o "$HUMAN" -g "$HUMAN" -m 1755 "$WS"
chmod 1755 "$WS"   # sticky: the sandbox cannot rename/delete entries it does not own
setfacl -m "u:$SANDBOX:rwx" "$WS"

HOSTDIR=$WS/.host
install -d -o "$HUMAN" -g "$SANDBOX" -m 2750 "$HOSTDIR"   # you write, sandbox reads
ln -sfn "$SOCK" "$HOSTDIR/docker.sock"
chown -h "$HUMAN:$SANDBOX" "$HOSTDIR/docker.sock"

# --- docker context for your own account -----------------------------------
if ! sudo -H -u "$HUMAN" docker context inspect devbox >/dev/null 2>&1; then
    sudo -H -u "$HUMAN" docker context create devbox --description "dev container sandbox ($SANDBOX)" \
        --docker "host=unix://$SOCK" >/dev/null
fi

GPU_NOTE=""
if grep -q cdi <<<"$(sudo -H -u "$HUMAN" DOCKER_HOST="unix://$SOCK" docker info --format '{{json .CDISpecDirs}}' 2>/dev/null)"; then
    GPU_NOTE=" (CDI enabled)"
fi

if [[ -n ${DCC_INSTALLER:-} ]]; then
    echo "Sandbox daemon: $SOCK$GPU_NOTE"
    exit 0
fi

cat <<EOF

Done. Sandbox daemon: $SOCK$GPU_NOTE

Next steps (as $HUMAN, without sudo):
  1. Point docker at the sandbox:      docker context use devbox
     (or per shell: export DOCKER_HOST=unix://$SOCK)
  2. Clone the dev container config:   git clone https://github.com/DCC-BS/dcc-devcontainer.git $WS/.devcontainer
  3. Put your repos in the workspace — clone them INSIDE the container (preferred), or copy existing ones:
       sudo rsync -a --chown=$SANDBOX:$SANDBOX ~/code/<project>/ $WS/<project>/
  4. devcontainer up --workspace-folder $WS     (or open $WS in VS Code → Reopen in Container)
  5. Inside the container, once per machine:   pass-cli login --pat <token> && chezmoi apply   (needs DOTFILES_REPO, see README)
EOF
