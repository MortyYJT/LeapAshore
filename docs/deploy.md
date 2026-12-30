# Deploying LeapAshore

Operations guide for the production server, moved here from `note/handoff.md` on 2026-10-31. The current production state (Alembic revision, latest backup, data counts) is in `note/handoff.md`; per-task deploy results are in [measurements.md](measurements.md). Commands run on the server in `~/leapashore/deploy` unless they say otherwise; `...` stands for `sudo docker compose -f compose.prod.yaml`.

## First-time setup

On a fresh server with Docker, from the repository root:

```bash
cp deploy/.env.example deploy/.env   # set POSTGRES_PASSWORD and CHAT_API_KEY; the template lists every other setting
docker compose -f deploy/compose.prod.yaml up -d --build
```

The api container applies the Alembic migrations and runs the idempotent seeds at start-up (`api/Dockerfile`), which put the base catalogue and the roadmap in place. Then load the collected requirements with [Import collected data](#import-collected-data) and the advisor's snapshot text with [Ingest snapshots](#ingest-snapshots). Production starts in anonymous mode; see [Switch to sign-in mode](#switch-to-sign-in-mode).

## Server and routine deploy

- Server: `ubuntu@43.161.224.82`; SSH with `-i ~/.ssh/leapashore_prod -o IdentitiesOnly=yes` (that key is not in ssh-agent).
- SSH accepts keys only (since 2026-10-31): `/etc/ssh/sshd_config.d/01-hardening.conf` turns off password, keyboard-interactive and root logins. It sorts before `50-cloud-init.conf`, which still says `PasswordAuthentication yes`, and sshd keeps the first value it reads. fail2ban bans an address for 1 hour after 5 failures in 10 minutes (`/etc/fail2ban/jail.d/sshd.local`); `sudo fail2ban-client status sshd` lists bans, `sudo fail2ban-client set sshd unbanip <ip>` lifts one. If key login ever fails, use the VNC login in the Tencent Cloud console.
- Secrets live in the server's `~/leapashore/deploy/.env`, never in the repository.
- **Routine release.** Follow Continuous deployment below. The production host runs images built by GitHub. Its `~/leapashore/deploy/` holds the active configuration, deployment state and run records. The adjacent `api/` and `web/` directories are empty build contexts. The application source lives in Git. Never run a checkout-wide sync with deletion over this directory.
- **Emergency rebuild.** Use a complete, reviewed checkout of the intended commit in a separate directory. Take a verified database backup before switching an API image. Keep production configuration, volume bindings, previous image tags and CD state intact. Use the deployment workflow for the switch and run data imports separately.
- **After a deploy, read-only checks only** (status codes, pages without errors). In anonymous mode `GET /api/profile` creates an anonymous subject: don't call it, or delete that subject by id afterwards. Never run the full walkthrough against production: its clean-up only deletes local data.
- **Caddy only:** after changing only the Caddy configuration, `... up -d --force-recreate --no-deps caddy`. Without `--force-recreate`, compose does not recreate the container for a changed Caddyfile, and the new file from rsync never reaches the old container's single-file mount. A deploy that changes the Caddyfile needs this step after `up -d --build` too.
- **The personal site:** `mortyyjt.site` and `www` are the owner's personal site, served by this server's Caddy from `/srv/mortyyjt.site` and uploaded by the personal site repository's GitHub Actions (its key is restricted to that folder with rrsync). The last two site blocks in `deploy/Caddyfile` and the `/srv/mortyyjt.site` mount in compose belong to it; do not remove them, and before a deploy check that `main`'s Caddyfile still has them, or the personal site goes down.
- **Other projects on this server:** Melbourne Marketplace (`market.mortyyjt.site`, containers `marketplace-*`) shares this Caddy; its nginx joins the `deploy_default` network as `marketplace-web`. Its block was added on the server on 2026-12-02 and copied into `deploy/Caddyfile` the same day. Keep it; before syncing `deploy/` compare the server's Caddyfile with `main`'s, since anything added on the server alone is lost by a sync.

## Continuous deployment

Since 2026-12-02 (`openspec/changes/continuous-deploy`). A push to `main` whose "Offline CI" passes runs `.github/workflows/deploy.yml`: it asks the server what it runs, builds on GitHub only the images whose directory changed since the commit each image was deployed from (`api/` → `ghcr.io/mortyyjt/leapashore-api`, also run by worker and beat; `web/` → `leapashore-web`), and the server pulls them by digest and switches to them. Nothing is built on the server. An automatic run deploys only `main`'s current head; re-running an older commit's CI deploys nothing. Shared infrastructure configuration and catalogue imports remain explicit operations.

- **What a deploy does on the server** (`deploy/cd/leapashore-cd.sh`, installed as `~/bin/leapashore-cd`): pull → tag what each container runs as `deploy-<container>:rollback` → if the api changes, `pg_dump` to `~/db-backup-<UTC time>-pre-cd-<sha7>.sql.gz` (checked complete, or the deploy stops before changing anything), wait up to 10 minutes for no advisor turn in the last 2 minutes, and note the Alembic revision → tag the new images `latest` (and `cd-<sha7>`; the first deploy of a commit also tags what it replaced `pre-cd-<sha7>`) → `up -d --no-deps --no-build --force-recreate` (recreated even on a redeploy, so a restart counted afterwards is this deploy's) → `https://leapashore.mortyyjt.site/api/health` and `/` through Caddy twice 15 s apart, and every switched container running with no restart, within 3 minutes → record the commit per image in `deploy/.cd-deployed` (`api=…`, `web=…`).
- **Automatic rollback**: any failure after the first retag (unhealthy, `up` failing, an error in between) puts the `rollback` images back. If the new api had migrated the database, the new image first runs `alembic downgrade <noted revision>`, because the old image's start command (`alembic upgrade head`) cannot start on a revision it does not know. If the downgrade or the rollback fails the workflow ends with exit 6: **production needs a person** (restore from the backup the deploy just made).
- **Exit codes** (the workflow prints what each means): 0 deployed; 1 unhealthy, rolled back; 2 refused or stopped before anything changed; 3 failed during the switch, rolled back; 4 no such run; 5 still running; 6 rollback failed or the run died; 7 deployed and healthy but the deployed commit was not recorded (fix `deploy/.cd-deployed` by hand); 75 another deploy is running.
- **Runs and logs**: each attempt is named `<workflow run id>-<attempt>` and logs to `~/leapashore/deploy/.cd-runs/<run>.log`; it runs detached from the SSH session, and the workflow reconnects with `result <run>` if the session drops. The lock `deploy/.cd-lock` holds the running deploy's pid; a lock whose process is gone, or whose pid now belongs to something that is not `leapashore-cd`, is taken over.
- **Kept**: `cd-*` and `pre-cd-*` tags of the newest 5 deploys (in deploy order, `.cd-runs/history`) and the newest 5 `-pre-cd-` backups. Backups and tags made by hand are not touched.
- **Redeploy or go back**: Actions → Deploy → Run workflow, with a commit of `main` and optionally `api`, `web` or `api,web`. Going back deploys both images by default. Migrations are add-only, so an older api runs on the newer schema only if its revision is known to it: going back past a migration needs `alembic downgrade` by hand first.
- **Roll back by hand**: `sudo docker tag deploy-<container>:pre-cd-<sha7> deploy-<container>:latest` for each container (or `:rollback` right after a deploy), then `... up -d --no-deps --no-build <containers>`.
- **`deploy/` is never synced by CD.** If the server's `compose.prod.yaml` or `Caddyfile` differs from the commit's, the workflow stops before building. Sync by hand (compare first: other sites live in that Caddyfile), apply it (`up -d`, or `--force-recreate --no-deps caddy` for the Caddyfile), then re-run the workflow.
- **Data imports** (requirements, materials, snapshot ingest) stay manual; run them after the deploy that ships the files.
- **The key**: `~/.ssh/authorized_keys` on the server has one line `restrict,command="/home/ubuntu/bin/leapashore-cd" ssh-ed25519 … leapashore-cd`. The private half and the pinned host key are secrets of the GitHub environment `production` (`PROD_SSH_KEY`, `PROD_KNOWN_HOSTS`), whose deployment branch policy allows only `main`; the repository variable `PROD_SSH_TARGET` is `ubuntu@<server>`. To revoke CD, delete that line. To update the script, copy `deploy/cd/leapashore-cd.sh` to `~/bin/leapashore-cd` by hand (CD does not update itself).
- **Commands the key accepts**: `status`, `deploy <sha> <api@sha256:…[,web@sha256:…]> <run>` (GHCR token on stdin), `result <run>`. Anything else is refused before docker runs.

## Services

- **Redis:** compose has a `redis` service (advisor limits, reused by Celery), volume `redis-data`; api starts only when it is healthy. Today's site token usage: `... exec redis redis-cli --scan --pattern 'leapashore:tokens:site:*'`, then `GET` the key.
- **Collection queue** (from PR #50): production compose has `worker` (`--pool threads --concurrency 2`) and `beat` (exactly one). Snapshots live in the named volume `snapshots` (`/app/var/snapshots`), beat's schedule file in the volume `beat-data`. Beat re-collects pages not collected for 30 days at 04:07 Beijing time (default 200 pages and 1 yuan of model cost per day; `COLLECT_*` in `deploy/.env`) and runs the 90-day anonymous clean-up at 03:17 (it deletes only when `AUTH_ENABLED=true`, so step 6 of [Switch to sign-in mode](#switch-to-sign-in-mode) needs no cron). Progress: `... exec -T worker python -m app.collect.queue status --budget daily:$(TZ=Asia/Shanghai date +%F)`. To bring changes found in production into the repository: in the container `python -m app.collect.queue export --out /app/var/snapshots/_export`, `docker cp` it out, compare with the repository's files, review, commit, and import as below. The production image has no Chrome, so pages that need rendering are recorded as `deferred` there.
- **Conversation persistence** (from PR #56) deploys like any other change: the api container's `alembic upgrade head` creates the four checkpoint tables. A conversation waiting for confirmation at the moment of the deploy (still in memory then) loses its last step. Conversation count: `... exec -T db psql -U leapashore -d leapashore -c "select count(distinct thread_id) from checkpoints"` (database and user as in `deploy/.env`). Manual 90-day conversation clean-up: `... exec -T api python -m app.cleanup --conversations-only` (add `--apply` to delete).
- **Stopping a turn** (from PR #96): `POST /api/advisor/stop` and the rule that one conversation runs one turn at a time are kept in the api process's memory (`api/app/agent/halt.py`, `_running` in `api/app/routers/advisor.py`). The api container runs one uvicorn process; with more than one worker the flags have to move to Redis first. A restart of the api while a turn runs drops the flags with the turn, which is harmless. API and web deploy together for this change: the page reads the stream's `step` events.

## Import collected data

The way used since PR #52:

1. Unpack a tgz of the snapshot metadata into a separate folder in the api container (such as `/app/var/importmeta`).
2. Run a temporary script that calls `import_school(session, data, schools, root=<that folder>/snapshots)` for each file. Write the script to a file, `scp` it and `docker cp` it in; do not feed it to `docker compose exec` through ssh's standard input.
3. **Do not use `--prune`**: it would delete 3 earlier Curtin programs that have no CRICOS code.
4. Delete the tgz, the script and the unpacked folder afterwards.

The older way (PR #48), for reference: the local snapshot metadata JSON was copied into the api container temporarily and deleted right after the import (its `text_path` contains local paths; the importer does not read it): locally `cd api/var && tar czf <tmp>/snapmeta.tgz --exclude='_*' $(cd snapshots && find . -name '*.json' -not -name '_*' | sed 's#^#snapshots/#')`, `scp` to the server, `sudo docker cp` into `deploy-api-1:/app/var/`, `... exec -T api sh -c 'cd /app/var && tar xzf snapmeta.tgz && cd /app && python -m app.collect.importer'`, then `rm -rf /app/var/snapshots /app/var/snapmeta.tgz` in the container and delete the tgz on the server.

## Import extracted materials

From PR #103. Application materials are read from stored snapshots in their own pass (`python -m app.collect.material_extract`, brief in `api/data/requirements/README.md`) and land in the requirement files as a `materials` block per program. To bring them to production:

1. Review and commit the changed `api/data/requirements/<school>.json` files, and deploy as usual so the api image holds them (`/app/data/requirements/`).
2. `... exec -T api python -m app.collect.importer --materials-only data/requirements/<school>.json …` (several files at once, or none for every file). It writes `program_materials` and `programs.materials_snapshot_sha256` for programs the catalogue already holds and nothing else: no program, source, snapshot version, requirement value or deadline. It needs no snapshot files. It prints one JSON line per file (`materials_written`, `materials_unchanged`, `materials_withdrawn`, `not_extracted`, `not_in_catalogue`); a second run reports only `materials_unchanged`.
3. Read-only check: `curl -s 'https://leapashore.mortyyjt.site/api/programs?ids=<program id>'` shows `materials` as an object for an extracted program and `null` for one that is not.
4. Rollback of the data: withdraw the programs (`material_extract withdraw`), commit, deploy and import again, or `DELETE FROM program_materials` and `UPDATE programs SET materials_snapshot_sha256 = NULL` for the programs concerned. Applicants' ticks are stored by material key with the requirement's digest; ticks on removed entries stop counting and are dropped with the applicant's next edit.

Rolling back the code to an image from before PR #103 needs no database change: the migration only adds a table and three columns, and the old `application_plans.materials_ready` column is still there. Ticks made after the upgrade are not shown by the old code.

`LEAPASHORE_SNAPSHOT_ROOT` points the collection tools at a snapshot store that is not this checkout's `api/var/snapshots` (a worktree without snapshots, for example). Production does not set it.

## Ingest snapshots

From P1 #5 (snapshot RAG); redo after large changes to collection files or snapshots. Production's `snapshots` volume started empty.

1. Locally, bundle the referenced snapshot texts and metadata (without `text_path`, which contains local paths): `cd api && .venv/bin/python -m app.collect.chunks bundle --out <tmp>/snaptext.tgz`. Only the `.txt` + `.json` referenced by collection files are bundled; pages the local queue collected but no file includes are left out (production's queue collects its own).
2. `scp` it to the server, `sudo docker cp snaptext.tgz deploy-worker-1:/tmp/`, then `... exec -T worker sh -c 'cd /app/var/snapshots && tar xzf /tmp/snaptext.tgz && rm /tmp/snaptext.tgz'` (files with the same name have the same content; they are named by sha256).
3. `... exec -T worker python -m app.collect.chunks ingest` (no `--prune`); record the output in [measurements.md](measurements.md). A second run should write 0 pages.
4. Delete the tgz on the server. Rollback: the three `snapshot_*` tables can be emptied (`TRUNCATE snapshot_pages CASCADE`); after a code rollback the advisor no longer reads them, and the tables stay (add-only schema).

## Move the database image to pgvector

From PR #58; follow this for any future rebuild of the database. Do not switch the image on the old volume: the old image is Alpine (musl) and the new one Debian (glibc); both call their locale `en_US.utf8` but sort text differently. Starting pgvector locally on the old data directory made `amcheck` report 7 of 53 btree indexes out of order (including `programs_pkey` and `sources_url_key`), and PostgreSQL gave no warning at start-up. Do not run a normal `up -d --build` either: the new volume is empty, so the api would create tables and seed an empty database in production. Order:

1. Back up: `... exec -T db pg_dump -U leapashore -d leapashore | gzip > ~/db-backup-<date>-pre-pgvector.sql.gz`.
2. Sync the code as above, but do not `up` yet.
3. Stop the services that write: `... stop api worker beat`.
4. Final dump (custom format) and digest: `... exec -T db pg_dump -U leapashore -d leapashore -Fc > ~/pgvector-move.dump`. The digest script (per table: row count + md5 of the sorted rows' md5s, independent of collation) is in PR #58's run log (`openspec/changes/archive/2026-10-31-hybrid-retrieval/tasks.md`); `docker cp` it into the container, run it with `psql -f` and save the output as `~/digest-old.txt`.
5. `... up -d db`: new image, new volume `pgdata`, initialised with `POSTGRES_INITDB_ARGS` (`C` collation). Wait for healthy.
6. `... exec -T db pg_restore -U leapashore -d leapashore --no-owner --exit-on-error < ~/pgvector-move.dump`, run the same digest script into `~/digest-new.txt`; `diff` must show no difference. Run `amcheck` once too (create the extension, check, drop the extension).
7. `... up -d --build`: the api's Alembic goes to `e3a9c5d17b42`. Then read-only checks.
8. Rollback (as it stood on 10-30; the `db-data` volume no longer exists, see below): put back the previous `compose.prod.yaml` and code (db on `postgres:16-alpine`, volume `db-data`) and `up -d --build`. The old volume was never written, so you return to the data as of step 3; writes to the new database after step 7 are lost. The new code cannot use the old volume (`CREATE EXTENSION vector` is not available in the Alpine image).

The old volume `deploy_db-data` from this move was deleted on 2026-10-31 (it stopped at 14:44 Beijing time on 10-30); roll back with the latest backup.

## Turn on vector retrieval

Done on 2026-11-01 (PR #85; numbers in [measurements.md](measurements.md#vector-and-hybrid-retrieval-on-the-v2-set-and-choosing-k-pr-85)). To redo it (a new key, a new model, a rebuilt database):

1. Put `EMBED_API_KEY=…` in the server's `deploy/.env` and change the privacy policy (`web/app/privacy/page.tsx`) in the same deploy if the provider changes; then `... up -d --force-recreate --no-deps api worker beat` (a changed `.env` reaches the containers only when they are recreated). `exec -T api sh -c 'test -n "$EMBED_API_KEY" && echo set'` checks it without printing it.
2. Programs: `... exec -T api python -m app.agent.embeddings --dry-run`, then `... exec -T -e EMBED_TIMEOUT_SECONDS=30 api python -m app.agent.embeddings` (the 3 s default is for single questions; a batch of 32 can take longer). About 2.5 minutes in production.
3. Page chunks: `... exec -T worker python -m app.agent.embeddings --chunks --dry-run`, then embed them **throttled**: one unthrottled run hit SiliconFlow's `TPM limit reached` (HTTP 429) after 6 minutes and 19,680 chunks (about 4.65 M tokens, while a local run used the same key). Run it in a loop of `--chunks --limit 1500` (about 350 k tokens) at most once a minute, waiting 2 minutes after an error, until the dry run reports `stale: 0`; every run continues where the last stopped. Do not run a local backfill on the same key at the same time.
4. Read-only check: `... exec -T api python -m evals.run_advisor --split tune` must report `hybrid (used: hybrid)` and `fallback_rate` 0.
5. Locally, the held-out comparison is in `evals/run_advisor.py` (`--retrieval vector|hybrid`, run once each on held-out, `--compare` with the committed `fts` file) and the passage comparison in `evals/run_passages.py --retrieve --retrieval fts|vector|hybrid` (no model call).

## Switch to sign-in mode

Any agent can do steps 3–8 once the owner has done steps 1–2. The code sends over implicit TLS (`smtplib.SMTP_SSL`), so the port is 465 for any of the providers below.

The owner chose (2026-10-31) a personal mailbox's SMTP instead of Tencent Cloud SES: QQ Mail or Gmail. SES stays possible (see the end of this section).

1. Owner: turn on SMTP and get a password made for apps, never the account password.
   - **QQ Mail:** mail.qq.com → Settings → Account → "POP3/IMAP/SMTP/Exchange/CardDAV/CalDAV service", turn on IMAP/SMTP and save the 16-character authorisation code (授权码). Server `smtp.qq.com`, port 465 with SSL (587 is the TLS port, which this code does not use); user name is the full address ([QQ Mail help](https://help.mail.qq.com/detail/108/1090/), checked 2026-10-31). Changing the QQ password voids the code.
   - **Gmail:** turn on 2-Step Verification, then create an app password at myaccount.google.com/apppasswords. Server `smtp.gmail.com`, 465 for SSL (587 is TLS); user name is the full address ([Google Workspace help, "Send email from a printer, scanner, or app"](https://knowledge.workspace.google.com/admin/gmail/send-email-from-a-printer-scanner-or-app), checked 2026-10-31). Changing the Google password revokes app passwords.
2. Owner: fill the server's `~/leapashore/deploy/.env` (template `deploy/.env.example`) **yourself**, not in a chat or the repository: `AUTH_ENABLED=true`, `MAIL_BACKEND=smtp`, `SMTP_HOST=smtp.qq.com` (or `smtp.gmail.com`), `SMTP_PORT=465`, `SMTP_USER=<the full mailbox address>`, `SMTP_PASSWORD=<the authorisation code or app password>`, `MAIL_FROM=鱼跃彼岸 <the same address as SMTP_USER>` (a personal mailbox may refuse or rewrite another sender address). `SMTP_HOST` must be set: its default is the SES host.
3. Check that the six variables are present without printing the password: `grep -E '^(AUTH_ENABLED|MAIL_BACKEND|SMTP_HOST|SMTP_PORT|SMTP_USER|MAIL_FROM)=' ~/leapashore/deploy/.env` and `grep -c '^SMTP_PASSWORD=.' ~/leapashore/deploy/.env` (1).
4. Back up the database as for a deploy (sign-in mode starts writing accounts and sessions).
5. `... up -d --force-recreate --no-deps api`; the start-up succeeded only if `docker compose logs api` does not contain `AUTH_ENABLED=true in production needs a real mail backend`. The owner signs in on the site with their own email once and confirms the mail arrives (check the spam folder); a failed send shows in `docker compose logs api` as `login code mail to … failed: <exception class>`.
6. The 90-day clean-up cron (`crontab -e`, server local time): `17 3 * * * cd ~/leapashore/deploy && sudo docker compose -f compose.prod.yaml exec -T api python -m app.cleanup --apply >> ~/cleanup.log 2>&1`. Run it once by hand without `--apply` first to see the report. (Since PR #50 beat runs this clean-up at 03:17 in sign-in mode, so this cron is no longer needed.)
7. Rollback: remove `AUTH_ENABLED=true` from `.env` and recreate the api; that returns to anonymous mode, and the tables can stay.

8. Make the owner an admin (P2 #3): the owner signs in once on the site with their email (the account must exist), then `... exec -T api python -m app.roles grant <the owner's sign-in email>`, and `... exec -T api python -m app.roles list` to confirm. Ask the owner for the email; never write it into the repository. Only then does `https://leapashore.mortyyjt.site/admin` open (verification and the knowledge-gap queue). Revoke: `python -m app.roles revoke <email>`.

Tencent Cloud SES instead of a personal mailbox (the earlier plan): enable SES (the server is in Hong Kong, so `smtp.qcloudmail.com:465`; `gz-smtp.qcloudmail.com` if opened in Guangzhou), add a sender domain such as `mail.mortyyjt.site` and its SPF, DKIM and DMARC records in DNSPod (values from the SES console's verification page), create `noreply@mail.mortyyjt.site` with an SMTP password, then use those values in step 2.

## Deadline reminders

The beat runs `reminders.send_due` every day at 09:07 Beijing time; the worker then mails one email per account with reminders due (rules in `api/app/services/reminders.py`). It needs sign-in mode and the SMTP settings above, plus `PUBLIC_BASE_URL`, which `deploy/compose.prod.yaml` sets for api, worker and beat. Nothing was added to `deploy/.env`.

- Preview what the next run would send, without writing or mailing: `... exec -T worker python -m app.reminders_cli --dry-run`. It prints counts and application ids, no addresses. The command cannot send.
- What was sent: `select send_date, status, attempts, last_error, json_array_length(items) from reminder_emails order by created_at desc limit 20;`. `failed` and `expired` emails release their reminders for the next run; `uncertain` ones never go out again.
- Turn the job off: remove the `send-deadline-reminders` entry from `api/app/worker.py` and redeploy beat, or stop the `beat` service (that also stops re-collection and the embedding backfill).
- Rolling back to an image from before the reminders needs no database change: the migration only adds three tables.

## Installed app and its service worker

The site installs as an app (`web/app/manifest.ts`, icons under `web/public/icons/`). Nothing on the server is configured for it: Next serves `/manifest.webmanifest` and `/sw.js`, and sets `Cache-Control: no-cache, no-store, must-revalidate` on `/sw.js` itself (`web/next.config.ts`), so the Caddyfile is unchanged.

- `/sw.js` keeps no cache. It answers a page navigation that cannot reach the server with a page stored inside the file, and touches nothing else (not `/api`, not scripts or data). A release that changes the file replaces the worker in an open page after its next navigation (2.9 s in the local two-build test).
- After a deploy: `curl -sI https://leapashore.mortyyjt.site/sw.js` shows the no-cache header; `/manifest.webmanifest` answers `application/manifest+json`; each `/icons/*.png` answers `image/png`.
- To retire the worker, ship a `sw.js` whose `activate` handler calls `self.registration.unregister()` and has no `fetch` handler, and remove the registration from `web/components/shell/Install.tsx`. Deleting the file is not a dependable way to remove it from browsers that already registered it.

## An applicant's own model key

From PR #102 (`api/app/agent/model_key.py`). Nothing is configured on the server: the providers and their addresses are a list in the code, and the key comes with each advisor request.

- The key arrives in `Authorization: Bearer`. Caddy writes the headers of a request it could not hand to the API (a 502 while the api restarts) to its error log, and redacts that header by default. Do not add `log_credentials` to the Caddyfile, and do not move the key to a header of its own: Caddy 2.11.4 wrote a custom header in full (docs/measurements.md). A test fails if `log_credentials` appears.
- Do not turn on anything that records request headers or model calls in the api (an access log with headers, `LANGSMITH_TRACING`, `OPENAI_LOG=debug`) without checking it against `api/tests/test_model_key.py` first.
- After a deploy: a signed-out `POST /api/advisor/chat` with `Authorization: Bearer <made-up key>` and `X-Model-Provider: deepseek` answers 401, and `... logs api` and `... logs caddy` do not contain the made-up key.

## Observability

From `openspec/changes/observability` (#110).

- **Run records**: every advisor turn and confirm writes one row to `advisor_runs` (timing, outcome, error code, intent, tokens, estimated cost, tool names and failures, own-key flag, request id). No message text, no subject. The daily clean-up deletes rows older than 180 days. `select outcome, error_code, count(*) from advisor_runs where started_at > now() - interval '1 day' group by 1, 2;`
- **Request ids**: every API response has `X-Request-ID`, and the api's warnings and errors print it in brackets. A run record's `request_id` finds its log lines: `... logs api | grep <id>`.
- **Admin status**: `https://leapashore.mortyyjt.site/admin` shows "运行状况" (`GET /api/admin/status`) to admins only. Grant the owner the role once they have signed in: `... exec -T api python -m app.roles grant <the owner's sign-in email>` (ask for the email; never write it into the repository).
- **Alerts**: set `ALERT_EMAIL=<owner's address>` in `deploy/.env` and recreate api, worker and beat (`... up -d --force-recreate --no-deps api worker beat`). Mailed through the SMTP settings, at most once per kind per hour: `5xx` (10 responses ≥ 500 within 5 minutes, `ALERT_5XX_THRESHOLD`), `model_account` (the provider refused the site's account for money), `reminders` (the reminder run failed, or an email ended `failed` or `uncertain`). Without `ALERT_EMAIL` they are only logged (`alert <kind>:`) and listed on the status page (last 20, in Redis).
- **Langfuse**: put `LANGFUSE_PUBLIC_KEY`, `LANGFUSE_SECRET_KEY` and, for a US project, `LANGFUSE_BASE_URL=https://us.cloud.langfuse.com` in `deploy/.env`, then recreate api. Check without printing: `... exec -T api python -c "from app.telemetry import tracing; print(tracing.enabled())"`. The privacy page reads `GET /api/advisor/status` and says whether it is on. Only turns on the site's model account are traced; no account id, client id or email is sent, and emails and key-shaped strings are masked.
- **Uptime**: `.github/workflows/uptime.yml` checks `/api/health` and `/` every 15 minutes from GitHub and opens one issue labelled `uptime` per outage (GitHub mails the owner), closing it when the site answers. Schedules can run late and pause after 60 days without repository activity.

## Pitfalls on the server

- In a `while read` loop, `docker compose exec -T` needs `< /dev/null`, otherwise exec swallows the loop's input (on 10-30 the school merge first ran only the first group).
- Do not run a temporary script in the api or worker container as `python /tmp/x.py`: the script's folder comes first on the search path and `app` then resolves to the copy installed into site-packages by `pip install .` (on 10-30 this gave `No module named 'app.agent'`). Use `python -c` or `python -m` with working directory `/app`.
- Keep `KNOWLEDGE_GAP_HASH_KEY` in `deploy/.env` unchanged: with a new key, old gap reports can no longer be deleted when their account is deleted, only after 90 days.
