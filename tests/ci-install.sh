#!/usr/bin/env bash
# Install ami with the public installer. On self-hosted runners the last downloaded
# binary is kept in the shared runner cache and put in place first; the installer
# compares it with the release checksum and downloads only when it differs.
#   --fresh   ignore the cached copy (the install suite tests the real download)
set -euo pipefail
target="${INSTALL_DIR:-$HOME/.local/bin}/ami"
cache="${RUNNER_CACHE_DIR:+$RUNNER_CACHE_DIR/ami/ami}"

if [ -n "$cache" ] && [ "${1:-}" != "--fresh" ] && [ -f "$cache" ]; then
  mkdir -p "$(dirname "$target")"
  cp "$cache" "$target"
  chmod +x "$target"
fi

curl -fsSL https://www.superinference.org/install.sh | bash

if [ -n "$cache" ] && ! cmp -s "$target" "$cache"; then
  mkdir -p "$(dirname "$cache")"
  cp "$target" "$cache.$$"
  mv "$cache.$$" "$cache"
fi
