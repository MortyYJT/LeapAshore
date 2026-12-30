# LeapAshore rules (single source of truth)

## Workflow

- Follow the current task and [ordered work list](TASKS.md). Authorizations in old task snapshots applied to that batch only. Keep reviews, merges, deployments and changes to shared environments within the current authorization.
- For architecture, technology or design choices still open, present the options and record the owner's decision in [the decision log](note/decisions.md). Start an OpenSpec change for large work such as a schema change or new subsystem.
- Use a `claude/<topic>` branch for a PR. Never push to `main`. Use `type(scope): summary` and English bullet points for the commit body.
- For logic, write a failing behavior test before the fix. Use [isolated checks](README.md#checks) and report what ran, failed or was skipped. Run `make verify` before declaring a release ready. Review the diff in a fresh context for correctness and wait for CI before merging.
- A successful main CI run can start [automatic deployment](docs/deploy.md#continuous-deployment). Check the actual service receipts separately.

## Records

- Keep [the handoff](note/handoff.md) short and date its evidence. Tick the specific task completed and link its PR. Keep remaining acceptance items in the corresponding [change](openspec/changes/).
- Record commands, source revision, prerequisites, failures and limitations in [measurements](docs/measurements.md). A design decision alone does not verify implementation, rollout or user acceptance.

## Red lines

- Never commit secrets, `.env` files, the owner's real name or private email, or identifying local
  paths. Identify the owner only as `MortyYJT`.
- Never invent admission requirements, deadlines, thresholds, or sources. Every fact traces to an
  official page, or is marked `待核验`.
- `verified_at` is written by a person, never by a default, an importer, or a job.
- Unknown stays unknown: never an empty string or a zero.
- The advisor must not state a judgement it cannot source.
- Collection obeys robots.txt and per-domain rate limits; a 403 or 429 is recorded, never bypassed.

## Project facts

- LeapAshore (鱼跃彼岸): an application-planning agent for overseas master's programs. Product
  requirements: `docs/product/PRD.md`.
- Next.js + TypeScript in `web/`; FastAPI + SQLAlchemy 2 + Alembic + PostgreSQL 16 in `api/`; the
  LangGraph advisor in `api/app/agent/`; requirement collection in `api/app/collect/`.
- Follow [local setup](README.md#running-locally) for a new checkout. Run `make help` for the available targets.
- The owner's shell exports `NODE_ENV=development` and `NODE_DEBUG`; unset both before building.
- Collected requirements: `api/data/requirements/*.json`. Page snapshots: `api/var/snapshots/` (local,
  not in git); production keeps its own in the worker's `snapshots` volume. The advisor quotes the cited
  pages' text from the `snapshot_chunks` table (no paths stored).
- [Operations](docs/deploy.md) covers deployment and server troubleshooting.
