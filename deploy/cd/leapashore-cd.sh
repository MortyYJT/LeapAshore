#!/usr/bin/env bash
# The server half of continuous deployment (openspec/changes/continuous-deploy).
#
# Installed on the production server as ~/bin/leapashore-cd and run only as the forced command of the
# GitHub Actions deploy key, so that key can do nothing else (docs/deploy.md "Continuous deployment").
# The command comes from SSH_ORIGINAL_COMMAND:
#
#   status                  print the deployed commit and the sha256 of the server's compose file and
#                           Caddyfile, so the workflow can tell whether deploy/ on the server matches
#   deploy <sha> <services> pull the images built for <sha> and switch to them; <services> is api, web
#                           or api,web; a GHCR token valid for this run is read from stdin. The work
#                           runs detached from the session and logs to .cd-runs/<sha>.log
#   result <sha>            wait for that deploy to finish, print its log, exit with its code (4: no
#                           such deploy, 5: still running after LEAPASHORE_RESULT_WAIT seconds)
#
# A deploy: pull → (api) back up the database → (api) wait for the advisor to be quiet → keep the
# running images as pre-cd-<sha7> → switch → health check through Caddy → record the commit. If the
# check fails, the pre-cd images go back and the script exits 1. Images are never built here.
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
read -r -a DOCKER <<<"${LEAPASHORE_DOCKER:-sudo docker}"
STATE=$DEPLOY_DIR/.cd-deployed
LOCK=$DEPLOY_DIR/.cd-lock

say() { printf '[leapashore-cd] %s\n' "$*"; }
fail() { say "error: $*" >&2; exit 2; }
docker_() { "${DOCKER[@]}" "$@"; }
compose() { docker_ compose -f "$DEPLOY_DIR/compose.prod.yaml" "$@"; }
digest() {
  if command -v sha256sum >/dev/null; then sha256sum "$1" | cut -d' ' -f1; else shasum -a 256 "$1" | cut -d' ' -f1; fi
}

