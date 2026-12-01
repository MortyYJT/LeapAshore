#!/usr/bin/env bash
# The server half of continuous deployment (openspec/changes/continuous-deploy).
#
# Installed on the production server as ~/bin/leapashore-cd and run only as the forced command of the
# GitHub Actions deploy key, so that key can do nothing else (docs/deploy.md "Continuous deployment").
# The command comes from SSH_ORIGINAL_COMMAND:
#
#   status                         the commit each image was last deployed from, and the sha256 of the
#                                  server's compose file and Caddyfile
#   deploy <sha> <images> <run>    pull the images built for <sha> and switch to them. <images> is
#                                  `api@sha256:<digest>`, `web@sha256:<digest>` or both joined by a comma:
#                                  pulled by digest, so a tag moved after the build cannot change what
#                                  runs. <run> names this attempt (the workflow's run id and attempt). A
#                                  GHCR token valid for this run is read from stdin. The work runs
#                                  detached from the session and logs to .cd-runs/<run>.log
#   result <run>                   wait for that deploy to finish, print its log, exit with its code
#
# Exit codes: 0 deployed; 1 unhealthy after the switch, rolled back; 2 refused or stopped before
# anything changed; 3 failed during the switch, rolled back; 4 no such run; 5 still running;
# 6 the rollback failed or the run died: the site needs a person; 7 deployed and healthy, but the
# deployed commit could not be recorded; 75 another deploy is running.
#
# A deploy: pull → tag what each container runs as `rollback` → (api) back up the database, wait for
# the advisor to be quiet, note the Alembic revision → switch → health check through Caddy and every
# switched container still running → record the commit per image. Any failure after the first retag
# puts the `rollback` images back; if the api's migration had run, the new image first downgrades the
# database to the noted revision, since the old image cannot start on a revision it does not know.
set -euo pipefail

DEPLOY_DIR=${LEAPASHORE_DEPLOY_DIR:-$HOME/leapashore/deploy}
BACKUP_DIR=${LEAPASHORE_BACKUP_DIR:-$HOME}
REGISTRY=${LEAPASHORE_REGISTRY:-ghcr.io/mortyyjt}
SITE=${LEAPASHORE_SITE:-leapashore.mortyyjt.site}
KEEP=${LEAPASHORE_KEEP:-5}
QUIET_WAIT=${LEAPASHORE_QUIET_WAIT:-600}
HEALTH_WAIT=${LEAPASHORE_HEALTH_WAIT:-180}
HEALTH_SETTLE=${LEAPASHORE_HEALTH_SETTLE:-15}
POLL=${LEAPASHORE_POLL:-10}
FOLLOW_POLL=${LEAPASHORE_FOLLOW_POLL:-3}
read -r -a DOCKER <<<"${LEAPASHORE_DOCKER:-sudo docker}"
STATE=$DEPLOY_DIR/.cd-deployed
LOCK=$DEPLOY_DIR/.cd-lock
RUNS=$DEPLOY_DIR/.cd-runs
SELF=$(cd "$(dirname "$0")" && pwd)/$(basename "$0")

say() { printf '[leapashore-cd] %s\n' "$*"; }
fail() { say "error: $*" >&2; exit 2; }
docker_() { "${DOCKER[@]}" "$@"; }
compose() { docker_ compose -f "$DEPLOY_DIR/compose.prod.yaml" "$@"; }
digest() {
  if command -v sha256sum >/dev/null; then sha256sum "$1" | cut -d' ' -f1; else shasum -a 256 "$1" | cut -d' ' -f1; fi
}

# The commit an image was last deployed from. The file holds `api=<sha>` and `web=<sha>` lines; a
# file from before that holds one commit for both.
deployed() {
  local found
  [ -s "$STATE" ] || { echo unknown; return; }
  found=$(sed -n "s/^$1=//p" "$STATE" | tail -n 1)
  [ -n "$found" ] || found=$(grep -E '^[0-9a-f]{40}$' "$STATE" | tail -n 1 || true)
  echo "${found:-unknown}"
}

record_deployed() {
  local api web service
  api=$(deployed api) web=$(deployed web)
  for service in $SERVICES; do
    case $service in api) api=$SHA ;; web) web=$SHA ;; esac
  done
  printf 'api=%s\nweb=%s\n' "$api" "$web" >"$STATE.new" && mv "$STATE.new" "$STATE"
}

status() {
  echo "deployed_api=$(deployed api)"
  echo "deployed_web=$(deployed web)"
  echo "compose=$(digest "$DEPLOY_DIR/compose.prod.yaml")"
  echo "caddyfile=$(digest "$DEPLOY_DIR/Caddyfile")"
}

