ARG GO_VERSION=1.25
ARG RUST_VERSION=1

FROM golang:${GO_VERSION}-bookworm AS go-toolchain
FROM rust:${RUST_VERSION}-bookworm AS rust-toolchain
RUN set -eux; \
  rustup component add rustfmt clippy; \
  rustfmt --version; \
  cargo clippy --version

FROM node:22-bookworm-slim

ARG ZELLIJ_VERSION=v0.43.1
ARG SCCACHE_VERSION=v0.8.2
ARG DOCKER_VERSION=27.4.0
ARG DOCKER_COMPOSE_VERSION=v5.1.2
ARG CODEX_VERSION=0.135.0
ARG NPM_VERSION=11.14.1

RUN apt-get update && apt-get install -y --no-install-recommends \
  bash \
  zsh \
  fzf \
  git \
  ca-certificates \
  curl \
  jq \
  less \
  python3 \
  python-is-python3 \
  vim-tiny \
  yq \
  procps \
  ncurses-term \
  build-essential \
  pkg-config \
  libssl-dev \
  && rm -rf /var/lib/apt/lists/*

# Language toolchains come from official Docker images instead of ad-hoc
# installer scripts. User-installed Go/Rust binaries go under bind-mounted
# /pi-home so they survive container replacement. Keep Rust under the same
# /usr/local paths used by the official image so rustup component proxies keep
# resolving rustfmt/clippy correctly.
COPY --from=go-toolchain /usr/local/go /usr/local/go
COPY --from=rust-toolchain /usr/local/cargo /usr/local/cargo
COPY --from=rust-toolchain /usr/local/rustup /usr/local/rustup

RUN set -eux; \
  chmod -R a+rX /usr/local/go /usr/local/cargo /usr/local/rustup; \
  mkdir -p /pi-home/go /pi-home/.cargo; \
  export RUSTUP_HOME=/usr/local/rustup CARGO_HOME=/pi-home/.cargo PATH=/usr/local/cargo/bin:$PATH; \
  /usr/local/go/bin/go version; \
  rustc --version; \
  cargo --version; \
  rustfmt --version; \
  cargo clippy --version

RUN set -eux; \
  arch="$(dpkg --print-architecture)"; \
  case "$arch" in \
  amd64) zellij_target="x86_64-unknown-linux-musl" ;; \
  arm64) zellij_target="aarch64-unknown-linux-musl" ;; \
  *) echo "Unsupported architecture for zellij: $arch" >&2; exit 1 ;; \
  esac; \
  curl -fsSL "https://github.com/zellij-org/zellij/releases/download/${ZELLIJ_VERSION}/zellij-${zellij_target}.tar.gz" \
  | tar -xz -C /usr/local/bin zellij; \
  chmod +x /usr/local/bin/zellij; \
  zellij --version

# sccache wraps rustc and caches compilation outputs content-addressed in
# SCCACHE_DIR. Combined with per-project CARGO_TARGET_DIR (set in the
# entrypoint), this gives parallel-safe builds across worktrees that still
# share compiled artifacts for identical inputs.
RUN set -eux; \
  arch="$(dpkg --print-architecture)"; \
  case "$arch" in \
  amd64) sccache_target="x86_64-unknown-linux-musl" ;; \
  arm64) sccache_target="aarch64-unknown-linux-musl" ;; \
  *) echo "Unsupported architecture for sccache: $arch" >&2; exit 1 ;; \
  esac; \
  curl -fsSL "https://github.com/mozilla/sccache/releases/download/${SCCACHE_VERSION}/sccache-${SCCACHE_VERSION}-${sccache_target}.tar.gz" \
  | tar -xz --strip-components=1 -C /usr/local/bin "sccache-${SCCACHE_VERSION}-${sccache_target}/sccache"; \
  chmod +x /usr/local/bin/sccache; \
  sccache --version

# Docker CLI and Compose plugin only (no daemon). The agent talks to a daemon
# socket bind-mounted from the host (see pi-docker --docker), spawning sibling
# containers in that daemon's scope rather than nesting docker-in-docker.
RUN set -eux; \
  arch="$(dpkg --print-architecture)"; \
  case "$arch" in \
  amd64) docker_arch="x86_64"; compose_arch="x86_64" ;; \
  arm64) docker_arch="aarch64"; compose_arch="aarch64" ;; \
  *) echo "Unsupported architecture for docker: $arch" >&2; exit 1 ;; \
  esac; \
  curl -fsSL "https://download.docker.com/linux/static/stable/${docker_arch}/docker-${DOCKER_VERSION}.tgz" \
  | tar -xz -C /usr/local/bin --strip-components=1 docker/docker; \
  mkdir -p /usr/local/lib/docker/cli-plugins; \
  curl -fsSL "https://github.com/docker/compose/releases/download/${DOCKER_COMPOSE_VERSION}/docker-compose-linux-${compose_arch}" \
  -o /usr/local/lib/docker/cli-plugins/docker-compose; \
  chmod +x /usr/local/bin/docker; \
  chmod +x /usr/local/lib/docker/cli-plugins/docker-compose; \
  ln -sf /usr/local/lib/docker/cli-plugins/docker-compose /usr/local/bin/docker-compose; \
  docker --version; \
  docker compose version; \
  docker-compose version

# kubectl client only. Keep it pinned and architecture-specific like the other
# CLI binaries in this image.
ARG KUBECTL_VERSION=v1.36.0
RUN set -eux; \
  arch="$(dpkg --print-architecture)"; \
  case "$arch" in \
  amd64) kubectl_arch="amd64" ;; \
  arm64) kubectl_arch="arm64" ;; \
  *) echo "Unsupported architecture for kubectl: $arch" >&2; exit 1 ;; \
  esac; \
  curl -fsSL "https://dl.k8s.io/release/${KUBECTL_VERSION}/bin/linux/${kubectl_arch}/kubectl" \
  -o /usr/local/bin/kubectl; \
  chmod +x /usr/local/bin/kubectl; \
  kubectl version --client=true

# Codex CLI from the official GitHub release tarball. Keep this pinned and
# architecture-specific rather than installing Linuxbrew into the image.
RUN set -eux; \
  arch="$(dpkg --print-architecture)"; \
  case "$arch" in \
  amd64) codex_target="x86_64-unknown-linux-musl" ;; \
  arm64) codex_target="aarch64-unknown-linux-musl" ;; \
  *) echo "Unsupported architecture for codex: $arch" >&2; exit 1 ;; \
  esac; \
  curl -fsSL "https://github.com/openai/codex/releases/download/rust-v${CODEX_VERSION}/codex-${codex_target}.tar.gz" \
  | tar -xz -C /usr/local/bin "codex-${codex_target}"; \
  mv "/usr/local/bin/codex-${codex_target}" /usr/local/bin/codex; \
  chmod +x /usr/local/bin/codex; \
  codex --version

# Claude Code from Anthropic's signed apt repository. Package-manager installs
# update through apt rather than Claude Code's auto-updater.
RUN set -eux; \
  apt-get update; \
  apt-get install -y --no-install-recommends gnupg; \
  install -d -m 0755 /etc/apt/keyrings; \
  curl -fsSL https://downloads.claude.ai/keys/claude-code.asc \
  -o /etc/apt/keyrings/claude-code.asc; \
  fingerprint="$(gpg --show-keys --with-colons /etc/apt/keyrings/claude-code.asc | awk -F: '$1 == "fpr" { print $10; exit }')"; \
  [ "$fingerprint" = "31DDDE24DDFAB679F42D7BD2BAA929FF1A7ECACE" ] || { \
  echo "Unexpected Claude Code signing key fingerprint: $fingerprint" >&2; \
  exit 1; \
  }; \
  printf '%s\n' 'deb [signed-by=/etc/apt/keyrings/claude-code.asc] https://downloads.claude.ai/claude-code/apt/stable stable main' \
  > /etc/apt/sources.list.d/claude-code.list; \
  apt-get update; \
  apt-get install -y --no-install-recommends claude-code; \
  apt-get purge -y --auto-remove gnupg; \
  rm -rf /var/lib/apt/lists/*; \
  claude --version

# npm 11 includes `min-release-age`; keep npm's supply-chain guardrails active
# before any global package installs. Override scripts only with explicit
# approval, e.g. `npm install --ignore-scripts=false`.
ENV NPM_CONFIG_IGNORE_SCRIPTS=true \
  npm_config_ignore_scripts=true \
  NPM_CONFIG_MIN_RELEASE_AGE=7 \
  npm_config_min_release_age=7

RUN set -eux; \
  npm install -g "npm@${NPM_VERSION}" --ignore-scripts; \
  npm config set ignore-scripts true --location=global; \
  npm config set min-release-age 7 --location=global; \
  npm --version; \
  npm config get ignore-scripts; \
  npm config get min-release-age

RUN npm install -g --ignore-scripts @earendil-works/pi-coding-agent

ENV \
  PNPM_CONFIG_IGNORE_SCRIPTS=true \
  YARN_ENABLE_SCRIPTS=false \
  SHELL=/usr/bin/zsh \
  TERM=xterm-256color \
  COLORTERM=truecolor \
  LANG=C.UTF-8 \
  LC_ALL=C.UTF-8 \
  CODEX_HOME=/pi-home/.codex \
  EDITOR=vim

# Runtime containers run as the host user and cannot write to /usr/local.
# Put user-installed global npm packages, including pi extensions installed via
# `pi install npm:...`, under the bind-mounted /pi-home so they persist.
ENV NPM_CONFIG_PREFIX=/pi-home/.npm-global \
  npm_config_prefix=/pi-home/.npm-global \
  GOROOT=/usr/local/go \
  GOPATH=/pi-home/go \
  GOCACHE=/pi-home/.cache/go-build \
  GOMODCACHE=/pi-home/go/pkg/mod \
  RUSTUP_HOME=/usr/local/rustup \
  CARGO_HOME=/pi-home/.cargo \
  RUSTC_WRAPPER=sccache \
  SCCACHE_DIR=/pi-home/.cache/sccache \
  SCCACHE_CACHE_SIZE=20G \
  CARGO_INCREMENTAL=0 \
  PATH=/usr/local/bin:/usr/local/sbin:/pi-home/.npm-global/bin:/pi-home/go/bin:/usr/local/go/bin:/pi-home/.cargo/bin:/usr/local/cargo/bin:$PATH

RUN set -eux; \
  if command -v chsh >/dev/null 2>&1; then \
  chsh -s /usr/bin/zsh root; \
  else \
  sed -i 's#^\(root:[^:]*:[^:]*:[^:]*:[^:]*:[^:]*:\).*#\1/usr/bin/zsh#' /etc/passwd; \
  fi; \
  cat >/etc/zsh/zshrc <<'EOF'
# Nice interactive defaults for container shells, including non-root users whose
# HOME is bind-mounted by pi-docker.
[[ -o interactive ]] || return

autoload -Uz compinit vcs_info
compinit

setopt auto_cd extended_glob hist_ignore_all_dups hist_ignore_space hist_reduce_blanks inc_append_history share_history prompt_subst
HISTFILE=${HISTFILE:-~/.zsh_history}
HISTSIZE=50000
SAVEHIST=50000

zstyle ':completion:*' matcher-list 'm:{a-z}={A-Za-z}'
zstyle ':completion:*' menu select

autoload -Uz colors && colors
zstyle ':vcs_info:git:*' formats ' %F{blue}(%b)%f'
precmd() { vcs_info }
PROMPT='%F{green}${USER:-%n}@%m%f:%F{cyan}%~%f${vcs_info_msg_0_} %# '

bindkey -e
# Make Backspace work across terminals that send either DEL (^?) or BS (^H).
bindkey '^?' backward-delete-char
bindkey '^H' backward-delete-char

# fzf key bindings live in different locations depending on distro/package.
for fzf_zsh in \
  /usr/share/doc/fzf/examples/key-bindings.zsh \
  /usr/share/fzf/key-bindings.zsh \
  /usr/local/opt/fzf/shell/key-bindings.zsh; do
  [[ -r "$fzf_zsh" ]] && source "$fzf_zsh" && break
done
for fzf_zsh in \
  /usr/share/doc/fzf/examples/completion.zsh \
  /usr/share/fzf/completion.zsh \
  /usr/local/opt/fzf/shell/completion.zsh; do
  [[ -r "$fzf_zsh" ]] && source "$fzf_zsh" && break
done

# Fallback Ctrl-R history search if package key bindings were unavailable.
if ! zle -l fzf-history-widget >/dev/null 2>&1; then
  fzf-history-widget() {
    local selected
    selected=$(fc -rl 1 | fzf --height 40% --layout=reverse --tac +s --query "$LBUFFER" | sed 's/^[[:space:]]*[0-9]\+[[:space:]]*//') || return
    LBUFFER="$selected"
    zle redisplay
  }
  zle -N fzf-history-widget
