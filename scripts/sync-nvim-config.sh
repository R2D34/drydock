#!/usr/bin/env bash
set -euo pipefail

# Refresh the in-repo nvim seed (./nvim/) from the host's live LazyVim config
# at ~/.config/nvim/. Run before `docker build` whenever the host config has
# changed and you want the new state baked into the image.
#
# Uses --delete so the seed mirrors the host: files removed on the host get
# removed from the seed too, preventing stale plugins or orphaned overrides.

src="${HOME}/.config/nvim/"
dst="$(cd "$(dirname "$0")/.." && pwd)/nvim/"

if [[ ! -d "$src" ]]; then
  echo "Source $src does not exist" >&2
  exit 1
fi

mkdir -p "$dst"

rsync -a --delete \
  --exclude='debug.log' \
  --exclude='debug_*.log' \
  --exclude='.DS_Store' \
  --exclude='.git/' \
  --exclude='lua/plugins/disable-mason.lua' \
  "$src" "$dst"

echo "Synced $src -> $dst"
