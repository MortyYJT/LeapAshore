#!/usr/bin/env bash
# Install the deploy key and the server's pinned host key for deploy/cd/remote.sh (GitHub Actions).
set -euo pipefail
: "${SSH_KEY:?PROD_SSH_KEY secret is not set}" "${KNOWN_HOSTS:?PROD_KNOWN_HOSTS secret is not set}"
install -d -m 700 ~/.ssh
printf '%s\n' "$SSH_KEY" >~/.ssh/leapashore_cd
chmod 600 ~/.ssh/leapashore_cd
printf '%s\n' "$KNOWN_HOSTS" >~/.ssh/leapashore_known_hosts