fi
bindkey '^R' fzf-history-widget

alias ll='ls -alF --color=auto'
alias la='ls -A --color=auto'
alias l='ls -CF --color=auto'
alias grep='grep --color=auto'
EOF

RUN cat >/usr/local/bin/pi-container-entrypoint <<'EOF' \
  && chmod +x /usr/local/bin/pi-container-entrypoint
#!/usr/bin/env bash
set -euo pipefail

export SHELL="${SHELL:-/usr/bin/zsh}"

# Normalize tty erase handling for terminals that send DEL for Backspace.
if [[ -t 0 ]]; then
  stty sane 2>/dev/null || true
  stty erase '^?' 2>/dev/null || true
fi

# Per-project Cargo target dir avoids cargo's coarse target-dir lock when
# parallel agents build different worktrees concurrently. Cross-project reuse
# of compiled artifacts is handled by sccache (RUSTC_WRAPPER), not by sharing
# the target dir. Key off $PWD (set via pi-docker's WORKDIR) so the same
# project path always resolves to the same target dir across container runs.
if [[ -z "${CARGO_TARGET_DIR:-}" && -n "${PWD:-}" ]]; then
  proj_key="$(printf '%s' "$PWD" | sha256sum | cut -c1-12)"
  proj_name="$(basename "$PWD")"
  export CARGO_TARGET_DIR="/pi-home/.cache/cargo-target/${proj_name}-${proj_key}"
  mkdir -p "$CARGO_TARGET_DIR"
