# LeapAshore PRD: multi-device application tool

**Historical scope, 2026-11-19 to 2026-11-21.** This document preserves the reasons for the Web iteration and its numbered requirements. The [current product scope](PRD.md#1-positioning), [account-access specification](../../openspec/changes/account-access/specs/account-auth/spec.md), [native Mac guide](../mac.md) and [release evidence](../../note/handoff.md) supersede the original delivery assumptions.

## 1. Why this iteration

The starting point was an anonymous browser profile and a single materials checkbox per application. This iteration introduced account-backed synchronization, reminders and per-program material checklists.

## 2. Scope

Batch 1 is the base that makes "multi-device tool" true. Batch 2 builds on it.

| # | Item | Batch | Depends on |
| --- | --- | --- | --- |
| 1 | Turn on account sign-in in production (live since 2026-11-19) | 1 | MortyYJT fills the SMTP authorisation code on the server (done) |
| 2 | Installable app (PWA) | 1 | none |
| 3 | Sync conflict handling | 1 | 1 |
| 4 | Deadline reminders by email | 1 | 1 |
| 5 | Bring-your-own model key, with a small free quota | 2 | none |
| 6 | Agent tools for managing applications | 2 | 3 |
| 7 | Material merging | 2 | none for collection; 6 for the agent entry |
| 8 | Front-end work needed by items 1–7 | both | each item |

Batch 1 originally targeted 2026-11-21. Dated results are in [measurements](../measurements.md).

## 3. Requirements

### 3.1 Sign-in in production
- This iteration used email codes. Current registration, password access, code sign-in and recovery are specified in [F8.1–F8.7](PRD.md#68-accounts-and-sign-in).
- First sign-in merges the browser's anonymous data into the account without overwriting account data.
- Check after enabling: sign in on two devices and see the same applications; `/api/auth/me` reports the account; anonymous use still works where the existing PRD allows it.

### 3.2 Installable app
- Web app manifest, icons, standalone window, light and dark theme colours.
- An unobtrusive "install" hint on supported browsers; instructions for iOS (add to home screen).
- No offline mode in this iteration. Opening without a network shows a clear message.

### 3.3 Sync conflict handling
- Every applicant-editable record carries a version. An update states the version it was based on.
- A stale update is refused with the current server state. The client shows what changed and lets the applicant keep theirs or take the server's. Nothing is lost silently.
- Creating a record is idempotent: a retried request does not create a duplicate.
- Tests cover two concurrent updates to the same record and a retried create.

### 3.4 Deadline reminders by email
- Signed-in applicants only, sent to the sign-in email. On by default at 14, 7, 3 and 1 days before a deadline; each applicant can change the lead times or turn reminders off. Every email has a one-click unsubscribe link.
- A daily scheduled job finds due reminders. Each reminder is sent at most once per application, deadline date and lead time; a changed deadline re-arms it. Failed sends retry with backoff and are recorded.
- Closed, submitted or withdrawn applications and unknown deadlines get no reminder.
- Deadlines are stored as dates without a time zone. The email states the date as collected and tells the applicant to check the official page for the exact time and zone. Lead times are counted in Beijing time.
- Daily cap on emails per account.

### 3.5 Model key
- The advisor works out of the box on the owner's key with the existing limits and quotas, so anyone can try it.
- An applicant can enter their own key in settings. It is kept only in that browser, sent over HTTPS with each advisor request, used in memory for that request, and never written to the database or logs. A test asserts that the key does not appear in logs. The privacy page states this.
- Requests with a user key skip the daily token quotas but keep the rate windows.
- Allowed providers are a fixed list (starting with DeepSeek); no arbitrary base URL.
- Query embeddings stay on the owner's key.

### 3.6 Agent tools for managing applications
- The advisor can read the applicant's applications with rounds, deadlines and status, and can propose: add an application, set a round or deadline, change status, tick a material.
- Every write is proposed first and executed only after the applicant confirms (existing confirm-before-write flow, executed once under retries and concurrency).
- A labelled evaluation set measures whether the agent picks the right tool and arguments. Numbers are measured, not preset.

### 3.7 Material merging
- Collection extracts, per program, the application materials the official page asks for: type, count, notes, verbatim quote and source. Quotes are verified against the page snapshot as other fields are. Unknown stays unknown; nothing is invented.
- Material types are normalised to a fixed list (CV, personal statement, recommendation letters, transcripts, language score, test scores, portfolio, writing sample, other).
- For one applicant, the tool shows across all their applications which materials are shared and which are specific to one program (different count, a program-specific prompt, an extra item), each with its source link.
- The single "materials ready" checkbox becomes a per-material checklist. Ticks are still the applicant's own check, not an automated review.
- Manual applications without catalogue data keep a free-form checklist.
- The original plan called for labelled precision and recall as well as a faithfulness check on the new fields.
- The [11-program pilot](../measurements.md#first-material-extraction-the-11-demo-programs-pr-105) and [30-page random sample](../measurements.md#random-sample-extraction-30-programs-and-one-entry-from-a-linked-page-pr-107) used model-written labels. They measured text on selected pages only. The summary judge did not check these material fields.

### 3.8 Front end
- Only the screens the items above need: sign-in entry and return, install hint, conflict notice, reminder settings, key settings, material checklist and merged view.
- Problems found during the browser walkthrough are fixed. No new visual polish in this iteration.

## 4. November non-goals
- The native Mac client shipped in a later iteration. This plan also excluded a native mobile app, offline editing and browser push notifications.
- Payments or paid plans.
- Automated submission, automatic multi-round scheduling, automated document review.
- Cache or message-queue additions that current traffic does not need.

## 5. Decisions taken with MortyYJT (2026-11-19)
- Keep web + server; multi-device sync is what justifies the server.
- Reminders go by email first.
- Both key modes: owner's key for trying it, user's own key as an option.
- Applications start by 2026-11-21 at the latest and do not wait for batch 2.

## 6. Follow-up

See the [current work list](../../TASKS.md) for unresolved checks.

## 7. Risks considered in November
- Batch 1 is four deployable changes in under two days under the repository's full workflow. If something slips, the order of sacrifice is: 2 (installable), then 4 (reminders). Sign-in and conflict handling come first.
- The existing task list deferred reminders until the core flow had real use. This iteration brings them forward; the daily cap and unsubscribe link limit the damage of a mistake.
- Extraction quality for materials is unknown until measured. If precision is low the merged view ships only for programs that pass verification.
