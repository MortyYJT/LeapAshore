<div align="center">
  <img src="web/public/icons/icon-192.png" width="76" alt="">
  <h1>LeapAshore · 鱼跃彼岸</h1>
  <p><strong>Track your master’s applications on the web and macOS.</strong><br>
  Compare programs, see which deadlines are close and find the documents you can reuse.</p>
  <p>
    <a href="https://leapashore.mortyyjt.site/overview"><strong>Live demo</strong></a> ·
    <a href="#running-locally">Quick start</a> ·
    <a href="docs/mac.md">macOS</a> ·
    <a href="README.zh-CN.md">中文</a>
  </p>
  <a href="https://github.com/MortyYJT/LeapAshore/actions/workflows/ci.yml"><img src="https://github.com/MortyYJT/LeapAshore/actions/workflows/ci.yml/badge.svg?branch=main" alt="CI on main"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-28775b" alt="MIT license"></a>
</div>

<a href="https://leapashore.mortyyjt.site/overview">
  <picture>
    <source media="(max-width: 600px) and (prefers-color-scheme: dark)" srcset="docs/images/home-mobile-dark.png">
    <source media="(max-width: 600px)" srcset="docs/images/home-mobile.png">
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/home-dark.png">
    <img src="docs/images/home.png" width="100%" alt="Application deadlines, with a dotted line for Edinburgh’s unconfirmed date and a countdown for Glasgow.">
  </picture>
</a>

