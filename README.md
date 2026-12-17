# dcc-devcontainer

One dev container for all your DCC projects. You open a **workspace root**,
a plain folder holding your git repos, and work on any of them in a single
container and a single VS Code window. Each repo appears at the **same path**
inside the container as on the host.

- **Tools** come from each project's own `mise.toml`. Nothing
  project-specific is baked in.
- **Your personal setup** (shell, editor, coding-agent settings, secrets)
  comes from your own chezmoi dotfiles. Secrets come from Proton Pass.
- **Your host account stays out of reach.** The container runs on a
  per-person sandbox docker daemon.

Linux hosts only. Docker Desktop on macOS and Windows is not supported yet.

---

## Quick start

**The fast way:** one command covers steps 1–3. It checks the prerequisites,
creates the sandbox (it asks for `sudo`), clones this repo into the
workspace and installs the `dccdev` command. It then offers to switch the
docker context and asks for your dotfiles repo. Re-running it is safe.

```bash
curl -fsSL https://raw.githubusercontent.com/DCC-BS/dcc-devcontainer/main/install.sh | bash
```

Prefer to read it first?
`curl -fsSLO https://raw.githubusercontent.com/DCC-BS/dcc-devcontainer/main/install.sh && less install.sh && bash install.sh`.
Settings such as `DCC_WORKSPACE=…` or `DOTFILES_REPO=…` are listed at the
top of the script. Then continue with step 4.

**Step by step:** steps 1–4 are one-time setup. After that, daily work is
step 5.

### 1. Install the prerequisites (once per machine)

