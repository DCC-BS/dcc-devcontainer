# dcc-devcontainer

One dev container for a **workspace root** — a plain directory holding one or
more git repos. Clone this repo into the workspace root as `.devcontainer/`,
open it, and its contents appear in the container **at the same path**:

```
/srv/devbox-<you>/workspace/   # workspace root, opened in the container
├── .devcontainer/             # this repo (owned by you, read-only to the container)
├── .host/                     # created by setup-host.sh, staged per start (read-only to the container)
├── text-mate-frontend/
└── text-mate-backend/
```

One container, one VS Code window, all apps. Each project's tools come from
its own `mise.toml` — nothing project-specific is baked in here.

Linux hosts only (Docker Desktop on macOS/Windows is not supported yet).

## Security model

The container gets a docker socket, your git credentials and your coding
agent's login — so code inside it (a malicious dependency, a mise hook, an
agent gone wrong) can use all of that. What it must **not** get is your host
account. So the container runs on a **per-person sandbox docker daemon**:

```
host user  <you>                       host user  devbox-<you>  (created by setup-host.sh)
├─ ~/.ssh, ~/.claude, browser, …       ├─ its own rootless dockerd   ← GPUs via NVIDIA CDI
│                                      ├─ dev container + sidecars (vllm, docling, …)
└─ owns .devcontainer/ and .host/ ───► └─ workspace repos
```

| A breakout from the container gets | It does **not** get |
| --- | --- |
| the workspace repos | your home directory, SSH keys, host `~/.gitconfig` |
| your fine-grained GitHub token (only the repos you granted) | your host Claude/agent sessions and API keys |
| the agent login you made inside the container | a way to run code as you (`.devcontainer/` and `.host/` are not writable by the sandbox) |
| the sandbox's docker daemon, GPUs, network | your own or the rootful docker daemon |

Hardening details:

- `initializeCommand` (runs on the host as you) **refuses to start** unless
  docker points at your sandbox daemon — it never falls back to another one.
- The workspace root is sticky and owned by you: the sandbox can add repos but
  cannot replace `.devcontainer/` or `.host/`.
- Repos owned by the sandbox are "dubious ownership" for git on the host, so
  git hooks planted from inside the container do not run as you. Do git work
  inside the container; don't add these repos to `safe.directory`.
- No host files are mounted besides the workspace: git identity and
  (opt-in) agent settings are **copied** into `.host/`, credentials never are.
- The image is pinned by digest.

Known remaining trade-offs: SELinux confinement is off (`label=disable`) and
`mise trust --all` trusts every `mise.toml` in the workspace — both are
contained by the sandbox account.

## Setup (once per person and machine)

Prerequisites: Docker Engine with `docker-ce-rootless-extras`,
`systemd-container` (machinectl), `acl`, `uidmap`/`shadow-utils`; for GPUs the
NVIDIA Container Toolkit with a CDI spec
(`sudo nvidia-ctk cdi generate --output=/etc/cdi/nvidia.yaml`).

```bash
git clone https://github.com/DCC-BS/dcc-devcontainer.git /tmp/dcc-devcontainer
sudo /tmp/dcc-devcontainer/scripts/setup-host.sh /srv/devbox-$USER/workspace
docker context use devbox                         # point docker (and VS Code) at the sandbox
git clone https://github.com/DCC-BS/dcc-devcontainer.git /srv/devbox-$USER/workspace/.devcontainer
devcontainer up --workspace-folder /srv/devbox-$USER/workspace   # or VS Code → "Reopen in Container"
devcontainer exec --workspace-folder /srv/devbox-$USER/workspace zsh
```

`setup-host.sh` is idempotent and per person (`devbox-<you>`), so it also
works on a shared GPU server. It warns if you are in the `docker` group —
that group is root on the host; leave it.

`docker context use devbox` switches your docker CLI globally. Prefer per
shell? `export DOCKER_HOST=unix:///run/user/<sandbox-uid>/docker.sock` (the
setup script prints the path) — VS Code must then be started from that shell.

