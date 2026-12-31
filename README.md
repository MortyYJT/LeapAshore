# LeapAshore

**A personal workspace for tracking master's applications from shortlist to submission.**

[![CI](https://github.com/MortyYJT/LeapAshore/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/MortyYJT/LeapAshore/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
[![Live site](https://img.shields.io/badge/live-leapashore.mortyyjt.site-2f6f4f.svg)](https://leapashore.mortyyjt.site)

![Deadline overview: each application is a coloured line from today to its deadline, with a dashed line for a date still to confirm (signed-out demo)](docs/images/home.png)

[Open LeapAshore](https://leapashore.mortyyjt.site) in Chinese. Both clients open on the advisor. The image above shows the separate deadline overview.

Browse schools or try the read-only examples without signing in. To save an application, register with an email verification code and a password. Returning applicants can use a password or a sign-in code. Older accounts without passwords can request a reset code to set one.

## Native macOS app

On macOS 14 or later, the small pointer beside the account menu opens a blank MiniSkydive task.
The top-center bar listens for speech and replies in text. Press ⌘D to type. The [Mac guide](docs/mac.md)
covers model selection, permissions, limits, installation and verification.

## Contents

- [What it does](#what-it-does)
- [How it works](#how-it-works)
- [Engineering highlights](#engineering-highlights)
- [Data and coverage](#data-and-coverage)
- [Tech stack](#tech-stack)
- [Running locally](#running-locally)
- [Checks](#checks)
- [Evaluation](#evaluation)
- [Status and limitations](#status-and-limitations)
- [Repository layout](#repository-layout)
- [Documentation](#documentation)
- [License](#license)

## What it does

- **Advisor.** Ask about the catalogue or cited school pages. The advisor can update a profile. It asks for confirmation before changing a portfolio or application record.
- **Schools and portfolio.** Search taught master's programs, compare published requirements with your background and save a shortlist. Tiers indicate which requirements are met. Admission odds are unknown.
- **Applications and deadlines.** Add a saved or manual application, choose a round, record the date and source, and track the status. A changed round, date or source needs a fresh check. Overview shows the full timeline. Email reminders default to 14, 7, 3 and 1 days in advance and can be changed or disabled.
- **Roadmap and materials.** Track preparation tasks, compare shared requirements and tick each application's own checklist. A page that lists no documents leaves the actual requirements unknown. Uploaded versions and reviews stay in the document library.
- **Accounts and devices.** Web and Mac share an account. When two devices edit the same version, the second sees the stored record and can reconcile it. The installed Web app requires a connection.

### See the workspace

Taken on 2026-11-23 from the live site while signed out, after the palette change (#122). A signed-out visitor sees a labelled demo: the programs, deadlines and material requirements come from the school library as served; the statuses and ticks are examples.

| Advisor dock | Application roadmap |
| --- | --- |
| ![The advisor dock beside the overview, with a question about a deadline placed in its input; asking needs sign-in](docs/images/advisor.png) | ![Application roadmap: preparation phases as one stepped line with a station per task, and each application's line to its deadline](docs/images/roadmap.png) |

![Materials line map: four programs share the transcript and the language score as interchanges; each line's other materials are its own stations](docs/images/materials.png)

<details>
<summary>On a phone</summary>

<img src="docs/images/home-mobile.png" width="390" alt="The deadline overview on a phone, one application per row with its line to the deadline">

</details>

## How it works

```mermaid
flowchart LR
    B[Browser] --> C[Caddy<br/>automatic HTTPS]
    C -->|/api/*| A[FastAPI]
    C -->|everything else| W[Next.js 16]
    A --> G[LangGraph advisor]
    G -->|OpenAI-compatible API| L[(Chat model)]
    A --> P[(PostgreSQL 16<br/>+ pgvector)]
    G --> P
    A -->|rate limits, token quotas| R[(Redis)]
    BT[Celery beat] -->|daily re-collection, daily reminder run| R
    R -->|broker| WK[Celery worker]
    WK -->|robots.txt, per-host rate limit| U[Official university pages]
    WK --> S[(Page snapshots)]
    WK -->|queue state, snapshot chunks| P
    A -->|sign-in codes| ML[SMTP mailbox]
    WK -->|deadline reminders| ML
```

- **One origin.** Caddy sends `/api/*` to FastAPI and everything else to Next.js, so the session cookie is same-origin and needs no CORS. Advisor replies stream over server-sent events and Caddy flushes them immediately.
- **Production services.** Production runs PostgreSQL, Redis, the API, the Celery worker and beat, Next.js and Caddy from [deploy/compose.prod.yaml](deploy/compose.prod.yaml).
- **The catalogue is written only by the importer.** Collection writes JSON files per school ([api/data/requirements/](api/data/requirements/)); the importer loads a value only if its quote passed the snapshot check and the model judge did not find its summary unfaithful.

### The advisor agent

```mermaid
flowchart TD
    S([user message]) --> I[classify_intent]
    I -->|requirement question| R[retrieve_requirements]
    I -->|tuition, references, interviews| RP[retrieve_passages]
    I -->|planning, profile, application records, general| M
    R --> E{evidence gate}
    E -->|strong| M[main_agent<br/>ReAct]
    E -->|weak| X[refuse with counts,<br/>log a knowledge gap]
    RP --> E2{evidence gate}
    E2 -->|strong| AP[answer from snapshots,<br/>check every quote]
    E2 -->|weak| X
    M -->|tool call, under the step cap| T[tools]
    T --> M
    T -.->|portfolio or application change| H{{interrupt:<br/>applicant confirms}}
    M -->|no tool call or cap reached| D([end])
    AP --> D
    X --> D
```

Code: [api/app/agent/](api/app/agent/). Design choices:

| Decision | Why |
| --- | --- |
| **Route by the state a message wants to change** | An application changes in five ways (plan which programs to apply to, verify a requirement, add background, operate on application records, general questions), so routing on the state touched is exhaustive and explainable |
| **Evidence gate before generation** | A requirement answer needs a recognised school, a program that states a requirement, an https source with a title, and a matching subject when one is named. Otherwise the agent refuses, says what the library does hold, and records a knowledge gap. Every cited source is linked so the applicant can check the official page |
| **Two write levels** | Profile updates are idempotent and run at once. Changes to the portfolio or to an application record (adding one by hand, its round and deadline, its status, a material tick or note) can overwrite the applicant's choices, so those tools call `interrupt()` and write only after a confirm click resumes the graph |
| **Deadlines the model cannot supply** | For a deadline the model passes either the id of a catalogue row, from which the server reads the date, round and source, or a date that the server accepts only if it finds the same date in the applicant's own messages. A date the advisor writes is stored as not yet checked, and the advisor cannot mark it checked |
| **Step cap** | One step is one model call: countable and explainable. A token cap that misfires cuts the chain after the model has already decided to call a tool |
| **Identity from the run config, never from the model** | Tools read the applicant's id from the config, so no prompt can make the agent read or write another applicant's rows |
| **Model failures end the turn cleanly** | When the provider refuses a call (out of credit, rate-limited, unreachable), the advisor says it is temporarily unavailable, keeps any change already confirmed, and records nothing as a knowledge gap |

## Engineering highlights

The [measurement log](docs/measurements.md) preserves the original commands, samples and limitations. Compare ratings only within the same evaluation.

- [Held-out advisor evaluations](docs/measurements.md#held-out-evaluations-2026-12-05) cover retrieval, tool selection and memory. The [earlier tool-choice rerun](docs/measurements.md#tool-choice-evaluation-two-live-runs-and-the-prompt-change-between-them-pr-106) reused the cases that informed a prompt change.
- [Conversation recovery](docs/measurements.md#conversation-persistence-pr-56) exercises crashes and concurrent confirmations. [Source verification](docs/measurements.md#manual-verification-entry-pr-69) checks who can mark an official source as verified.
- [Snapshot answers](docs/measurements.md#snapshot-rag-pr-60) check quotes and numbers against stored text. [Summary evaluation](docs/measurements.md#summary-faithfulness-evaluation-second-set-pr-83) records both missed errors and false alarms. These checks have different scopes.

## Data and coverage

These counts describe the committed fixtures and collection at [8edde3a](https://github.com/MortyYJT/LeapAshore/commit/8edde3a8749094fdd57ab226812325ce48a54347). For historical database counts see [the dated import record](docs/product/PRD.md#8-data-sources). Collection files, imported rows and documents available to the advisor have different coverage.

| Source | Scope |
| --- | --- |
| [School list](web/prototype-fixtures/overseas-institutions.json) | 287 schools in 29 countries and regions, selected using [QS 2027 and regional coverage](docs/product/PRD.md#1-positioning) |
| [CRICOS](https://data.gov.au/data/dataset/cricos), Australian Government Department of Education | 2,920 Australian master's programs under [CC BY 2.5 AU](https://creativecommons.org/licenses/by/2.5/au/) |
| [Requirements collected from school sites](api/data/requirements/) | 9,035 programs at 250 schools. Of 41 programs with a material reading, 20 have at least one entry. The [random sample](docs/measurements.md#random-sample-extraction-30-programs-and-one-entry-from-a-linked-page-pr-107) measured text on selected pages only. |
| [Chinese undergraduate institutions](web/prototype-fixtures/cn-institutions.json) | 3,167 institutions from the Ministry of Education list of 2025-06-20 |

### Reading source status

1. Every requirement carries a verification state: unverified, machine-checked, or verified by a person.
2. `verified_at` is written only by a person's confirmation, never by a default, an importer or a job.
3. Unknown stays unknown: never an empty string, never a zero.
4. Suggested dates are labelled as suggestions; an official deadline without a source is shown as not collected, and a past one as closed.
5. Tiers describe how far a background meets the published requirements, not admission odds.

Licences and attribution: CRICOS data is used under CC BY 2.5 AU. QS rankings belong to QS Quacquarelli Symonds, and QS's terms restrict republication. Requirement quotes belong to the schools that published them; the site shows them as excerpts with links and asks applicants to check the official page. School logos belong to their schools and are shown for identification only; the logos taken from Wikimedia Commons under CC BY-SA (Oxford, Queen's University Belfast, UNIST) are credited in the site footer.

## Tech stack

| Layer | Choice |
| --- | --- |
| Frontend | Next.js 16 (App Router), React 19, TypeScript, Tailwind CSS 4 |
| Backend | FastAPI, SQLAlchemy 2, Alembic, Python 3.12 |
| Database | PostgreSQL 16 with pgvector (`pgvector/pgvector:pg16`), PostgreSQL full-text search |
| Agent | LangGraph 1.2 with `langgraph-checkpoint-postgres`, `langchain-openai`, any OpenAI-compatible chat model |
| Embeddings (optional) | `BAAI/bge-m3` through SiliconFlow, fused with full text by Reciprocal Rank Fusion; off until a key is configured |
| Queue and limits | Celery and Redis 7 (worker, beat, Lua rate-limit scripts) |
| Testing | pytest against real PostgreSQL and Redis, Node's test runner, a Playwright browser walkthrough |
| Deploy | Docker Compose, Caddy 2 |

## Running locally

Use a Git checkout with Docker Compose, Python 3.12 and Node.js 24. Install dependencies first. If your shell overrides `NODE_ENV` or `NODE_DEBUG`, unset them before building.

```bash
python3.12 -m venv api/.venv
api/.venv/bin/pip install -e "api[test]"
(cd web && npm ci)
```

### Development data

The following commands create or update your development services and data. Skip this block when you only need [checks](#checks).

```bash
make db-up                                   # PostgreSQL (pgvector) on :55432, Redis on :56379
make migrate                                 # Alembic migrations
make seed                                    # seed the catalogue
(cd api && .venv/bin/python -m app.collect.importer)   # import the committed requirement files
make dev                                     # API on :8000, web on :3000
```

`make dev` starts the API in sign-in mode; sign-in codes are written to `api/var/mail.log` instead of being mailed. Run `AUTH_ENABLED=false make dev` for anonymous mode, which ties the profile to a browser cookie; production runs in sign-in mode. To enable the advisor, set `CHAT_API_KEY` (and optionally `CHAT_BASE_URL`, `CHAT_MODEL`) in `api/.env`; without a key the rest of the app works and the advisor says it is not configured. `make help` lists the other targets, including `make worker` and `make beat` for the collection queue.

A catalogue import does not include the source text for quote highlighting. For local work with an existing authorized snapshot collection under `api/var/snapshots/`, use `(cd api && .venv/bin/python -m app.collect.chunks ingest)` after import. A source requires the matching snapshot version and at least one text chunk. This optional development step writes to the configured database. See [deployment and imports](docs/deploy.md) for server operations.

## Checks

Use a local Docker context with access to `pgvector/pgvector:pg16` and `redis:7-alpine`. The test targets start their own services and use temporary storage and log-only mail. No `make dev` is required. Never point the suite at a developer or production database, Redis instance, document store or running API. Treat a missing isolation check as a stop condition. Use a checkout containing the Git file list. Some repository checks inspect tracked sources. The only read of local collection snapshots is the optional, read-only comparison in `test_collect.py`. Browser fixtures use a temporary snapshot directory.

| Command from the repository root | Scope |
| --- | --- |
| `make api-test` | Backend tests with temporary PostgreSQL and Redis. Direct API pytest runs request their own services and abort if isolation fails. |
| `make test` | Date and roadmap checks, backend tests, Web type checking and tests, deployment script simulations. |
| `make browser-test` | Focused Chromium checks for login, profile data, portfolio names, application changes and source verification. |
| `make screenshots` | Full browser walkthrough. Keeps the screenshots in the ignored `docs/screenshots/` directory. |
| `make verify` | Web build, `make test` and the full walkthrough, without retaining screenshots. |
| [`make mac-test`](docs/mac.md#build-and-install) | Separate window and temporary API checks in a logged-in Mac session. This command does not install the client. |

Install Chromium with `(cd web && npx playwright install chromium)` before browser checks. These use the committed catalogue and a synthetic verification sample in a temporary database. No private school snapshots are needed. The sample checks the quote display and verification workflow. It cannot establish the coverage or quality of the full collection. Use the Make targets because direct walkthrough invocation is rejected.

For an isolation regression, seed an independent disposable database with a document, version, review, comment and custom standard. Confirm a misdirected test cannot clear it. Compare the IDs, counts and contents before and after a normal run and an interrupted run. Keep the original data outside the test target.

[Offline CI](.github/workflows/ci.yml) checks pull requests into `main` and pushes to `main`. When every change is a [recognized Markdown document](.github/ci_scope.py) in the root, `docs/`, `note/` or `openspec/`, only `git diff --check` runs. GitHub marks the five build and test jobs as skipped. Code changes, uncertain comparisons and previously untested code on `main` trigger the full suite.

The full suite covers dates, roadmap rules, Web, focused browser flows, API, advisor fixtures, deployment scripts and native builds with selected Swift checks. [Deployment](.github/workflows/deploy.yml) compares the API and Web directories with their deployed revisions after a successful main push. A rollout, the full browser walkthrough, live model calls, Mac window checks and installation each need separate evidence.

## Evaluation

For the [evaluation tools](api/evals/), change to `api/` and activate its virtual environment. The replay commands score saved records. Standalone retrieval and load tools do not start the test sandbox. Use a disposable, seeded catalogue for retrieval and a disposable Redis instance for load tests. Live model calls can incur charges.

| Command | What it measures | Calls a model |
| --- | --- | --- |
| `python -m evals.run_advisor --split tune --retrieval fts --check` | Retrieval and evidence gate on graded labels: nDCG@4, MRR, Recall@4, Precision@4, false pass and false block rates, latency, rows read, per question type | No |
| `python -m evals.run_advisor --split heldout --retrieval fts --details` | The same on the held-out split (run once per ranking, never tuned on); `--compare A B` counts per-question wins between two runs | No |
| `python -m evals.run_advisor --split tune --intent` | Adds intent-router accuracy | Yes |
| `python -m evals.run_passages --replay evals/results/passages-2026-10-30.json` | Snapshot answers: quote check, refusals, gold page and sentence retrieval, from a recorded run (`--live` reruns it) | No |
| `python -m evals.faithfulness --replay evals/results/faithfulness-2026-10-31.json` | The summary judge against labelled fields and sentences (`--live` reruns it) | No |
| `python -m evals.run_tools --replay evals/results/tools-2026-11-21-after-prompt-fix.json` | Whether the advisor picks the right tool and raises a confirm card only when it should, from a recorded run (`--live` reruns it and requires `--budget-cny`) | No |
| `python -m evals.materials --replay evals/results/materials-sample-2026-11-21.json` | Extracted material requirements against labels for a random sample of program pages, from a recorded score | No |
| `python -m evals.load_advisor_limits --mode check` | Rate-limit check latency and admission under concurrency (needs Redis) | No |

## Status and limitations

- One application tracks one chosen round. Enter additional rounds manually. The workspace does not schedule multiple rounds, submit applications or decide whether an uploaded document meets a school's requirements.
- A personal date check does not verify the catalogue. Missing materials can indicate unread pages, blocked collection, requirements on linked pages or an incomplete extraction. Always review the source for the intended intake.
- Reminders are limited to one message per account per day with a two-day catch-up window. Tests with local mail logs do not establish real delivery.
- Advisor availability depends on the selected provider. Some published evaluations use model-written labels without human review. Check each record for the actual sample, exclusions and failure cases.
- Only the native Mac can start a MiniSkydive task. The Web shows read-only receipts. The model sees the visible desktop. On request, the Mac can open a new browser tab, move the pointer, fill ordinary text fields and save a draft. A site may save changes as you type.

## Repository layout

```text
api/                     FastAPI service, Alembic migrations, tests
  app/agent/             LangGraph advisor: intent, evidence gate, tools, snapshot answers
  app/collect/           collection: snapshots, extraction, summary judge, Celery queue, importer
  data/requirements/     collected requirements, one JSON file per school
  evals/                 evaluation sets, runners and recorded results
web/                     Next.js app
  app/                   pages: advisor home, overview, applications, materials, roadmap, schools, programs, tiers, portfolio, advisor, me, privacy, reminders, admin
  prototype-fixtures/    school list, CRICOS courses, Chinese institutions
macos/LeapAshore/        SwiftUI client, native tests and packaging tools
shared/                  TypeScript entry point for the business rules shared with web/lib
deploy/                  production compose file, Caddyfile, environment template
docs/                    deploy guide, measurements, product requirements, images
openspec/specs/          behaviour specifications
scripts/                 browser walkthrough and repository guards
```

## Documentation

- [Product requirements](docs/product/PRD.md)
- [Release evidence and remaining checks](note/handoff.md)
- [Work list](TASKS.md) and [measurement records](docs/measurements.md)
- [Deploy and operations guide](docs/deploy.md)
- [Behaviour specifications](openspec/specs/) (OpenSpec)
- [Backend design notes](note/design/) (in Chinese)

## License

The code is released under the [MIT License](LICENSE), © 2026 MortyYJT. Collected data keeps its sources' terms; see [Data and coverage](#data-and-coverage).