# The containers each built image runs in: the api image also runs the worker and beat.
containers_of() {
  case $1 in
    api) echo "api worker beat" ;;
    web) echo "web" ;;
  esac
}

db_revision() {
  compose exec -T db psql -U leapashore -d leapashore -tAc 'select version_num from alembic_version' | tr -d '[:space:]'
}

backup() {
  local file
  file="$BACKUP_DIR/db-backup-$(date -u +%Y%m%d-%H%M%S)-pre-cd-$SHORT.sql.gz"
  say "backing up the database to $file"
  if ! compose exec -T db pg_dump -U leapashore -d leapashore | gzip >"$file.partial"; then
    rm -f "$file.partial"; fail "pg_dump failed"
  fi
  if ! gzip -t "$file.partial" || [ "$(gzip -dc "$file.partial" | tail -n 12 | grep -c 'PostgreSQL database dump complete')" -eq 0 ]; then
    rm -f "$file.partial"; fail "the backup is incomplete; nothing was changed"
  fi
  mv "$file.partial" "$file"
}

# An api restart drops an advisor turn that is streaming. Wait, up to QUIET_WAIT seconds, until no
# turn has started in the last two minutes; then go ahead regardless, since a deploy must not stall.
wait_for_quiet_advisor() {
  local waited=0
  while [ "$(compose logs --since 120s api 2>/dev/null | grep -c '"POST /api/advisor/chat' || true)" -gt 0 ]; do
    if [ "$waited" -ge "$QUIET_WAIT" ]; then
      say "advisor busy for ${QUIET_WAIT}s; deploying anyway"
      return
    fi
    say "advisor busy; waiting"
    sleep "$POLL"; waited=$((waited + POLL))
    [ "$POLL" -gt 0 ] || waited=$((waited + 1))
  done
}

site_answers() {
  local resolve=(--resolve "$SITE:443:127.0.0.1")
  [ "$(curl -fsS --max-time 10 "${resolve[@]}" "https://$SITE/api/health" || true)" = '{"status":"ok"}' ] &&
    curl -fsS --max-time 20 -o /dev/null "${resolve[@]}" "https://$SITE/"
}

# Every switched container is running and has not restarted since it was created: a worker that
# crashes on import does not show in the site's answers.
containers_running() {
  local container id state
  for container in $CONTAINERS; do
    id=$(compose ps -q "$container" 2>/dev/null || true)
    [ -n "$id" ] || return 1
    state=$(docker_ inspect -f '{{.State.Running}} {{.RestartCount}}' "$id" 2>/dev/null || true)
    [ "$state" = "true 0" ] || return 1
  done
}

# Healthy twice, HEALTH_SETTLE seconds apart, within HEALTH_WAIT seconds.
healthy() {
  local waited=0
  while [ "$waited" -le "$HEALTH_WAIT" ]; do
    if site_answers; then
      sleep "$HEALTH_SETTLE"
      if site_answers && containers_running; then return 0; fi
    fi
    sleep "$POLL"; waited=$((waited + POLL))
    [ "$POLL" -gt 0 ] || waited=$((waited + 1))
  done
  return 1
}

# Put back the images tagged `rollback` before the switch. Returns non-zero when the site is still not healthy.
rollback() {
  local container now
  set +e
  if [ -n "${OLD_REVISION:-}" ]; then
    now=$(db_revision)
    if [ -n "$now" ] && [ "$now" != "$OLD_REVISION" ]; then
      say "the new api migrated the database to $now; downgrading to $OLD_REVISION with the new image"
      if ! compose run --rm --no-deps -T api alembic downgrade "$OLD_REVISION"; then
        say "the downgrade failed; the previous images cannot start on this database" >&2
        return 1
      fi
    fi
  fi
  for container in $CONTAINERS; do
    docker_ tag "deploy-$container:rollback" "deploy-$container:latest"
  done
  # shellcheck disable=SC2086 # a list of container names
  compose up -d --no-deps --no-build --force-recreate $CONTAINERS
  # shellcheck disable=SC2086
  compose logs --tail 60 $CONTAINERS >&2
  healthy
}

# Keep the cd-* and pre-cd-* tags of the newest KEEP deploys in .cd-runs/history (our own order: a
# redeploy of an old commit is new here, whatever its image's creation date). Backups taken by hand
# (no "-pre-cd-" in the name) are never touched.
prune() {
  local keep container tag
  keep=$(tail -n "$KEEP" "$RUNS/history" | tr '\n' ' ')
  for container in $CONTAINERS; do
    for tag in $(docker_ images "deploy-$container" --format '{{.Tag}}' | grep -E '^(pre-)?cd-[0-9a-f]{7}$' || true); do
      [[ " $keep " == *" ${tag##*-} "* ]] || docker_ rmi "deploy-$container:$tag" >/dev/null || true
    done
  done
  # shellcheck disable=SC2012 # names are ours: no spaces or newlines
  ls -1t "$BACKUP_DIR"/db-backup-*-pre-cd-*.sql.gz 2>/dev/null | tail -n +$((KEEP + 1)) | while read -r old; do rm -f "$old"; done || true
  # shellcheck disable=SC2012
  ls -1t "$RUNS"/*.log 2>/dev/null | tail -n +$((KEEP * 4 + 1)) | while read -r old; do rm -f "$old" "${old%.log}.exit" "${old%.log}.pid"; done || true
}

deploy() {
  local service container
  local digest
  for service in $SERVICES; do
    digest=DIGEST_$service
    docker_ pull "$REGISTRY/leapashore-$service@${!digest}"
    docker_ tag "$REGISTRY/leapashore-$service@${!digest}" "$REGISTRY/leapashore-$service:$SHA"
  done
  docker_ logout ghcr.io >/dev/null 2>&1 || true
  say "pulled $SERVICES for $SHA"

  # What each container runs now, under a tag nothing else moves or prunes, so a rollback finds it
  # even when this deploy's own tags land on the same names (a redeploy of the same commit).
  for container in $CONTAINERS; do
    docker_ tag "deploy-$container:latest" "deploy-$container:rollback" || fail "deploy-$container:latest is missing"
  done
  if [[ " $SERVICES " == *" api "* ]]; then
    backup
    wait_for_quiet_advisor
    OLD_REVISION=$(db_revision) || fail "could not read the database revision"
    [ -n "$OLD_REVISION" ] || fail "the database has no Alembic revision"
  fi

  SWITCHING=1
  for service in $SERVICES; do
    for container in $(containers_of "$service"); do
      # The first deploy of a commit names what it replaced; a redeploy keeps that name.
      docker_ image inspect "deploy-$container:pre-cd-$SHORT" >/dev/null 2>&1 ||
        docker_ tag "deploy-$container:latest" "deploy-$container:pre-cd-$SHORT"
      docker_ tag "$REGISTRY/leapashore-$service:$SHA" "deploy-$container:cd-$SHORT"
      docker_ tag "$REGISTRY/leapashore-$service:$SHA" "deploy-$container:latest"
    done
  done
  say "switching: $CONTAINERS"
  # Recreated even when the image did not change (a redeploy), so a restart count read afterwards
  # belongs to this deploy's containers only.
  # shellcheck disable=SC2086
  compose up -d --no-deps --no-build --force-recreate $CONTAINERS
  if ! healthy; then
    UNHEALTHY=1
    say "health check failed"
    exit 1
  fi
  SWITCHING=0

  if ! { record_deployed && echo "$SHORT" >>"$RUNS/history"; }; then
    say "deployed $SHA and healthy, but could not record it in $STATE: the next plan will be off" >&2
    exit 7
  fi
  for service in $SERVICES; do
    docker_ rmi "$REGISTRY/leapashore-$service:$SHA" >/dev/null 2>&1 || true
  done
  prune || say "pruning old tags failed; nothing else is affected"
  say "deployed $SHA ($CONTAINERS)"
}

# The detached run's end: roll back if the switch had started, then hand the outcome to `result`.
finish() {
  local code=$1
  set +e
  if [ "${SWITCHING:-0}" = 1 ]; then
    say "rolling back $CONTAINERS"
    if rollback; then
      say "rolled back to the previous images"
      if [ "${UNHEALTHY:-0}" = 1 ]; then code=1; else code=3; fi
    else
      say "rolled back, but the site is still unhealthy: it needs a person" >&2
      code=6
    fi
  fi
  docker_ logout ghcr.io >/dev/null 2>&1
  [ "$(cat "$LOCK/pid" 2>/dev/null)" = "$$" ] && rm -rf "$LOCK"
  echo "$code" >"$RUNS/$RUN.exit"
}

# The pid is alive and is a deploy run, not another process that got the same pid later.
is_deploy_run() {
  [ -n "$1" ] && kill -0 "$1" 2>/dev/null && ps -p "$1" -o args= 2>/dev/null | grep -q leapashore-cd
}

lock_owner_alive() {
  is_deploy_run "$(cat "$LOCK/pid" 2>/dev/null || true)"
}

take_lock() {
  if ! mkdir "$LOCK" 2>/dev/null; then
    lock_owner_alive && return 1
    say "removing a lock left by a run that is gone"
    rm -rf "$LOCK"
    mkdir "$LOCK" 2>/dev/null || return 1
  fi
  echo $$ >"$LOCK/pid"
}

# Wait for run $RUN to finish, print its log and exit with its code.
follow() {
  [ -e "$RUNS/$RUN.log" ] || { say "no deploy $RUN on record" >&2; exit 4; }
  local limit=$((SECONDS + ${LEAPASHORE_RESULT_WAIT:-1800})) pid
  while [ ! -e "$RUNS/$RUN.exit" ]; do
    pid=$(cat "$RUNS/$RUN.pid" 2>/dev/null || true)
    if [ -n "$pid" ] && ! is_deploy_run "$pid" && [ ! -e "$RUNS/$RUN.exit" ]; then
      cat "$RUNS/$RUN.log"; say "the deploy died without a result: it needs a person" >&2; exit 6
    fi
    [ "$SECONDS" -lt "$limit" ] || { cat "$RUNS/$RUN.log"; say "still running" >&2; exit 5; }
    sleep "$FOLLOW_POLL"
  done
  cat "$RUNS/$RUN.log"
  exit "$(cat "$RUNS/$RUN.exit")"
}

parse_run() {
  RUN=$1
  [[ $RUN =~ ^[0-9]{1,20}(-[0-9]{1,5})?$ ]] || fail "not a run id: $RUN"
}

parse_sha() {
  SHA=$1
  [[ $SHA =~ ^[0-9a-f]{40}$ ]] || fail "not a full commit sha: $SHA"
  SHORT=${SHA:0:7}
}

parse_images() {
  [[ $1 =~ ^[a-z0-9@:,]+$ ]] || fail "bad image list"
  SERVICES=
  local image service digest
  for image in $(tr ',' ' ' <<<"$1"); do
    service=${image%%@*} digest=${image#*@}
    [[ $digest =~ ^sha256:[0-9a-f]{64}$ ]] || fail "not an image digest: $image"
    case $service in
      api | web) [[ " $SERVICES " != *" $service "* ]] || fail "$service named twice"
        SERVICES="$SERVICES $service"; printf -v "DIGEST_$service" '%s' "$digest" ;;
      *) fail "unknown service: $service" ;;
    esac
  done
  SERVICES=${SERVICES# }
  [ -n "$SERVICES" ] || fail "no service"
  CONTAINERS=
  for service in $SERVICES; do CONTAINERS="$CONTAINERS $(containers_of "$service")"; done
  CONTAINERS=${CONTAINERS# }
}

read -r -a WORDS <<<"${SSH_ORIGINAL_COMMAND:-}"
case "${WORDS[0]:-}" in
  status)
    [ "${#WORDS[@]}" -eq 1 ] || fail "usage: status"
    status
    ;;
  result)
    [ "${#WORDS[@]}" -eq 2 ] || fail "usage: result <run>"
    parse_run "${WORDS[1]}"
    follow
    ;;
  deploy)
    [ "${#WORDS[@]}" -eq 4 ] || fail "usage: deploy <sha> <api@sha256:…[,web@sha256:…]> <run>"
    parse_sha "${WORDS[1]}"
    parse_images "${WORDS[2]}"
    parse_run "${WORDS[3]}"
    if [ "${LEAPASHORE_CD_CHILD:-}" = 1 ]; then
      # The detached run. The session that started it handed it the lock.
      trap '' HUP
      echo $$ >"$LOCK/pid"
      trap 'finish $?' EXIT
      deploy
      exit 0
    fi
    IFS= read -r TOKEN || true
    [ -n "${TOKEN:-}" ] || fail "no registry token on stdin"
    take_lock || { say "another deploy is running" >&2; exit 75; }
    mkdir -p "$RUNS"
    [ ! -e "$RUNS/$RUN.log" ] || { rm -rf "$LOCK"; fail "run $RUN already exists"; }
    : >"$RUNS/$RUN.log"
    if ! printf '%s' "$TOKEN" | docker_ login ghcr.io -u leapashore-cd --password-stdin >/dev/null; then
      rm -rf "$LOCK"; fail "registry login failed"
    fi
    unset TOKEN
    LEAPASHORE_CD_CHILD=1 nohup bash "$SELF" >>"$RUNS/$RUN.log" 2>&1 </dev/null &
    # The lock is the run's from here, even if this session goes before the run writes its own pid.
    echo $! >"$LOCK/pid"
    echo $! >"$RUNS/$RUN.pid"
    follow
    ;;
  *)
    fail "unknown command"
    ;;
esac
