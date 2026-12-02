## Why

GitHub issue #111. 41 of 9,748 catalogue programs had their application materials read. A random
sample of 30 showed only 12 program pages list any document; the rest point to a linked page, a PDF
or the portal. MortyYJT decided on 2026-12-02 to read the popular majors (computing and data,
business and finance, electrical and electronic engineering) of the schools ranked in the QS top 200:
2,113 programs at 143 schools, 19 of them read already.

## What Changes

- **PDF answers become text snapshots**: `app.collect.snapshot` reads a PDF body (by its header or its
  first bytes) with `pypdf` and stores its lines as the page; an unreadable PDF is an empty body.
- **`material_extract links <program>`**: the links on a program's stored page that look like they lead
  to its documents (document, supporting documents, how to apply, checklist, a `.pdf`), each once,
  without fragments. The reader fetches one with the snapshot tool, as rule 6 of the brief allows.
- **`material_extract targets --hot [--qs-max 200]`**: the popular-major programs of top schools.
- **"Read only partly"**: `accept --unread "<what was not read>"` keeps that sentence in the block; the
  importer writes it to a new nullable column `programs.materials_unread` (Alembic, add-only); the
  program API, the application records and the advisor's application tool pass it on, and the page
  says the list may be incomplete. NULL means read whole, or not read at all (`materials_snapshot_sha256`
  tells those apart).
- **Runs**: Claude subagents read the 2,094 programs left in batches of about 30, under the brief's
  conventions; each batch is reviewed and committed, then imported in production.

## Non-goals

- No model call inside the service, no automatic extraction in the production queue.
- Programs outside the popular majors or below rank 200 are not read in this change.