The interface is in Chinese. [Browse schools](https://leapashore.mortyyjt.site/schools) or explore the sample applications without an account. Sign in to save your own list and ask the advisor questions.

## A tour of the workspace

**Start with a shortlist.** Search by university or program and compare the published requirements with your background. Choose one round per application or add a program by hand. Each deadline keeps its source, and changing the round, date or source prompts a fresh check.

**Check a date without leaving the timeline.** In the [overview](https://leapashore.mortyyjt.site/overview), select **让顾问去查** beside a missing deadline. LeapAshore drafts a question about that program. You can edit it before sending. When the advisor finds evidence, follow the citation back to the university page.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/advisor-dark.png">
  <img src="docs/images/advisor.png" width="100%" alt="The advisor beside the timeline, with an unsent question about the University of Edinburgh Computer Science MSc deadline.">
</picture>

**Prepare shared documents once.** In the [materials view](https://leapashore.mortyyjt.site/materials), four programs share a transcript and a language score. Follow each colored line to see where the requirements diverge. Each application has its own checklist, so ticking a document for one school leaves the others unchanged.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/materials-dark.png">
  <img src="docs/images/materials.png" width="100%" alt="Four program lines meet at the transcript and language score, then branch into different CV, reference and personal statement requirements.">
</picture>

<details>
<summary><strong>See the preparation roadmap and mobile view</strong></summary>

The [roadmap](https://leapashore.mortyyjt.site/roadmap) puts suggested preparation tasks and application deadlines on the same calendar. On a phone, each application gets a separate row.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/roadmap-dark.png">
  <img src="docs/images/roadmap.png" width="100%" alt="A stepped preparation plan above the separate application deadlines.">
</picture>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/home-mobile-dark.png">
  <img src="docs/images/home-mobile.png" width="320" alt="Mobile overview with a countdown, status and material progress for each application.">
</picture>

</details>

Screenshots show the signed-out web demo on January 2, 2027. The programs come from the catalogue. Progress and checklist states are examples.

## Running locally

Use **Node.js 24**, **Python 3.12**, [uv](https://docs.astral.sh/uv/), Make and Docker with Compose v2. Start Docker first. The commands below create a development database and load the catalogue. To run tests only, stop after `make install` and jump to [Checks](#checks).

```bash
git clone https://github.com/MortyYJT/LeapAshore.git
cd LeapAshore
unset NODE_ENV NODE_DEBUG
make install
docker compose up -d --wait db redis
make migrate
make seed
(cd api && .venv/bin/python -m app.collect.importer)
make dev
```

Open [localhost:3000](http://localhost:3000). The API runs on port 8000. By default, local sign-in codes go to `api/var/mail.log`.

- **Advisor** — The catalogue and tracker work without a model key. For server-side chat, set `CHAT_API_KEY` in `api/.env` and choose the matching `CHAT_BASE_URL` and `CHAT_MODEL`. Restart the API after changing them.
- **Native macOS app** — With macOS 14 or later and full Xcode installed, run `make mac-build`. It builds `.build/mac/LeapAshore.app` without installing it. The [Mac guide](docs/mac.md) covers model access, MiniSkydive, screen permissions and packaging.
- **Self-hosting** — Follow the [deployment guide](docs/deploy.md) for production configuration, mail, backups and rollbacks.

<details>
<summary>Development services and source snapshots</summary>

PostgreSQL with pgvector uses port 55432 and Redis uses 56379. Run `AUTH_ENABLED=false make dev` for a development profile bound to a browser cookie. The public site uses sign-in. Run `make worker` and `make beat` in separate terminals for background jobs. Run `make help` for all targets.

The repository includes extracted requirements. Full page snapshots are stored separately. If you have an authorized collection in `api/var/snapshots/`, run `(cd api && .venv/bin/python -m app.collect.chunks ingest)` after importing the catalogue. Highlighting needs the matching snapshot version and at least one text chunk.

</details>

## How it works

The [Next.js web app](web/) and [SwiftUI client](macos/LeapAshore/) share a FastAPI service, account and [TypeScript rules](shared/Rules.ts). PostgreSQL stores applications and conversation checkpoints. Redis handles rate limits and the Celery queue for collection and reminders.

| Question | Where to look |
| --- | --- |
| How does a university page become a catalogue entry? | The [collector](api/app/collect/) checks quoted text against a snapshot. The [importer](api/app/collect/importer.py) loads eligible fields into PostgreSQL. |
| What if the advisor cannot find a source? | The [LangGraph workflow](api/app/agent/graph.py) checks [evidence](api/app/agent/evidence.py) before answering requirement questions and records gaps when support is missing. |
| Can the advisor change an application? | [Application tools](api/app/agent/application_tools.py) pause for [confirmation](api/app/agent/confirm.py). A deadline must come from a catalogue row or [a date supplied by the applicant](api/app/agent/stated.py). |
| What survives an interruption? | [Checkpoints](api/app/agent/checkpoint.py) preserve conversation state so a pending decision can resume. Web and Mac share saved records. |

Desktop control is available only on the Mac. The web client shows delegation status and a brief result. Desktop images go directly to the selected vision provider. Hide private content before starting a task.

## Data and coverage

The [school list](web/prototype-fixtures/overseas-institutions.json) contains **287 universities across 29 countries and regions**. The [collection files](api/data/requirements/) contain **9,035 program records from 250 schools**. These counts describe the [repository snapshot](https://github.com/MortyYJT/LeapAshore/tree/6a682825e65f80c99aa867b3cc592f1984f30608). Programs vary in which dates, requirements and documents are available.

A missing item means the requirement is unknown. Machine checks and human verification have separate labels. Check the university page for your intake before applying. A match against published requirements does not predict admission.

<details>
<summary>Sources and attribution</summary>

- The [product requirements](docs/product/PRD.md#1-positioning) describe school selection. QS rankings belong to QS Quacquarelli Symonds and are subject to its republication terms.
- The [Australian catalogue](web/prototype-fixtures/cricos-au-masters.json) contains 2,920 master’s courses from the Australian Government’s [CRICOS dataset](https://data.gov.au/data/dataset/cricos), licensed under [CC BY 2.5 AU](https://creativecommons.org/licenses/by/2.5/au/). Counts across collections may overlap.
- The [Chinese institution list](web/prototype-fixtures/cn-institutions.json) contains 3,167 institutions from the Ministry of Education list dated June 20, 2025.
- University quotations and logos belong to their respective owners. The site footer credits Wikimedia Commons logos for Oxford, Queen’s University Belfast and UNIST under CC BY-SA.

</details>

## Checks

Use a Git checkout and a local Docker context with access to `pgvector/pgvector:pg16` and `redis:7-alpine`. The test runners start temporary services with isolated storage, test accounts and log-only mail. They do not need `make dev`. Stop if isolation cannot be verified.

```bash
make test
(cd web && npx playwright install chromium)
make browser-test
```

| Command | Scope |
| --- | --- |
| `make api-test` | Backend tests with temporary PostgreSQL and Redis |
| `make test` | Backend, Web types and rules, dates, roadmap and deployment simulations |
| `make browser-test` | Focused Chromium checks for account, shortlist, application and source review flows |
| `make screenshots` | Full walkthrough with screenshots saved under the ignored `docs/screenshots/` directory |
| `make verify` | Test suite, production Web build and full walkthrough |
| [`make mac-test`](docs/mac.md#build-and-install) | Native window and API checks in a logged-in Mac session |

The browser walkthrough uses a synthetic source to test quote highlighting. See the [measurement log](docs/measurements.md) for coverage, skipped cases and known limits.

## Evaluation

[Held-out results](docs/measurements.md#held-out-evaluations-2026-12-05) cover retrieval, tool selection and memory. To replay a recorded tool-choice run without an API key, run this from the repository root.

```bash
(cd api && .venv/bin/python -m evals.run_tools --replay evals/results/tools-2026-11-21-after-prompt-fix.json)
```

<details>
<summary>More evaluation commands</summary>

Run these from `api/` with the virtual environment active. Standalone retrieval and load tests require a disposable seeded database or Redis instance. Live model calls can incur charges. Keep tuning and held-out cases separate.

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

</details>

## Contributing

Read the [development conventions](AGENTS.md) and [behavior specifications](openspec/specs/). For a bug report, include the client, steps and expected behavior. Use sample data and remove personal details from screenshots. For a fix, include a regression test and run the relevant [checks](#checks) before opening a pull request.

[Product requirements](docs/product/PRD.md) · [Engineering decisions](note/decisions.md) · [Open tasks](TASKS.md) · [CI workflow](.github/workflows/ci.yml)

## License

The code is available under the [MIT License](LICENSE). See [Data and coverage](#data-and-coverage) for third-party data and attribution.
