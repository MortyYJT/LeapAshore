#!/usr/bin/env bash
# Run a command of the server's deploy script (deploy/cd/leapashore-cd.sh) over SSH from GitHub
# Actions, riding out the dropped connections this server is known for:
#
#   remote.sh status
#   remote.sh deploy <sha> <images> <run>     (images: api@sha256:…,web@sha256:…; token from $TOKEN)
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
    sha=${2:?sha}; services=${3:?services}; run=${4:?run id}
    : "${TOKEN:?no registry token}"
    printf '%s\n' "$TOKEN" | remote deploy "$sha" "$services" "$run"; rc=$?
    for pause in "${PAUSES[@]}" "${PAUSES[@]}"; do
      case $rc in
        255 | 5) ;;  # dropped, or still running: ask again
        4) printf '%s\n' "$TOKEN" | remote deploy "$sha" "$services" "$run"; rc=$?; continue ;;
        *) break ;;
      esac
      echo "::warning::lost the deploy session (exit $rc); asking for its result in ${pause}s" >&2
      sleep "$pause"
      remote result "$run"; rc=$?
    done
    case $rc in
      0) echo "Deployed $sha ($services)." ;;
      1) echo "::error::The health check failed; the server rolled back to the previous images." ;;
      2) echo "::error::The server refused or stopped before changing anything (see the log above)." ;;
      3) echo "::error::The switch failed; the server rolled back to the previous images." ;;
      6) echo "::error::The rollback failed or the deploy died. Production needs a person now (docs/deploy.md)." ;;
      7) echo "::error::Deployed and healthy, but the server could not record the deployed commit (see the log)." ;;
      75) echo "::error::Another deploy is running on the server." ;;
      *) echo "::error::Deploy failed (exit $rc)." ;;
    esac
    exit "$rc"
    ;;
  *)
    echo "usage: remote.sh status | deploy <sha> <images> <run>" >&2
    exit 2
    ;;
esac
