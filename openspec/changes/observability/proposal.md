## Why

GitHub issue #110 and TASKS.md "可观测性". The only way to see how the advisor behaves in production is
the container logs, and nobody is told when something breaks: the model account ran out of money once
and every advisor call returned 402 until someone happened to look (TASKS.md, P1 summary faithfulness).
MortyYJT decided on 2026-12-02 to use Langfuse Cloud for the advisor's model calls (the key comes later;
until then it is off) and to build #110's run records, an admin status page and alert emails on the
server itself.

## What Changes

- **Langfuse tracing (off without keys)**: with `LANGFUSE_PUBLIC_KEY` and `LANGFUSE_SECRET_KEY` set, every
  advisor turn on the owner's model account sends its model calls, tool calls and retrieval steps to
  Langfuse through LangChain's callback. No account id, client id or email is sent; the session is a
  hash of the conversation. Email addresses and anything shaped like an API key are masked out of every
  payload. Turns on an applicant's own key are never traced.
- **Run records** (Alembic, add-only): table `advisor_runs`, one row per turn or confirm: start, latency,
  kind, outcome (`ok`, `error`, `refused`, `stopped`, `paused`), error code, intent, model calls, input
  and output tokens, estimated cost in CNY (empty on an applicant's own key), tool names, tool failures,
  whether it ran on the applicant's key, the request id. **No message content, no subject id.** Rows are
  deleted after 180 days by the daily clean-up.
- **Request ids**: every API response carries `X-Request-ID`; log lines carry it, so a run record, an
  error and its traceback can be matched.
- **Admin "运行状况"** (`GET /api/admin/status`, a section on `/admin`): accounts, clients seen in 7 days,
  advisor turns (24 h, 7 days, by outcome), p50/p95 latency, cost per day for 14 days, tool failure rate,
  reminder emails by status, collection queue by state, recent alerts.
- **Alert emails to the owner** (`ALERT_EMAIL` in `deploy/.env`, never in the repository): a burst of 5xx
  responses, a failed reminder run or failed reminder emails, the model account refusing for money
  (402 / insufficient quota). At most one email per kind per hour.
- **Uptime probe**: a scheduled GitHub Actions workflow checks the site every 15 minutes and opens an
  issue (which GitHub emails to the owner) when it is down twice in a row, closing it when it is back.
- **Privacy page**: says what the run records hold, and, when Langfuse is on, that advisor conversations
  on the site's model account are sent to Langfuse to find faults.

## Non-goals

- No Prometheus, Grafana or log shipping: one small server, one account so far (#110).
- No content in local records; Langfuse is the only place conversation text goes, and only when keyed.
