#!/usr/bin/env bash
# Run a command of the server's deploy script (deploy/cd/leapashore-cd.sh) over SSH from GitHub
# Actions, riding out the dropped connections this server is known for:
#
#   remote.sh status
#   remote.sh deploy <sha> <services>     (the registry token is read from $TOKEN)
#
# A connection that fails (ssh exit 255) is retried after a pause. A deploy whose session dropped
# keeps running on the server, so after a drop this asks for its `result` instead of starting it
# again; only when the server has no record of it (4) is the deploy started again.
set -uo pipefail

read -r -a PAUSES <<<"${REMOTE_PAUSES:-60 180 300 600}"
SSH_BIN=${SSH_BIN:-ssh}
: "${PROD_SSH_TARGET:?set the PROD_SSH_TARGET repository variable (user@host)}"

remote() {
  "$SSH_BIN" -i ~/.ssh/leapashore_cd -o IdentitiesOnly=yes -o BatchMode=yes \
    -o StrictHostKeyChecking=yes -o UserKnownHostsFile=~/.ssh/leapashore_known_hosts \
    -o ConnectTimeout=30 -o ServerAliveInterval=30 -o ServerAliveCountMax=10 \
    "$PROD_SSH_TARGET" "$@"
}

retrying() {
  local rc pause
  "$@"; rc=$?
  for pause in "${PAUSES[@]}"; do
    [ "$rc" -eq 255 ] || return "$rc"
    echo "::warning::SSH connection failed; retrying in ${pause}s" >&2
    sleep "$pause"
    "$@"; rc=$?
  done
  return "$rc"
}

case "${1:-}" in
  status)
    retrying remote status
    exit $?
    ;;
  deploy)
    sha=${2:?sha}; services=${3:?services}
    : "${TOKEN:?no registry token}"
    printf '%s\n' "$TOKEN" | remote deploy "$sha" "$services"; rc=$?
    for pause in "${PAUSES[@]}" "${PAUSES[@]}"; do
      case $rc in
        255 | 5) ;;  # dropped, or still running: ask again
        4) printf '%s\n' "$TOKEN" | remote deploy "$sha" "$services"; rc=$?; continue ;;
        *) break ;;
      esac
      echo "::warning::lost the deploy session (exit $rc); asking for its result in ${pause}s" >&2
      sleep "$pause"
      remote result "$sha"; rc=$?
    done
    case $rc in
      0) echo "Deployed $sha ($services)." ;;
      1) echo "::error::The health check failed and the server rolled back to the previous images." ;;
      75) echo "::error::Another deploy is running on the server." ;;
      *) echo "::error::Deploy failed (exit $rc)." ;;
    esac
    exit "$rc"
    ;;
  *)
    echo "usage: remote.sh status | deploy <sha> <services>" >&2
    exit 2
    ;;
esac