status() {
  local deployed=unknown
  [ -s "$STATE" ] && deployed=$(tr -d '[:space:]' <"$STATE")
  echo "deployed=$deployed"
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

healthy_once() {
  local resolve=(--resolve "$SITE:443:127.0.0.1")
  [ "$(curl -fsS --max-time 10 "${resolve[@]}" "https://$SITE/api/health" || true)" = '{"status":"ok"}' ] &&
    curl -fsS --max-time 20 -o /dev/null "${resolve[@]}" "https://$SITE/"
}

# Healthy twice, HEALTH_SETTLE seconds apart, within HEALTH_WAIT seconds: a container that starts
# and then crashes (a failed migration, a bad setting) is not taken for a good deploy.
healthy() {
  local waited=0
  while [ "$waited" -le "$HEALTH_WAIT" ]; do
    if healthy_once; then
      sleep "$HEALTH_SETTLE"
      healthy_once && return 0
    fi
    sleep "$POLL"; waited=$((waited + POLL))
    [ "$POLL" -gt 0 ] || waited=$((waited + 1))
  done
  return 1
}

# Keep the newest KEEP cd-* and pre-cd-* tags of a container image, and KEEP database backups made
# here. Backups taken by hand (no "-pre-cd-" in the name) are never touched.
prune() {
  local container prefix
  for container in $CONTAINERS; do
    for prefix in cd pre-cd; do
      docker_ images "deploy-$container" --format '{{.Tag}}' | grep -E "^$prefix-[0-9a-f]{7}$" |
        tail -n +$((KEEP + 1)) | while read -r tag; do docker_ rmi "deploy-$container:$tag" >/dev/null || true; done || true
    done
  done
  # shellcheck disable=SC2012 # names are ours: no spaces or newlines
  ls -1t "$BACKUP_DIR"/db-backup-*-pre-cd-*.sql.gz 2>/dev/null | tail -n +$((KEEP + 1)) | while read -r old; do rm -f "$old"; done || true
  # shellcheck disable=SC2012
  ls -1t "$RUNS"/*.log 2>/dev/null | tail -n +$((KEEP * 4 + 1)) | while read -r old; do rm -f "$old" "${old%.log}.exit"; done || true
}

deploy() {
  local service container
  for service in $SERVICES; do
    docker_ pull "$REGISTRY/leapashore-$service:$SHA"
  done
  docker_ logout ghcr.io >/dev/null 2>&1 || true
  say "pulled $SERVICES for $SHA"

  if [[ " $SERVICES " == *" api "* ]]; then
    backup
    wait_for_quiet_advisor
  fi

  for service in $SERVICES; do
    for container in $(containers_of "$service"); do
      docker_ tag "deploy-$container:latest" "deploy-$container:pre-cd-$SHORT"
      docker_ tag "$REGISTRY/leapashore-$service:$SHA" "deploy-$container:cd-$SHORT"
      docker_ tag "$REGISTRY/leapashore-$service:$SHA" "deploy-$container:latest"
    done
  done
  say "switching: $CONTAINERS"
  # shellcheck disable=SC2086 # a list of container names
  compose up -d --no-deps --no-build $CONTAINERS

  if ! healthy; then
    say "health check failed; rolling back $CONTAINERS"
    for container in $CONTAINERS; do
      docker_ tag "deploy-$container:pre-cd-$SHORT" "deploy-$container:latest"
    done
    # shellcheck disable=SC2086
    compose up -d --no-deps --no-build $CONTAINERS
    # shellcheck disable=SC2086
    compose logs --tail 60 $CONTAINERS >&2 || true
    if healthy; then say "rolled back to the previous images"; else say "rolled back, but the site is still unhealthy" >&2; fi
    exit 1
  fi

  echo "$SHA" >"$STATE"
  for service in $SERVICES; do
    docker_ rmi "$REGISTRY/leapashore-$service:$SHA" >/dev/null || true
  done
  prune
  say "deployed $SHA ($CONTAINERS)"
}

# Wait for the run of $SHA to finish, print its log and exit with its code. A deploy runs detached
# from the SSH session (the server is known to drop sessions), so the workflow can reconnect and ask.
follow() {
  [ -e "$RUNS/$SHA.log" ] || { say "no deploy of $SHA on record" >&2; exit 4; }
  local limit=$((SECONDS + ${LEAPASHORE_RESULT_WAIT:-1800}))
  while [ ! -e "$RUNS/$SHA.exit" ]; do
    [ "$SECONDS" -lt "$limit" ] || { cat "$RUNS/$SHA.log"; say "still running" >&2; exit 5; }
    sleep "$FOLLOW_POLL"
  done
  cat "$RUNS/$SHA.log"
  exit "$(cat "$RUNS/$SHA.exit")"
}

parse_sha() {
  SHA=$1
  [[ $SHA =~ ^[0-9a-f]{40}$ ]] || fail "not a full commit sha: $SHA"
  SHORT=${SHA:0:7}
}

parse_services() {
  [[ $1 =~ ^[a-z,]+$ ]] || fail "bad service list"
  SERVICES=
  local service
  for service in $(tr ',' ' ' <<<"$1"); do
    case $service in
      api | web) [[ " $SERVICES " == *" $service "* ]] || SERVICES="$SERVICES $service" ;;
      *) fail "unknown service: $service" ;;
    esac
  done
  SERVICES=${SERVICES# }
  [ -n "$SERVICES" ] || fail "no service"
  CONTAINERS=
  for service in $SERVICES; do CONTAINERS="$CONTAINERS $(containers_of "$service")"; done
  CONTAINERS=${CONTAINERS# }
}

RUNS=$DEPLOY_DIR/.cd-runs
FOLLOW_POLL=${LEAPASHORE_FOLLOW_POLL:-3}
SELF=$(cd "$(dirname "$0")" && pwd)/$(basename "$0")
read -r -a WORDS <<<"${SSH_ORIGINAL_COMMAND:-}"
case "${WORDS[0]:-}" in
  status)
    [ "${#WORDS[@]}" -eq 1 ] || fail "usage: status"
    status
    ;;
  result)
    [ "${#WORDS[@]}" -eq 2 ] || fail "usage: result <sha>"
    parse_sha "${WORDS[1]}"
    follow
    ;;
  deploy)
    [ "${#WORDS[@]}" -eq 3 ] || fail "usage: deploy <sha> <api|web|api,web>"
    parse_sha "${WORDS[1]}"
    parse_services "${WORDS[2]}"
    if [ "${LEAPASHORE_CD_CHILD:-}" = 1 ]; then
      # The detached run: it holds the lock taken by the session that started it.
      trap '' HUP
      # shellcheck disable=SC2154 # code is assigned inside the trap
      trap 'code=$?; docker_ logout ghcr.io >/dev/null 2>&1 || true; rmdir "$LOCK" 2>/dev/null || true; echo "$code" >"$RUNS/$SHA.exit"' EXIT
      deploy
      exit 0
    fi
    IFS= read -r TOKEN || true
    [ -n "${TOKEN:-}" ] || fail "no registry token on stdin"
    mkdir "$LOCK" 2>/dev/null || { say "another deploy is running" >&2; exit 75; }
    mkdir -p "$RUNS"
    rm -f "$RUNS/$SHA.exit"
    : >"$RUNS/$SHA.log"
    if ! printf '%s' "$TOKEN" | docker_ login ghcr.io -u leapashore-cd --password-stdin >/dev/null; then
      rmdir "$LOCK"; fail "registry login failed"
    fi
    unset TOKEN
    LEAPASHORE_CD_CHILD=1 nohup bash "$SELF" >>"$RUNS/$SHA.log" 2>&1 </dev/null &
    follow
    ;;
  *)
    fail "unknown command"
    ;;
esac