fi

# Keep Codex OAuth/API auth in the bind-mounted HOME so container replacement
# does not lose login state. Do not overwrite a user-managed config.
codex_config_dir="${CODEX_HOME:-$HOME/.codex}"
codex_config_path="$codex_config_dir/config.toml"
if [[ ! -e "$codex_config_path" ]]; then
  mkdir -p "$codex_config_dir"
  printf '%s\n' 'cli_auth_credentials_store = "file"' > "$codex_config_path"
fi

# Optional theme bootstrap used by the pi-docker wrapper.
# - PI_DOCKER_THEME_FILE: JSON theme file path inside the container; copied into
#   $HOME/.pi/agent/themes and selected by its JSON `name` field.
# - PI_DOCKER_THEME: theme name to select, e.g. dark, light, or a custom name.
# Existing settings.json keys are preserved.
node <<'NODE'
const fs = require('fs');
const path = require('path');
const home = process.env.HOME || '/pi-home';
const configDir = path.join(home, '.pi', 'agent');
const themesDir = path.join(configDir, 'themes');
const settingsPath = path.join(configDir, 'settings.json');
const themeFile = process.env.PI_DOCKER_THEME_FILE || '';
let selectedTheme = process.env.PI_DOCKER_THEME || '';

fs.mkdirSync(themesDir, { recursive: true });

