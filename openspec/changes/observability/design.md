## Context

The advisor turn runs in `api/app/routers/advisor.py`: `_config` builds the LangGraph config (with
`limits.UsageRecorder` as a LangChain callback that charges tokens), `_stream` turns graph updates into
SSE events, and `_detached` runs the turn in its own task and settles the token reservation when it
ends. Applicants may use their own model key (`app/agent/model_key.py`), held in a context variable and
never in the config or the checkpoint.

## Decisions

- **D1 One recorder, two sinks.** A `RunRecorder` callback (next to `UsageRecorder`) counts model calls
  and token usage (`usage_metadata`, with cache reads) and tool starts and errors. `_stream` tells it the
  intent, refusals (a node update with `refusal`), a pause for a confirm, a stop and the error code it
  sent. `_detached` writes the row after settling, whatever happened; a failure to write is logged and
  never reaches the applicant. Langfuse gets the same turn through its own `CallbackHandler` in the same
  callbacks list.
- **D2 Langfuse only on the owner's account.** An applicant who brings a key chose their provider; their
  turn is recorded locally (no key material, as today's `test_model_key.py` proves for logs) but not sent
  to a third party. The handler is built per turn with `trace_context`-free defaults; session id =
  first 16 hex of sha256(thread id); tags `chat` / `confirm`; environment from `APP_ENV`; release =
  the image's commit when known. `mask` replaces emails and `sk-…`/`Bearer …` strings with `[masked]`.
  `flush()` on shutdown.
- **D3 Cost is an estimate.** DeepSeek prices from `config.py` (`collect_price_*`, the same model and
  the same official page): cache hits, cache misses and output per million tokens. A turn on an
  applicant's key has no cost to the site: `cost_cny` is NULL (unknown stays unknown, not zero).
- **D4 Alerts through Redis.** `app/alerts.py` `alert(kind, summary)` takes a Redis `SET NX EX 3600` per
  kind, then mails `ALERT_EMAIL` with the existing SMTP settings; without `ALERT_EMAIL` or with the log
  mail backend it only logs. 5xx: an ASGI middleware counts responses ≥ 500 in per-minute Redis buckets;
  10 in 5 minutes alerts. Model money: the advisor's `outage == ACCOUNT` on the owner's key. Reminders:
  `reminders.send_due` raising, or emails ending `failed`. Each alert also goes to the log and, for the
  status page, to a capped Redis list (last 20).
- **D5 Request id.** A pure ASGI middleware (streaming-safe) takes a well-formed incoming `X-Request-ID`
  (Caddy can set one later) or makes 16 hex, puts it in a context variable and the response header; a
  logging filter adds it to every record of the api process.
- **D6 Uptime from outside.** A probe inside the server cannot see the server down. GitHub Actions'
  schedule is best-effort (can run late) and is paused after 60 days without repository activity; good
  enough for a personal project, and free.

## Risks

- Langfuse receives conversation text. Mitigated by D2 (owner's account only, no identifiers, masking),
  stated on the privacy page, and off until the key is set.
- Alert mail uses the same QQ mailbox as login codes; a burst is capped at one per kind per hour.
