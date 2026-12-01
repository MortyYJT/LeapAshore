## Context

Production runs `deploy/compose.prod.yaml` on one server. The compose file names no image, so compose
calls the images `deploy-<service>:latest`; past manual deploys rolled back by tagging an older image
`latest` and running `up -d --no-deps --no-build`. This change keeps that convention: CD only changes
which image `latest` points at.

## Decisions

- **D1 Build on GitHub, pull on the server.** Building on the server competes with the running site for
  2 cores and 1.5 GB. GHCR is free for this public repository; images are linked to the repository with
  the `org.opencontainers.image.source` label so the workflow's `GITHUB_TOKEN` can push and pull them.
  BuildKit's registry cache (`:buildcache`, mode=max) keeps rebuilds of unchanged layers short.
- **D2 Forced command, token on stdin.** The private key is the only long-lived secret outside the
  server; with `restrict,command=` it cannot open a shell, forward ports or run anything else. The server
  holds no registry credential: each deploy logs in with the job's token and logs out after the pull.
- **D3 Detached run.** Earlier sessions recorded this server dropping SSH connections (handoff, PR #121–
  #126). A deploy killed between retagging and `up` would leave `latest` pointing at images that do not
  run. The session starts the work with `nohup` and follows its log; the run writes its exit code to
  `.cd-runs/<sha>.exit`; `remote.sh` asks `result <sha>` after a drop and starts the deploy again only
  when the server has no record of it.
- **D4 Backup only when the api changes.** Only the api image runs migrations and writes the database.
  A web-only deploy restarts one stateless container (under a second in past deploys), so it skips the
  630 MB dump.
- **D5 Quiet advisor, bounded.** An api restart cuts a streaming advisor turn. The deploy waits while
  `POST /api/advisor/chat` appears in the last two minutes of api logs, at most 10 minutes, then goes
  ahead: a deploy must not stall on a busy afternoon. Past manual deploys aborted instead; with CD there
  is nobody to retry.
- **D6 Health = Caddy path, twice.** `https://leapashore.mortyyjt.site/api/health` must answer `{"status":
  "ok"}` and `/` must answer 2xx, resolved to 127.0.0.1 so the check goes through the real Caddy. The api
  container runs `alembic upgrade head` before uvicorn, so a failed migration never answers. Twice, 15 s
  apart, so a container that starts and then crashes is caught.
- **D7 Config drift stops the deploy.** The script never writes `deploy/`. The server's Caddyfile has
  been edited on the server before (Melbourne Marketplace, 2026-12-02); syncing it automatically could
  take another site down.

- **D8 Review fixes (before the first merge).** A fresh-context review found eleven faults; all fixed:
  rollback after a migration downgrades with the new image first (the old image's `alembic upgrade head`
  fails on an unknown revision); a failure anywhere after the first retag rolls back (an EXIT trap),
  with exit codes that say which; the running images are pinned as `rollback` before retagging, so a
  redeploy of the same commit cannot orphan them; the key's secrets moved to the `production`
  environment limited to `main`; automatic runs deploy only `main`'s head; the lock holds a pid and a
  dead owner's lock is taken over; runs are named by the workflow run, not the commit; the deployed
  commit is kept per image; worker and beat must be running with no restart; the scripts come from the
  workflow's commit; pruning follows our own deploy order. A second review found four more, also fixed:
  `--force-recreate` on both switches (a redeploy of the same image kept an old restart count and
  failed the health check), exit 7 for a healthy deploy that could not record itself, a lock pid must
  belong to a `leapashore-cd` process, and images are pulled by the digest the build reported. A third
  pass found two small ones, fixed: no shared registry build cache (another branch could poison it),
  and `result` checks a dead run's pid by name too.

## Risks

- A migration that is not add-only would make the automatic rollback unsafe. The rule stays: migrations
  only add; anything else is deployed by hand.
- The deploy key can replace production with any image in GHCR under a commit's tag. Its secrets are
  readable only by jobs in the `production` environment, which only `main` may use; branch protection
  on `main` (required checks, pull requests) is the boundary. Images are pulled by the digest the build
  job reported, so a tag moved in GHCR afterwards changes nothing.