if (themeFile) {
  try {
    const raw = fs.readFileSync(themeFile, 'utf8');
    const parsed = JSON.parse(raw);
    if (!parsed.name || typeof parsed.name !== 'string') throw new Error('theme JSON must have a string `name`');
    const dest = path.join(themesDir, `${parsed.name}.json`);
    fs.writeFileSync(dest, raw);
    selectedTheme = parsed.name;
  } catch (e) {
    console.error(`Failed to install PI_DOCKER_THEME_FILE (${themeFile}): ${e.message}`);
    process.exit(1);
  }
}

if (selectedTheme) {
  let settings = {};
  try {
    if (fs.existsSync(settingsPath)) settings = JSON.parse(fs.readFileSync(settingsPath, 'utf8'));
  } catch (e) {
    console.error(`Failed to parse ${settingsPath}: ${e.message}`);
    process.exit(1);
  }
  settings.theme = selectedTheme;
  fs.writeFileSync(settingsPath, JSON.stringify(settings, null, 2) + '\n');
}
NODE

# No args: open a persistent zellij workspace. Run `pi` inside a pane.
if [[ $# -eq 0 ]]; then
  exec zellij attach --create pi
fi

case "$1" in
  zellij)
    shift
    exec zellij "$@"
    ;;
  pi)
    shift
    exec pi "$@"
    ;;
  codex)
    shift
    exec codex "$@"
    ;;
  claude)
    shift
    exec claude "$@"
    ;;
  bash|sh|zsh)
    exec "$@"
    ;;
  install|remove|uninstall|list|update|config)
    exec pi "$@"
    ;;
  *)
    # Preserve old wrapper behavior for `pi-docker <repo> --model ...` etc.
    exec pi "$@"
    ;;
esac
EOF

WORKDIR /work
ENTRYPOINT ["pi-container-entrypoint"]
