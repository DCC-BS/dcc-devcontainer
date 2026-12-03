# dcc-devcontainer

One dev container for a **workspace root** — a plain directory holding one or
more git repos. Copy `.devcontainer/` into any directory, open it, and its
contents appear under `/workspace`:

```
<workspace-root>/            # opened in the container
├── .devcontainer/           # this folder
├── text-mate-frontend/      # → /workspace/text-mate-frontend
└── text-mate-backend/       # → /workspace/text-mate-backend
```

One container, one VS Code window, both apps. Each project's tools come from
its own `mise.toml` — nothing project-specific is baked in here.

## Quick start

```bash
cp -r dcc-devcontainer/.devcontainer <workspace-root>/
devcontainer up --workspace-folder <workspace-root>   # or: VS Code → "Reopen in Container"
devcontainer exec --workspace-folder <workspace-root> zsh
```

In VS Code: open the workspace root, `F1` → **Dev Containers: Reopen in
Container**. Browser access to dev servers runs through VS Code port
auto-forward (no `forwardPorts` list needed).

## Why container-root on rootless Docker is safe here

The "container writes pollute the host tree with subuid files" warning in the
per-repo devcontainers is a **DevPod local-folder workspace** artifact (its
agent manages the checkout). This setup bypasses DevPod entirely: plain
`devcontainer` CLI + your rootless Docker (`docker context ls` → `rootless`),
container runs as root, and rootless Docker maps container root to your host
uid — bind-mount writes are owned by `tobi`, same as host-native work.

What remains from the old setup: SELinux `label=disable` (Fedora keeps
bind-mounted files labeled `user_home_t`, which `container_t` may not touch).

## Tooling: mise, lazily

| Event | What happens |
| --- | --- |
| `devcontainer up` (create) | `mise trust --all` walks `/workspace` and trusts every `mise.toml` (skips `node_modules`, respects `.gitignore`) |
| first `cd` into a project | missing tools auto-install (`MISE_AUTO_INSTALL=true`), then the project's `postinstall` hook runs (`bun install` / `uv sync` / Playwright browsers) |
| first shell | project `enter` hook reminds you to `mise r pass-login` if pass-cli isn't logged in |

One pass-cli login covers every project in the workspace.

## Git credentials

**SSH (the primary path — all repos here use `git@github.com:…` remotes):**
the host agent socket is bind-mounted to `/ssh-agent`, and `SSH_AUTH_SOCK`
points there in both `containerEnv` (covers `devcontainer exec` / `docker
exec` shells) and `remoteEnv` (covers VS Code processes). Keys never leave
the host. GitHub host keys are pre-seeded by `postCreateCommand`
(`ssh-keyscan`) — without that, the first SSH git operation dies on the
interactive host-key prompt.

- Run `devcontainer up` from a session with a running agent (any graphical
  Fedora session has one; the socket must exist at create time).
- Your agent restarting replaces the socket inode — recreate the container.

**HTTPS:** your mounted `~/.gitconfig` sets a DevPod-only credential helper
(`!/usr/local/bin/devpod agent git-credentials`), which doesn't exist here.
`containerEnv` neutralizes it via `GIT_CONFIG_COUNT=1` +
`credential.helper=""` (env git config outranks the file; an empty helper
resets the list). For private HTTPS repos, use the SSH remote instead, or
once per container: `gh auth login && gh auth setup-git`.

Identity (`user.name`, `user.email`) comes from the same mounted
`~/.gitconfig`.

### Do I need to copy `~/.ssh` into the container?

No. The private key stays on the host — the container signs through the
mounted agent socket. Your `~/.ssh/config` holds only DevPod workspace
aliases, which are meaningless here and best left out. Host keys for GitHub
are seeded at create time.

If you later add non-GitHub SSH remotes, mount just `known_hosts` (read-only,
no keys):

```jsonc
"source=${localEnv:HOME}/.ssh/known_hosts,target=/root/.ssh/known_hosts,type=bind,readonly"
```

## Networking: sidecars on localhost

Backend sidecars (vllm, docling) are started with `mise run up` inside the
container — the mounted host-socket daemon publishes their ports on the host.
Verified on your machine (Docker 29.10.1 rootless):

| Path from workspace container | Result |
| --- | --- |
| `--network host` → `localhost:18099` | ✅ reaches published port |
| `host.docker.internal:host-gateway` | ✅ reaches it, but varlock schemas have no such URL branch |
| slirp `10.0.2.2` | ❌ timeout |

So the container uses `--network host` and forces `REMOTE_CONTAINERS=""`:
the VS Code extension otherwise injects `REMOTE_CONTAINERS=true`, which makes
the projects' varlock schemas switch to `textmate-dev` network aliases
(`http://docling:5001`, `http://vllm:8000`) — aliases that only resolve for
the old per-repo containers that join that network. Here the schema's
`localhost` branches apply instead: frontend ↔ backend on
`localhost:8000/3000`, vllm/docling on `localhost:8001/5001`.

## Project-specific extras

Not baked in (this file stays generic). When using the textmate workspace,
add to `remoteEnv` so `docker compose` bind sources resolve **host-side**
(the daemon runs on the host; `$HOME` in the container is `/root`):

```jsonc
"remoteEnv": {
    "HF_CACHE_DIR": "${localEnv:HOME}/cache/huggingface",
    "DOCLING_CACHE_DIR": "${localEnv:HOME}/.cache/docling"
}
```

VS Code extensions are likewise per-project — add a `customizations.vscode`
block after copying, or steal the lists from the per-repo devcontainers.

## Scope

- The per-repo `devcontainer.json` files stay untouched (solo-repo DevPod
  work keeps working); the three configs now exist independently.
- If you copy `.devcontainer` into this `textmate/` directory itself,
  `dcc-devcontainer/` shows up as `/workspace/dcc-devcontainer` — harmless.
- `devcontainer exec` shells don't see VS Code port forwarding; run dev
  servers in a VS Code-attached terminal when you need browser access.