**Repos:** clone them inside the container (they then belong to the sandbox).
To bring existing clones over:
`sudo rsync -a --chown=devbox-$USER:devbox-$USER ~/code/<project>/ /srv/devbox-$USER/workspace/<project>/`

## First start: log in inside the container

Credentials are per person, live only in named volumes on your sandbox
daemon, and survive container rebuilds.

**GitHub** — create a
[fine-grained personal access token](https://github.com/settings/personal-access-tokens/new):
resource owner `DCC-BS`, only the repositories you work on, permission
*Contents: read and write* (plus *Pull requests* if you open PRs from the
container), with an expiry. Then, inside the container:

```bash
gh auth login        # GitHub.com → HTTPS → paste the token
```

git uses it through `gh` automatically; SSH remotes (`git@github.com:…`) are
rewritten to HTTPS, so existing clones work unchanged. Your `user.name` /
`user.email` are copied from your host `~/.gitconfig` on every start.

**Coding agent** — log in inside the container (e.g. `claude`, then `/login`).
Prefer separate API keys for the container, with a spending limit, so you can
revoke them independently of your host setup.

**Agent settings (opt-in)** — to bring your settings (not credentials) along,
copy [`examples/host-sync.sh`](examples/host-sync.sh) to
`~/.config/devcontainer/host-sync.sh` and keep the agents you use. It runs on
the host before every start; the container copies the staged files into the
agent volumes. Files that look like they contain secrets are skipped.

## Tooling: mise, lazily

| Event | What happens |
| --- | --- |
| `devcontainer up` (create) | `mise trust --all` trusts every `mise.toml` in the workspace (skips `node_modules`, respects `.gitignore`) |
| first `cd` into a project | missing tools auto-install (`MISE_AUTO_INSTALL=true`), then the project's `postinstall` hook runs (`bun install` / `uv sync` / Playwright browsers) |
| first shell | project `enter` hook reminds you to `mise r pass-login` if pass-cli isn't logged in |

One pass-cli login covers every project in the workspace.

## Docker and GPUs inside the container

`docker` / `docker compose` inside the container talk to your sandbox daemon.
Sidecars it starts are reachable at `localhost:PORT` (shared network
namespace). Because the workspace has the same path inside and outside,
relative bind mounts in compose files (`./nginx.conf`) just work.

GPUs come from the host's NVIDIA CDI spec. In compose files, use either

```yaml
deploy:
    resources:
        reservations:
            devices:
                - driver: nvidia
                  device_ids: ["0"]
                  capabilities: [gpu]
```

or `devices: ["nvidia.com/gpu=0"]`. **Do not use `runtime: nvidia`** — the
sandbox daemon has no nvidia runtime registered, and the device reservations
above are all that's needed.

Model caches (`HF_HOME`, `HUGGING_FACE_CACHE_DIR`) must be paths the sandbox
can read — put them under the workspace root or the sandbox's home, not in
your home directory.

## Dotfiles

Optional, set **before** `devcontainer up` — they apply only at container
create: add a `dotfiles` block to `devcontainer.json`. The repo is cloned
inside the container and the install command runs once:

```jsonc
"dotfiles": {
    "repository": "your-name/dotfiles",
    "targetPath": "~/dotfiles",
    "installCommand": "~/dotfiles/install.sh"
}
```

Re-apply by recreating:
`devcontainer up --workspace-folder <workspace-root> --remove-existing-container`.

In VS Code: open the workspace root, `F1` → **Dev Containers: Reopen in
Container**. Browser access to dev servers runs through VS Code port
auto-forward — `devcontainer exec` shells don't see that forwarding, so run
dev servers in a VS Code-attached terminal when you need browser access.

## Project-specific extras

Not baked in (this file stays generic). Per project, consider adding
`customizations.vscode` extension lists.