- Docker Engine with `docker-ce-rootless-extras`
- `systemd-container` (machinectl), `acl`, `uidmap` / `shadow-utils`
- the [devcontainer CLI](https://github.com/devcontainers/cli) or VS Code
  with the Dev Containers extension
- `pass-cli` (Proton Pass CLI) and `claude` on the host, for creating tokens
  in step 4
- GPUs only: NVIDIA Container Toolkit with a CDI spec:
  `sudo nvidia-ctk cdi generate --output=/etc/cdi/nvidia.yaml`

### 2. Create your sandbox (once per machine)

```bash
git clone https://github.com/DCC-BS/dcc-devcontainer.git /tmp/dcc-devcontainer
sudo /tmp/dcc-devcontainer/scripts/setup-host.sh /srv/devbox-$USER/workspace
docker context use devbox
git clone https://github.com/DCC-BS/dcc-devcontainer.git /srv/devbox-$USER/workspace/.devcontainer
ln -sfn /srv/devbox-$USER/workspace/.devcontainer/scripts/dccdev ~/.local/bin/dccdev
```

This creates a host user `devbox-$USER` with its own rootless docker
daemon, and the workspace root `/srv/devbox-$USER/workspace`.

**Fedora Atomic** (Silverblue, Kinoite, …): `/srv` works. It is a symlink to
`/var/srv`, and `/var` is writable (only `/usr` is read-only). New users and
their homes also live under `/var`. Docker CE packages have to be layered
with `rpm-ostree install`, followed by a reboot. Don't add
yourself to the `docker` group: that group is equivalent to root on the
host.

### 3. Set up your dotfiles (once per person)

Fork or copy
[swordbreaker/dotfiles-bs-dev](https://github.com/swordbreaker/dotfiles-bs-dev),
or use any chezmoi repo of your own. Never commit secrets to it. Then add
this line to your host shell config (`~/.zshrc` or `~/.bashrc`):

```bash
export DOTFILES_REPO=https://github.com/<you>/<dotfiles>.git
```

Load it into your current terminal (or open a new one), and check it:

```bash
source ~/.zshrc            # bash: source ~/.bashrc
echo "$DOTFILES_REPO"
```

Start VS Code from an environment that has this variable.

### 4. Put your secrets in Proton Pass (once per person)

1. Create a vault **`Devcontainer`** with one item **`env`**.
2. Add one hidden **custom field** per secret. The field name becomes the
   environment variable name:

   | Field | Value |
   | --- | --- |
   | `CLAUDE_CODE_OAUTH_TOKEN` | run `claude setup-token` on the host and paste the token it prints |
   | `GH_TOKEN` | a [fine-grained GitHub token](https://github.com/settings/personal-access-tokens/new): owner `DCC-BS`, only your repos, *Contents: read and write* (plus *Pull requests* if you open PRs), with an expiry |
   | `ZAI_API_KEY`, … | optional: provider keys for other agents |

3. Create an access token that can **only read this vault**. Keep the
   printed token for step 6:

   ```bash
   pass-cli personal-access-token create --name devcontainer --expiration 1y
   pass-cli personal-access-token access grant \
       --personal-access-token-name devcontainer --vault-name Devcontainer
   ```

### 5. Start the container

If you just ran the installer or edited your shell config, load it first.
Otherwise `DOTFILES_REPO` is empty, and the container starts without your
dotfiles and secrets (`dccdev up` warns about this).

```bash
source ~/.zshrc  # only once after the installer; bash: source ~/.bashrc
dccdev up        # create/start the container
dccdev zsh       # open a shell in it
```

`dccdev` works from any directory and always talks to your sandbox daemon,
whatever your docker context is. It needs the devcontainer CLI.

| Command | What it does |
| --- | --- |
| `dccdev up` | create or start the container, applying your dotfiles |
| `dccdev zsh` | open a shell (starts the container first if needed) |
| `dccdev zed` | open the workspace root in Zed through its dev container support (native Zed). See [Zed](#zed). |
| `dccdev exec <cmd>` | run one command inside, e.g. `dccdev exec claude` |
| `dccdev ssh-config` / `dccdev ssh` | add `Host dccdev` to `~/.ssh/config` (once), then `ssh dccdev` works for terminals and editors. See [SSH](#ssh-zed-vs-code-remote-ssh-terminal). |
| `dccdev rebuild` | recreate the container. Volumes (logins, history) are kept. |
| `dccdev update` | pull the latest version of this config. It says whether a rebuild is needed; `dccdev update --rebuild` also rebuilds. |
| `dccdev login` | log in to Proton Pass (asks for the token, hidden) and render your secrets. Once per machine; `--force` logs in again with a new token. |
| `dccdev stop` / `dccdev status` | stop it, or show whether it runs |
| `dccdev docker <args>` | docker against the sandbox daemon, e.g. `dccdev docker ps` |

Or in VS Code: switch to the sandbox (`docker context use devbox`), open
`/srv/devbox-$USER/workspace`, then `F1` → **Dev Containers: Reopen in
Container**.

Your dotfiles are applied on every start. On the very first start they also
install their tools, which takes a few minutes.

### 6. Log in to Proton Pass (once per machine)

On the host:

```bash
dccdev login       # paste the token from step 4 (input is hidden)
```

This logs pass-cli in **inside the container** and runs `chezmoi apply` to
render your secrets. The token is read by a hidden prompt in the container,
so it never shows up in a command line, your shell history or on the host.
Then run `exec zsh` in open container shells (claude, gh and git are now
authenticated), and in VS Code run **Developer: Reload Window** once.

The login is kept in a docker volume and survives rebuilds. If a container
shell finds no secrets, it says so at startup and tells you what to run.

The same by hand, inside the container:
`pass-cli login --pat '<token>' && chezmoi apply && exec zsh`.

**Never print the item** (`pass-cli item show`/`view` shows hidden fields in
clear text). To check what is loaded, without values:
`env | grep -oE '^(CLAUDE_CODE_OAUTH_TOKEN|GH_TOKEN|ZAI_API_KEY)='` or
`gh auth status`.

### 7. Add your projects

Clone your repos **inside the container** into the workspace root. They then
belong to the sandbox user. To bring over existing clones from the host:

```bash
sudo rsync -a --chown=devbox-$USER:devbox-$USER ~/code/<project>/ /srv/devbox-$USER/workspace/<project>/
```

`cd` into a project and its tools install automatically.

### Everyday tasks

| I want to … | Do this |
| --- | --- |
| add or change a secret | edit the `env` item in Proton Pass, then `chezmoi apply` in the container and `exec zsh` |
| use a new Proton Pass token | `dccdev login --force` |
| change my shell, editor or agent settings | commit to your dotfiles repo, then restart the container (or `chezmoi update`) |
| revoke everything the container can read | delete the `devcontainer` access token in Proton Pass |
| start working | `dccdev zsh` |
| update this config | `dccdev update --rebuild` |

---

## How it works

### Layout

```
host user  <you>                         host user  devbox-<you>  (created by setup-host.sh)
├─ ~/.ssh, ~/.claude, browser, …         ├─ its own rootless dockerd   ← GPUs via NVIDIA CDI
│                                        ├─ dev container + sidecars (vllm, docling, …)
└─ owns .devcontainer/ and .host/ ─────► └─ workspace repos

/srv/devbox-<you>/workspace/   # workspace root, opened in the container
├── .devcontainer/             # this repo (owned by you, read-only to the container)
├── .host/                     # created by setup-host.sh, refreshed every start (read-only to the container)
├── text-mate-frontend/
└── text-mate-backend/
```

The workspace is mounted at the **same path** inside and outside the
container. So relative bind mounts in the projects' compose files
(`./nginx.conf`) resolve correctly on the sandbox daemon.

### What happens when

| When | Where | What |
| --- | --- | --- |
| before every start | host, as you | `scripts/host-init.sh` refuses to continue unless docker points at **your sandbox** daemon. It then copies your git `user.name` / `user.email` into `.host/gitconfig`. |
| container created | container | `mise trust --all` trusts every `mise.toml` in the workspace (skips `node_modules`, respects `.gitignore`) |
| every start | container | the image's `setup-dotfiles` runs `chezmoi init --apply` (first time) or `chezmoi update`. It does nothing without `DOTFILES_REPO` and never fails the start. |
| first `cd` into a project | container | missing mise tools install (`MISE_AUTO_INSTALL=true`), then the project's `postinstall` hook runs (`bun install`, `uv sync`, Playwright browsers) |
| first shell in a project | container | the project's `enter` hook reminds you to log in to pass-cli if needed |

### Dotfiles and secrets

Nothing personal is copied from your host account. Everything comes from
your chezmoi repo, cloned inside the container:

```
DOTFILES_REPO (host env) ──► devcontainer.json remoteEnv ──► setup-dotfiles ──► chezmoi
                                                                                  │
                     Proton Pass vault "Devcontainer" ◄── pass-cli (PAT, volume) ◄┘
                                │
                                ▼
                     ~/.config/zsh/secrets.zsh  (export CLAUDE_CODE_OAUTH_TOKEN=… GH_TOKEN=…)
                                │  sourced by ~/.zshenv
                                ▼
                     claude · gh · git · omp · VS Code (shell env probe)
```

- A chezmoi template reads the item `pass://Devcontainer/env`. It turns each
  custom field into an `export`. Until pass-cli is logged in, the file is
  rendered empty, and the rest of the dotfiles still apply.
- The secrets are **long-lived tokens made for the container**, e.g. from
  `claude setup-token`. They are not copies of your host logins.
- Never sync files that tools rewrite at runtime, whether from the host or
  through chezmoi: `~/.claude/.credentials.json`, `~/.claude.json`, omp's
  `agent.db`, gh's `hosts.yml`. OAuth refresh tokens are single-use, so a
  copy goes stale as soon as the original refreshes. Claude then reports
  "logged in successfully", followed by "not logged in".

### Git and GitHub

git is configured through environment variables in `devcontainer.json`; your
host `~/.gitconfig` is not mounted:

- **Identity:** `user.name` / `user.email`, copied from the host on every
  start.
- **Auth:** gh's credential helper (`gh auth git-credential`) hands git the
  `GH_TOKEN` from Proton Pass. No `gh auth login` is needed.
- **SSH remotes** (`git@github.com:…`) are rewritten to HTTPS, so existing
  clones work without an SSH agent.

Do git work **inside the container**. On the host, the repos belong to the
sandbox user, so git refuses to work in them ("dubious ownership"). That is
intentional: git hooks planted from inside the container never run as you.
Don't add the repos to `safe.directory`.

### Persistent state

Named volumes on your sandbox daemon. They survive rebuilds:

| Volume | Mounted at | Holds |
| --- | --- | --- |
| `dcc-devcontainer-pass-cli` | `/root/.local/share/proton-pass-cli` | pass-cli login |
| `dcc-devcontainer-claude` | `/root/.claude` (`CLAUDE_CONFIG_DIR`) | Claude Code history, sessions, `.claude.json` |
| `dcc-devcontainer-omp` | `/root/.omp` | omp state |
| `dcc-devcontainer-gh` | `/root/.config/gh` | gh preferences |

Anything else in the container (including your rendered secrets) is
recreated from your dotfiles on the next start.

### Security model

The container gets a docker socket, your GitHub token and your agents'
tokens. Code inside it (a malicious dependency, a mise hook, an agent gone
wrong) can use all of that. What it must **not** get is your host account.

| A breakout from the container gets | It does **not** get |
| --- | --- |
| the workspace repos | your home directory, SSH keys, host `~/.gitconfig` |
| your fine-grained GitHub token (only the repos you granted) | your host Claude/agent sessions and API keys |
| the secrets in your `Devcontainer` vault (the token can read nothing else) | your other Proton Pass vaults |
| the sandbox's docker daemon, GPUs, network | a way to run code as you (`.devcontainer/` and `.host/` are not writable by the sandbox), or your own or the rootful docker daemon |

Hardening details:

- `initializeCommand` runs on the host as you. It **refuses to start**
  unless docker points at your sandbox daemon, and never falls back to
  another one.
- The workspace root is sticky and owned by you. The sandbox can add repos
  but cannot replace `.devcontainer/` or `.host/`.
- No host files are mounted besides the workspace. Only your git identity is
  copied into `.host/`.
- The image is pinned by digest.

Known trade-offs: SELinux confinement is off (`label=disable`), and
`mise trust --all` trusts every `mise.toml` in the workspace. The sandbox
account contains the damage from both.

---

## Reference

### Docker and GPUs inside the container

`docker` / `docker compose` inside the container talk to your sandbox daemon.
Sidecars it starts are reachable at `localhost:PORT` (shared network
namespace).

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

or `devices: ["nvidia.com/gpu=0"]`. **Do not use `runtime: nvidia`.** The
sandbox daemon has no nvidia runtime registered, and the device reservations
above are all that's needed.

Model caches (`HF_HOME`, `HUGGING_FACE_CACHE_DIR`) must be paths the sandbox
can read. Put them under the workspace root or the sandbox's home, not in
your home directory.

### Docker context

`docker context use devbox` switches your docker CLI globally. Prefer to
switch per shell? Run
`export DOCKER_HOST=unix:///run/user/<sandbox-uid>/docker.sock` (the setup
script prints the path). VS Code must then be started from that shell.

### VS Code

Browser access to dev servers runs through VS Code's port auto-forwarding.
Shells from `devcontainer exec` don't get that forwarding. When you need
browser access, run dev servers in a terminal inside VS Code.

### SSH: Zed, VS Code Remote-SSH, terminal

The container accepts SSH, so any SSH-capable tool can work inside it, on
any folder. Set it up once:

```bash
dccdev ssh-config      # adds "Host dccdev" to ~/.ssh/config
ssh dccdev             # or: dccdev ssh
```

- **Zed:** command palette → **Project: Open Remote** → SSH → `dccdev`, then
  pick any folder, e.g. `/srv/devbox-$USER/workspace/documentation`.
- **VS Code:** Remote-SSH → `dccdev`.

How it works:
- **No network port.** ssh's `ProxyCommand` runs `dccdev ssh-proxy`, which
  starts `sshd -i` through `docker exec` on your sandbox daemon. sshd talks
  over that pipe, so only you (through the sandbox's docker socket) can
  reach it. If the container is not running, it starts first.
- **Login with your SSH key.** On every start, `host-init.sh` copies your
  **public** keys (`~/.ssh/*.pub` and your agent's keys) into
  `.host/authorized_keys`. Private keys stay on the host. Password login is
  off.
- **Same environment as `dccdev zsh`.** On every start, `container-ssh.sh`
  writes the container's environment (`GIT_CONFIG_*`, `CLAUDE_CONFIG_DIR`,
  `DEVCONTAINER_WORKSPACE`, …) into sshd's config (`SetEnv`). git
  authentication and your secrets work in SSH sessions too.
- **Host key.** The host key changes on every rebuild, and the channel is
  local `docker exec`, so the `dccdev` entry doesn't check it.

### Zed

Two ways in:
- **Over SSH (recommended):** open any folder. Needs the native Zed, like
  the option below: the Flatpak runs ssh's `ProxyCommand` inside its
  sandbox, where there is no `docker`. See [SSH](#ssh-zed-vs-code-remote-ssh-terminal).
- **Zed's dev container support:** `dccdev zed` starts the container with
  the devcontainer CLI, so the sandbox check and your dotfiles run. It then
  opens Zed on the workspace root with `DOCKER_HOST` pointing at the sandbox
  daemon. Choose **Open in Container** when Zed asks. This only opens the
  workspace root, needs the **native** Zed
  (`curl -f https://zed.dev/install.sh | sh`; the Flatpak has no `docker`),
  and Zed does not rebuild when `devcontainer.json` changes: run
  `dccdev rebuild`, then reopen.

### Troubleshooting

| Symptom | Fix |
| --- | --- |
| `docker currently points at a different daemon than your sandbox` | `docker context use devbox`, or export `DOCKER_HOST` as printed by `setup-host.sh` |
| `no sandbox set up for this workspace root` | run `sudo .devcontainer/scripts/setup-host.sh <workspace-root>` |
| `setup-dotfiles: DOTFILES_REPO is not set` | export it on the host and start VS Code / the CLI from that environment |
| shell start says `secrets: not loaded` | `dccdev login` on the host |
| shell start says `secrets: pass-cli is logged in, but no secrets are loaded` | `chezmoi apply && exec zsh`. Still empty? Check the vault/item names (`pass://Devcontainer/env`). |
| Claude: "logged in successfully", then "not logged in" | something is overwriting `~/.claude/.credentials.json`. Use `CLAUDE_CODE_OAUTH_TOKEN` and remove any credential sync (see below). |
| VS Code git can't authenticate, terminal git can | **Developer: Reload Window** after the first `chezmoi apply` |
| `postStartCommand` fails: `setup-dotfiles: No such file` | the pinned image is too old. Pull this repo and rebuild. |

### Migrating from the old host-sync setup

Delete `~/.config/devcontainer/host-sync.sh` and
`~/.cache/devcontainer-agent-state`. They hold stale copies of your host
credentials and are no longer used. Then follow steps 3, 4 and 6 above.

### Project-specific extras

Not baked in, so this file stays generic. Per project, consider adding
`customizations.vscode` extension lists.
