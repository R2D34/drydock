# pi-docker

A sandboxed Docker environment for running AI coding agents (pi, Codex CLI, Claude Code) against your projects, with persistent state, build caches, and supply-chain guardrails baked in.

Two parts:

- **`Dockerfile`** — builds the `pi-agent:latest` image: Debian + Node 22, Go, Rust (with sccache), zellij, Docker CLI/Compose (client only), kubectl, Codex CLI, Claude Code, and the pi coding agent.
- **`pi-docker`** — a wrapper script that runs the image against a project folder with sensible mounts, resource limits, and dropped privileges.

## Prerequisites

- Docker (Docker Desktop, Colima, or any daemon reachable via `docker`)
- macOS or Linux; `--docker` mode additionally requires macOS with [Colima](https://github.com/abiosoft/colima) (`brew install colima`)

## Setup

Build the image once (and again whenever you change the Dockerfile):

```sh
docker build -t pi-agent:latest .
```

Put `pi-docker` on your PATH, e.g.:

```sh
ln -s "$PWD/pi-docker" /usr/local/bin/pi-docker
```

## Usage

```
pi-docker [--port-bind] [--docker] [--theme NAME] [--theme-file FILE] <project-folder> [command...]
```

The project folder is mounted into the container at the same absolute path and used as the working directory.

| Invocation | What it does |
|---|---|
| `pi-docker ~/code/myproj` | Opens a persistent zellij workspace (`zellij attach --create pi`); run `pi`, `codex`, or `claude` in a pane |
| `pi-docker ~/code/myproj pi ...` | Runs the pi agent directly |
| `pi-docker ~/code/myproj codex ...` | Runs Codex CLI |
| `pi-docker ~/code/myproj claude ...` | Runs Claude Code |
| `pi-docker ~/code/myproj bash` (or `zsh`, `sh`) | Drops into a shell |
| `pi-docker ~/code/myproj install npm:...` | Passes through to `pi install/list/update/config` |

Anything else after the project folder is passed to `pi` as-is.

### Flags

- `--port-bind` — publishes fixed localhost ports (53692, 1455, 51121, 8085) for OAuth login callbacks and web UIs. Use this the first time you log in to an agent.
- `--theme NAME` — selects a built-in or previously installed pi theme (also via `PI_DOCKER_THEME`).
- `--theme-file FILE` — installs a JSON theme (e.g. `themes/vesper-pi.json`) into the shared home and selects it (also via `PI_DOCKER_THEME_FILE`).
- `--docker` — gives the agent access to a Docker daemon. See below.

### Persistent state

The container's `$HOME` is a bind mount of `~/.local/state/pi-docker/home` on the host, so the following survive container replacement and image rebuilds:

- agent logins and settings (pi, Codex, Claude Code)
- global npm packages and pi extensions (`/pi-home/.npm-global`)
- Go/Rust/sccache build caches, per-project Cargo target dirs

To reset everything, delete that directory.

### Environment variables

| Variable | Default | Purpose |
|---|---|---|
| `ANTHROPIC_API_KEY` | — | Passed through to the container if set |
| `PI_WORKSTATION` | `~/pi-workstation` | Root dir that projects must live under in `--docker` mode |
| `PI_DOCKER_MEMORY` | `8g` | Container memory limit |
| `PI_COLIMA_CPU` / `PI_COLIMA_MEM` | `4` / `8` | Colima VM sizing (`--docker` mode, at profile creation) |
| `PI_DOCKER_THEME` / `PI_DOCKER_THEME_FILE` | — | Theme selection (same as the flags) |
| `PI_DOCKER_TERM` | `xterm-256color` | TERM inside the container |

## `--docker` mode (agent can run containers)

By default the agent has no Docker access. `--docker` starts a dedicated Colima VM (profile `pi-agent`) and bind-mounts its Docker socket into the container, so the agent spawns **sibling** containers inside that VM — no docker-in-docker, and no access to your main Docker daemon.

Constraints, enforced by the script:

- The project must live under `$PI_WORKSTATION` (default `~/pi-workstation`). Only that directory and the shared home are virtiofs-mounted into the VM, so Compose bind mounts must stay under those paths to resolve correctly.
- The VM's mount layout is recorded on first creation; if the paths later drift, the script refuses to run and tells you to `colima delete -p pi-agent` and recreate.
- `pi-agent:latest` is auto-copied into the VM from another local docker context (e.g. docker-desktop) if present there, with an architecture check first.

### Colima profile setup

You don't create the `pi-agent` profile by hand — the first `pi-docker --docker` run creates it for you:

```sh
colima start -p pi-agent --vm-type=vz --mount-type=virtiofs \
  --cpu "$PI_COLIMA_CPU" --memory "$PI_COLIMA_MEM" \
  --mount "$PI_WORKSTATION:w" --mount "$HOME/.local/state/pi-docker/home:w"
```

Passing explicit `--mount` flags replaces Colima's default whole-`$HOME` mount, so the VM sees **only** the workstation directory and the shared pi-home — nothing else from your host. To sandbox a different directory, set `PI_WORKSTATION` before the first run; to change it later, `colima delete -p pi-agent` and let the script recreate the profile (the recorded mount marker will refuse a drifted layout otherwise). Don't pre-create the profile yourself: the script rejects profiles it has no mount marker for.

### Docker access for agents

Just pass `--docker`. The script bind-mounts the VM's `/var/run/docker.sock` into the container, sets `DOCKER_HOST`, and adds the container user to the socket's group, so `docker` / `docker compose` inside the agent talk straight to the pi-agent VM daemon and spawn sibling containers there.

### Kubernetes access for agents (high-level)

Colima can run k3s inside the same VM — enable it on the existing profile with:

```sh
colima kubernetes start -p pi-agent
```

Colima merges a `colima-pi-agent` context into your host `~/.kube/config`, but that config points at a `127.0.0.1` port-forward on the **host**, which is unreachable from inside the agent container. To give agents `kubectl` access (the CLI is already in the image), you'll likely need to:

1. Copy the k3s kubeconfig out of the VM (`colima ssh -p pi-agent -- sudo cat /etc/rancher/k3s/k3s.yaml`) into the shared home, e.g. `~/.local/state/pi-docker/home/.kube/config`, so it lands at `/pi-home/.kube/config` inside the container.
2. Rewrite its `server:` address to one reachable from a container in the VM — the docker bridge gateway `172.17.0.1` with k3s's API port (check the port in the VM's kubeconfig; Colima may run k3s on a non-default port).
3. If the k3s serving cert doesn't include that IP in its SANs, add `insecure-skip-tls-verify: true` (or a matching `tls-server-name`) to the cluster entry.

Note this hasn't been fully verified end-to-end; expect to tweak the address/port for your setup.

## Security posture

The container runs as your uid/gid with `--cap-drop=ALL` (plus a minimal add-back), `no-new-privileges`, a pids limit, and a hard memory cap. Inside the image:

- npm/pnpm/yarn lifecycle scripts are **disabled by default**; npm enforces `min-release-age 7` so freshly published (potentially hijacked) package versions are rejected.
- `AGENTS.md` instructs agents not to re-enable install scripts or run `curl | sh`-style installers without explicit approval.
- Claude Code is installed from Anthropic's signed apt repo with the signing-key fingerprint pinned; all other CLI binaries are version-pinned official release artifacts.

## Repo layout

```
Dockerfile                  # pi-agent image definition
pi-docker                   # wrapper script (the entry point you use)
AGENTS.md                   # in-container instructions for agents
themes/vesper-pi.json       # example pi theme, install with --theme-file
.pi/extensions/             # pi guardrails config and UI extension
scripts/sync-nvim-config.sh # mirrors ~/.config/nvim into ./nvim/ (optional)
```

## License

MIT — see [LICENSE](LICENSE).
