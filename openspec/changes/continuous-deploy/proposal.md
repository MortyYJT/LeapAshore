## Why

Every deploy so far was done by hand: `git archive` and `rsync` to the server, then `docker compose up
-d --build` there, with a backup, tags for rollback and read-only checks typed in each time. The server
has 2 cores and 3.6 GB of memory shared with other projects (about 1.5 GB free, swap in use), and
building the Next.js and Python images on it is the heaviest thing it does. MortyYJT chose
(2026-12-02, `note/decisions.md`) to build on GitHub's machines and deploy automatically once CI passes
on `main`, with a backup before and an automatic rollback when the site is not healthy after.

## What Changes

- **Build on GitHub**: `.github/workflows/deploy.yml` runs after "Offline CI" succeeds on a push to
  `main` (or by hand for a given commit). It builds only the images whose directory changed since the
  deployed commit (`api/` → the api image, which the worker and beat also run; `web/` → the web image)
  and pushes them to GHCR as `ghcr.io/mortyyjt/leapashore-{api,web}:<sha>`.
- **A key that can only deploy**: a new SSH key, held as a repository secret, is accepted by the server
  only as the forced command `~/bin/leapashore-cd` (`deploy/cd/leapashore-cd.sh`) with `restrict`. It
  knows three commands: `status`, `deploy <sha> <services>`, `result <sha>`. The GHCR token comes on
  stdin and lives only as long as the workflow job.
- **The deploy on the server**: pull → for the api: back up the database (checked complete) and wait up
  to 10 minutes for no advisor turn to have started in the last two → keep the running images as
  `pre-cd-<sha7>` → switch with `up -d --no-deps --no-build` → health check through Caddy (twice, 15
  s apart, within 3 minutes) → record the commit. A failed check puts the `pre-cd` images back and
  fails the workflow. It runs detached from the SSH session, so a dropped connection does not stop it
  halfway; the workflow reconnects and asks for the result.
- **Config is not synced**: if the server's `deploy/compose.prod.yaml` or `deploy/Caddyfile` differs
  from the commit's, the workflow stops before building, and a person syncs `deploy/` by hand.
- **Housekeeping**: the newest 5 `cd-*` and `pre-cd-*` tags per container image and 5 backups made by
  the deploy are kept; backups taken by hand are never touched.

## Non-goals

- No migration rollback: Alembic migrations stay add-only, so old images run on the new schema.
- No staging environment, no approval step (MortyYJT chose automatic).
- Data imports (`app.collect.importer`, snapshot ingest) stay manual commands.
