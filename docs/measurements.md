# Measurements and notes per task

Use the [current checks](../README.md#checks) to reproduce a result. These dated records preserve observations and commands for their original revisions, including obsolete launch instructions. See [tasks](../TASKS.md), [operations](deploy.md) and [decisions](../note/decisions.md). Historical deploy details are in `git show 1c07449:TASKS.md` and `git show 411cc5e:note/handoff.md`. Dates without a year refer to 2026.

## Isolated product verification (PR #140)

Local checks on 2026-12-30 and 2026-12-31 used the [documented setup](../README.md#checks) on Apple Silicon with Python 3.12, Docker and Chromium.

- On [b8fd980](https://github.com/MortyYJT/LeapAshore/commit/b8fd980e59b0bd7233a2876198c1681b46be031e), `make verify` passed 1,498 API, 502 Web and 62 deployment simulation tests, then 433 browser assertions. The 83 checks in `make browser-test` overlap the full walkthrough. Local public snapshots were available for the read-only catalogue comparison. The source review used a synthetic quote and checked its highlight. Neither result estimates extraction accuracy.
- In a separate disposable database, we seeded one client, document, version, review and finding, plus 11 criteria including a custom one. We gave the test launchers its connection settings and compared all six tables by ID, counts and full contents, both Redis stores and document, snapshot and mail files. Normal runs, killing pytest and terminating a browser build left these unchanged. Checks for substituted endpoints also rejected them. We did not inspect live user data.
- A fixed, wrong course name failed the rendered check. A whitespace-only roadmap edit still passed. Browser regressions first reproduced an ignored retry on a local profile conflict and four stale sidebar entries after a switch to an account with one application. They now check retry, the sidebar before refresh, and application changes read back from the API.
- The first native run after the sidebar fix identified its working tree as `789a606847cc-dirty`. `make mac-test` passed 68 window checks and eight tests with a disposable API or offline inputs. At `b8fd980`, `make mac-build` produced a signed package with the expected revision and no test entry. The [public read](mac.md#build-and-install), skipped offline, passed separately and anonymously against the then-live production API before #140. Installation, real email delivery and deployment require separate evidence.

### Historical definitions

- **"States a requirement"** (「有要求」): `has_requirement_data()` in `api/app/models/program.py`; the front end uses the same rule, `statesARequirement` in `web/lib/catalog.ts`. Defined in [Unify the requirement count](#unify-the-requirement-count-and-check-production-pr-46) and extended in [Deadlines and academic requirements](#deadlines-and-academic-requirements-pr-48).
- **Count SQL** (from PR #48 on): `select count(*) from programs p where p.english_requirement is not null or p.minimum_mark is not null or p.non_211_minimum_mark is not null or p.academic_requirement is not null or exists(select 1 from program_prerequisites x where x.program_id=p.id) or exists(select 1 from program_deadlines d where d.program_id=p.id)`; past deadlines: `select count(*) from program_deadlines where deadline < (now() at time zone 'Asia/Shanghai')::date`.
- Historical 28/30 walkthroughs hit a stale development server. The same revision passed against a fresh build. Current checks always start their own API and Web build.
- **Costs** are upper bounds at DeepSeek's list prices checked on 10-30, not billed amounts.

## P0

### Fix the personal site mortyyjt.site (PR #28)

On 10-30, a deploy from `main` had dropped the unmerged Caddy configuration. TLS failed on the root and `www` domains while LeapAshore still returned 200. After the Caddy-only redeploy the root, LeapAshore, `/projects` and health returned 200, `www` redirected to the root (301) and an unknown path gave 404. No full verification run.

[Full record](https://github.com/MortyYJT/LeapAshore/blob/8edde3a8749094fdd57ab226812325ce48a54347/docs/measurements.md#L14-L18)

### Shrink the school list to the new scope (PR #34)

The target list went from 346 to 287 schools in 29 countries and regions (241 QS top-300 schools and 46 additions). The undergraduate list was unchanged. Of 133 remaining collection files, 120 had programs, with 5,223 programs and 5,163 machine-checked. The eight removed Japanese files held 114 programs, 90 machine-checked.

On 10-30 both databases went from 7,586 to 7,496 programs, with zero out-of-scope programs. Production lost eight schools, 90 programs and 71 sources. No portfolio, document or roadmap task referenced those programs, so the safeguard kept none. All three applications remained. The school page showed 287 schools, including nine in the Middle East.

[Full record](https://github.com/MortyYJT/LeapAshore/blob/8edde3a8749094fdd57ab226812325ce48a54347/docs/measurements.md#L20-L26)

### Accounts and sign-in (email + code), background assessment removed (PR #36)

**Rollout.** On 10-30 production migrated to `4aa9ab68bed6` with sign-in disabled. The account endpoint returned `authEnabled: false`, the code route returned 404 and `/assess` redirected to `/tiers` (307). Counts after cleanup were 0 accounts, 3 applications and 26 clients. On 11-19, after QQ Mail setup, `/api/auth/me` returned `authEnabled: true`. The flag alone does not establish production mail delivery.

- **Local sign-in mode, 10-30.** 68 new backend tests and a 106/106 walkthrough covered resuming the original advisor message after completing a profile, returning to portfolio selection, skipping a profile, phone navigation and a 401 on profile read after sign-out. Account deletion left zero accounts. Review fixed a 500 on refused uploads or saves and a lost pending action on Escape.
- **Concurrent first sign-in.** Both requests saw no account. One account remained and the second request's anonymous data merged. The regression failed without `ON CONFLICT`. Of 20 simultaneous incorrect guesses only five counted, invalidating even the correct code. Daily send limits were 10 per address and 30 per IP.
- **Ownership.** One data subject per account. Deletion cascades to the subject and removes only unshared files. See [merge rules, D7](../openspec/changes/archive/2026-10-30-account-login/design.md). Production required SMTP for enabled sign-in. Privacy copy and contact details still needed owner review at this point.

[Full record](https://github.com/MortyYJT/LeapAshore/blob/8edde3a8749094fdd57ab226812325ce48a54347/docs/measurements.md#L28-L34)

### Fix advisor retrieval: baseline first, then change (PR #38)

10-30, 7,496 local programs, K = 4. [Original results](../api/evals/results/) cover 80 Claude-labelled questions without human review. The 50 tune and 30 held-out cases included 34 and 21 requirement questions respectively. Recall divides by min(K, relevant count).

| Revision and split | Recall@4 | Precision@4 | False passes | False blocks |
| --- | ---: | ---: | ---: | ---: |
| `569c3e6` tune | 0.053 | 0.071 | 1/9 | 18/25 |
| Final tune | 1.0 | 0.98 | 0/9 | 0/25 |
| [`569c3e6` held-out](../api/evals/results/baseline-heldout.json), aggregate only | 0.10 | 0.2083 | 3/6 | 9/15 |
| Final held-out, one run | 0.889 | 0.933 | 0/6 | 0/15 |

- The final held-out run (10-29 15:44 UTC) missed Columbia TESOL because “Teachers” matched every Teachers College name, and Warwick statistics because two of three programs were misclassified. No subsequent tuning on this split. Another known miss was 问港大学费. Requiring actual evidence excluded 31/151 schools with programs, including Melbourne and Macquarie.
- On tune, rows read per question fell from about 11,100 to 173, SQL statements from 36 to 4.3 and latency from 144 to 5 ms. One lookup changed from a sequential scan of 7,496 rows in 148 ms to an indexed scan of 165 in 0.16 ms. Production tune matched the scores at about 172 rows and 12 ms. Imperial and HKU computing queries returned results, Tsinghua was refused. No production chat.
- Intent classification was unchanged. Baseline tune 50/50 and held-out 30/30, final held-out 30/30. Three DeepSeek runs used 58,184 tokens (52,320 in, 28,160 cached, 5,864 out), about ¥0.05 off-peak.

[Full record](https://github.com/MortyYJT/LeapAshore/blob/8edde3a8749094fdd57ab226812325ce48a54347/docs/measurements.md#L36-L47)

### Advisor rate limits and quotas (PR #40, follow-up PR #44)

10-30, local Redis 7 and API, 20 IPs, no model calls during load tests. The per-minute ceiling was 20 × 30 = 600 admissions. No run exceeded it.

| Path | Requests | Concurrency | Admitted | Refused | p50 / p99 (ms) |
| --- | ---: | ---: | ---: | ---: | ---: |
| In process, 200 subjects | 20,000 | 50 | 600 | 97% | 2.25 / 5.61 |
| In process, serial | 5,000 | 1 | 600 | 88% | 0.25 / 0.40 |
| HTTP, fresh anonymous subjects | 2,000 | 50 | 600 | 70% | 16.9 / 50.1 |

- The first run took 1.07 s including queueing. In-process reservations were returned immediately outside the timed check. Holding 8,000 tokens each would exhaust the site budget at 250 concurrent turns. These are admission timings, not model latency.
- Limits per minute/hour were 10/60 per subject and 30/200 per IP. Daily budgets (Beijing time) were 200k/600k/2M tokens per subject/IP/site. Switching accounts still hit the IP limit. With Caddy 2.11.4, varied client forwarding headers yielded 30 successes then two 429s. A production chat charged the real IP and subject/site counters recorded 1,735 tokens after reservation release.
- Two DeepSeek probes used 234 tokens total. A requested cap of eight via `max_completion_tokens` yielded 206 output tokens. The body field `max_tokens` yielded eight. Answer and intent limits were 1,500 and 200.
- A disconnect still incurs usage. A turn above its reservation can overshoot by the difference. Defaults were estimates, and concurrent sends after disconnect remained a concern here. Invalid requests took no slots. A pending confirmation used daily quotas only. Redis failure returned 503.
- **#44.** A 0.5 s timeout after admission could leave the window slot and token reservation. With withdrawal by admission ID, the production-container simulation raised `LimitsUnavailable` and left all three counters at zero.

[Full record](https://github.com/MortyYJT/LeapAshore/blob/8edde3a8749094fdd57ab226812325ce48a54347/docs/measurements.md#L49-L59)

### Extraction as code, `app/collect/extract.py` (PR #42, offline tool)

10-30, [offline extractor](../api/app/collect/extract.py) and [recorded extraction](../api/evals/results/extract-2026-10-30.json). DeepSeek `deepseek-chat` reported `deepseek-flash` at temperature 0. The first ten programs in file order at one school in each of ten countries produced 95 distinct pages because Korea University's sample shared pages. One long page was shortened around keywords.

- **39/377 values rejected (10.3%).** 38 deadlines relied on inferred date parts and one IELTS score was absent from the quote. The precheck rejected none. 69 alternative academic routes were unused and excluded from rejections. 89/95 pages retained evidence, six retained nothing, zero malformed answers or retries. Of 345 earlier checked values on the same pages, 245 recurred (71%). All 64 overlapping numbers agreed.
- **Variation.** At temperature 0, deadline rejections ranged from 19 to 38. Earlier prompts gave 32/429 (plus eight pages with malformed JSON) and 21/463. The later TOEFL section rule would reject NTU Managerial Economics 4.5 as well, giving 40/377 (10.6%). Eight existing NTU overall scores used the 1–6 scale and were left unchanged.
- **Limits.** Quote and number checks did not establish summary faithfulness. Prerequisites could include application materials. Later fixes to null lists, the concurrent cost cap and evidence for `scale_note` were not rerun. This was an offline trial.
- **Cost.** 530,284 input tokens (121,600 cached), 30,640 output. Peak rates of ¥2/0.04/8 per million uncached/cached/output tokens give a recorded ceiling of ¥1.07 for this run and about ¥4.30 across trials.

[Full record](https://github.com/MortyYJT/LeapAshore/blob/8edde3a8749094fdd57ab226812325ce48a54347/docs/measurements.md#L61-L69)

### Repository clean-up (PR #43, docs and comments only)

10-30. Removing four unsupported porting claims left zero matches outside task notes. The MIT licence covers code. Collected data retains its source terms. After the scope change, 3,986 deadlines for 2,335 programs at 79 schools were collected but still awaiting import. 4,831 machine-checked programs had academic requirements.

[Full record](https://github.com/MortyYJT/LeapAshore/blob/8edde3a8749094fdd57ab226812325ce48a54347/docs/measurements.md#L71-L74)

### Unify the requirement count and check production (PR #46)

10-30, read-only production comparison. All 5,163 importable programs from 133 files matched the database on English text, both mark fields, status and prerequisite count. All had page versions and zero sources had `verified_at`. Local reseeding had affected three schools. Reimporting those three reconciled local data. Production needed no reimport.

The catalogue counted only English or 985/211 marks (4,383). Including other-school marks and prerequisites across the catalogue, school totals, program page and advisor raised the count to **4,815 of 7,496** locally and in production. 2,681 did not qualify. The 4,815 include 4,813 from files plus two unverified placeholders (`cricos-103000K`, `cricos-111671D`). Of 5,163 machine-checked programs, 350 had only fields that were not yet displayed, including 194 with only an academic requirement. See #48 for the next definition.

[Full record](https://github.com/MortyYJT/LeapAshore/blob/8edde3a8749094fdd57ab226812325ce48a54347/docs/measurements.md#L76-L83)

## P1

### Deadlines and academic requirements (PR #48)

10-30, local and production after migration `b7d4e2a91c60`. The importer loaded 3,986 deadlines for 2,335 programs at 79 schools (130 past in Beijing time) and academic requirements for 4,831 programs. Counting either field raised the requirement total from 4,815 to **5,161**. Of 5,163 machine-checked programs, 5,159 qualified and four had only a language note without a score. The two unverified placeholders still counted. Zero sources had `verified_at`.

Reimport left all five catalogue tables unchanged and issued no writes in the regression test. Production dates, sources and update times on three applications and 496 roadmap tasks were unchanged. Applicant dates took priority. Tune Recall@4 held at 1.0 and Precision@4 at 0.98. Language notes without scores and Chinese-applicant notes were still excluded.

[Full record](https://github.com/MortyYJT/LeapAshore/blob/8edde3a8749094fdd57ab226812325ce48a54347/docs/measurements.md#L87-L91)

### Collection queue and change detection (PR #50 queue code, PR #51 data, PR #52 review, PR #54 second round)

10-30. File counts and database counts describe different populations. The queue exported files. Only the importer wrote the catalogue.

| Collection stage | Files | Schools with programs | Programs in files | Machine-checked in files |
| --- | ---: | ---: | ---: | ---: |
| First pass (#51) | 248 | 238 | 8,851 | 7,425 |
| Reviewed (#52) | 248 | 234 | 8,783 | 7,376 |
| Second pass (#54) | 282 | 250 | 9,035 | 7,611 |

- **First pass.** Of 167 schools (154 new, 13 previously empty), 157 had listings and 122 yielded program links. Of 3,833 pages, 3,628 were collected at 118 schools, 94 refused and 111 failed (60 session links, 31 robots.txt timeouts, 19 missing pages, one redirect). 2,262 passed machine checks. McGill, Alberta and UKM were the only formerly empty schools to yield programs. DeepSeek cost at most **¥36.37** (pages ¥34.49 and discovery about ¥1.88, ¥100 cap). The preliminary local requirement count was 7,421.
- **Review.** Retry loops, duplicate Australian schools or courses and spurious program pages led to 305 renames, 68 deletions and eight exact-name CRICOS matches across 23 files. The import added 2,110 programs, updated 5,200 and skipped 84 without codes. Pruning would have removed three earlier Curtin programs. Applications and roadmap tasks were unchanged. Four worker tasks were registered but the scheduled production run had not yet occurred.
- **Second pass.** Claude agents looked at 39 schools without files, skipping five recent refusals. Each school was capped at 20 programs. 34 files covered 16 schools with 252 programs, 235 machine-checked. No further DeepSeek cost. Review removed unsupported qualification evidence for 19 Swinburne programs. Some schools used other official hosts, subject to owner review.

| Production after import | Programs | Machine-checked | Stating requirements | Deadlines / programs / schools | Past | Academic |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| #52 | 9,606 | 7,314 | 7,310 | 4,722 / 2,728 / 119 | 324 | 6,806 |
| #54 | 9,748 | 7,549 | 7,545 | 4,763 / 2,754 / 123 | 324 | 7,039 |

Both stages matched local results with zero `verified_at`. Tune Recall@4 was 1.0 and Precision@4 0.98 after updates to t28 and t33. **Limits.** 37 schools still lacked programs, 1,366 queue pages lacked requirements and 65 machine-checked Australian programs lacked a CRICOS code. Linked requirements were outside the queue's reach. No real change event had been observed. Thirteen sites had been fetched every two seconds despite longer Crawl-delay values. The data was kept and later fetches respected the delay.

[Full record](https://github.com/MortyYJT/LeapAshore/blob/8edde3a8749094fdd57ab226812325ce48a54347/docs/measurements.md#L93-L100)

### Conversation persistence (PR #56)

10-30. [Persistence tests](../api/tests/test_advisor_persistence.py) covered 13 cases. A process killed after pausing left one pending action. A second process resumed and wrote once, a third found nothing pending. With the lock, concurrent confirmations wrote once. Removing the lock made both confirmations report success and the test failed. A different subject, stale interrupt ID or late duplicate click could not approve another action. The simulated turns each consumed 42 tokens and released their reservations.

| Restart check | Evidence |
| --- | --- |
| Local, anonymous DeepSeek | A Sydney computing request survived a forced restart. Confirmation inserted one `cricos-111671D` row at tier 稳. Repeating it found no pending action. One checkpoint remained after two turns (5,040 tokens). |
| Production, one turn | After API restart the same interrupt ID and next step remained, with one checkpoint and zero portfolio rows. **No confirmation in production.** 3,270 tokens, under ¥0.03. |

Both manual test threads were removed. DeepSeek returned 400 for an unanswered tool call until an explicit “not executed” reply was added. Tests covered merge, account deletion and 90-day expiry. These runs did not establish page-reload recovery of the thread list or serialize simultaneous new messages from two tabs.

[Full record](https://github.com/MortyYJT/LeapAshore/blob/8edde3a8749094fdd57ab226812325ce48a54347/docs/measurements.md#L102-L107)

### Hybrid retrieval (PR #58; vector part waiting for the owner's SiliconFlow key)

10-30, local 9,748 programs, K = 4. The original 30 held-out cases included 16 answerable and five unanswerable requirement questions after correcting h08. Five Sydney architecture programs now qualified under #48. School, subject, source and evidence filters were common to all rankings.

| One run per ranking | Recall@4 | Precision@4 | False pass / block |
| --- | ---: | ---: | ---: |
| `dfb8912` and reproduced rules | 0.8958 | 0.9375 | 0/5 and 0/16 |
| Full text | 0.9583 | 0.9531 | 0/5 and 0/16 |

**All the gain came from h12**, Columbia TESOL ranking first. Its earlier miss was known when English word handling was written, so discount this gain. Warwick statistics stayed at 1/3 because the other two candidates were filtered out. About 312 rows, 5.3 statements and 19 ms per question. Broad tune labels gave both methods 1.0 recall and 0.98 precision.

- Without an embedding key, production used full text and matched tune. Country alone still failed the school gate. The dry run estimated 455,121 characters, about 305 requests and 150k–200k tokens with a listed free model. No vectors were scored here. See [#85](#vector-and-hybrid-retrieval-on-the-v2-set-and-choosing-k-pr-85).
- Opening the Alpine database copy under the pgvector image silently left 7/53 B-tree indexes out of order. Restoring to a fresh C-collation volume gave zero errors and identical digests and row counts across 28 tables. Production confirmed the same checks, 9,748 search vectors and 7,545 programs stating requirements. No production chat.

[Full record](https://github.com/MortyYJT/LeapAshore/blob/8edde3a8749094fdd57ab226812325ce48a54347/docs/measurements.md#L109-L121)

### Snapshot RAG (PR #60)

10-30. The local 3 GB store included 14,026 text files, old versions and listings. Files referenced 9,345 pages at 250 schools, with 176,354,596 characters (median 13,693 per page, p99 80,176, max 744,901). Removing templates left 139,748,877 characters (−21%) and 132,208 chunks at 1,200 characters. The production snapshot volume started empty.

| Ingest | Pages | Schools | Pages linked to programs | Chunks | Characters | Time | Pages rewritten on repeat |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Local incl. newer queue pages | 9,413 | 254 | 7,362 | 134,843 | 142,527,096 | 37 s | 0 |
| Production | 9,344 | 249 | 7,365 | 132,204 | 139,622,109 | 70 s | 0 |

Local chunk storage was 350 MB including 43 MB of GIN indexes. Two-school search took 0.9 ms. Production received 9,320 texts with path-free metadata. An ambiguous University of Southern Queensland page was skipped. Database size grew from 33 to 385 MB, with 7,545 programs still stating requirements.

**[Recorded DeepSeek run](../api/evals/results/passages-2026-10-30.json).** One full-text run on 12 tuition, ten reference, ten interview and six unanswerable questions. All 38 routed to snapshots. Of 32 answerable, 31 received a response, but four responses reported no page for the program and i10 failed the field gate. All six unanswerable cases were refused. The gold page was retrieved for 26/32, the gold sentence retrieved for 21/32 and cited for 20/32. Answers used 54,746 input (11,520 cached) and 6,388 output tokens, intent 18,306 and 2,052. Peak cost at most ¥0.172.

- **82/82 quotes matched verbatim.** Sentences kept fell from 76/79 live to 75/79 on replay after fixing “may” and Chinese number parsing. Rejections included a year from elsewhere on the page, a previous sentence's amount, “1 year” and r01's “two referees”. A matching quote and number cannot establish entailment or program identity.
- A production MADS tuition question cited the correct page but missed the amount in a chunk outside the top six. One sentence was removed. Topic-only passage ranking also missed this in local case t09.
- Gold answers came from regex searches. Retrieval was inspected once before the run for school recognition. Gold-sentence measures were added after seeing answers. Follow-ups, mixed questions and non-English pages had limited coverage. Later checks tightened topic filtering and preserved referenced pages and unchanged vectors. Vector retrieval was evaluated separately in #85.

[Full record](https://github.com/MortyYJT/LeapAshore/blob/8edde3a8749094fdd57ab226812325ce48a54347/docs/measurements.md#L123-L130)

### Summary faithfulness check (PR #62)

10-30. [First DeepSeek run](../api/evals/results/faithfulness-2026-10-30.json) used 100 of 29,393 checkable fields (seed 20261030) and the 75 retained snapshot sentences. A Claude agent labelled them blind to judge verdicts. Prompt work used 18 UT Austin programs and a synthetic page. The inferred MSCS example added a degree claim to a GPA-only quote.

- **Fields.** 27/100 blocked, 22/27 unsupported claims caught (81.5%), 5/73 faithful claims wrongly blocked (6.8%), precision 81.5%. Excluding nine stale Chinese-applicant claims gives 23/91 blocked, 19/23 caught and 4/68 wrongly blocked. Use [#83](#summary-faithfulness-evaluation-second-set-pr-83) for the relabelled and expanded set.
- **Sentences.** 11/75 blocked, 5/7 caught and 6/68 wrongly blocked, including four “no page” replies. The median call took 1.2 s. Fields used 92,807 input (30,848 cached) and 5,304 output tokens, sentences 31,889 and 2,202. Cost at most ¥0.23.
- **Backfill.** 7,486 programs in 22 minutes, 8,551,577 input (1,981,694 cached) and 730,456 output tokens, at most ¥19.06 (about ¥19.40 for the task). A shared-account 402 left 125 programs unjudged and prevented production chat. A template added unsupported audience and tier terms, blocking 74.5% of Chinese-applicant claims. Its 2,278 verdicts were removed pending reassessment. At that point 26,669 fields had verdicts, 5,538 blocked (20.8%), 2,724 unjudged. File-level machine-checked programs fell from 7,611 to 4,162.
- **Production reimport.** Programs stating requirements 7,545 → 7,374, machine-checked 7,549 → 4,115, deadlines 4,763 → 3,555, academic 7,039 → 5,939, English 4,850 → 4,251, prerequisites 6,534 → 5,296. Zero `verified_at`. Applicant data was unchanged, repeat import stable. Blocked entries remained in files for review. The corrected template and live snapshot judge were still unverified in production.

[Full record](https://github.com/MortyYJT/LeapAshore/blob/8edde3a8749094fdd57ab226812325ce48a54347/docs/measurements.md#L132-L138)

### Summary faithfulness evaluation, second set (PR #83)

[Second set](../api/evals/faithfulness_set_v2.json), 10-31. The original 100 random fields plus 65 new examples per field (390 total, seed 20261031) came from 29,393 fields. Population sizes were academic 7,101, prerequisites 6,582, IELTS 4,877, deadlines 4,804, TOEFL 3,751 and Chinese-applicant 2,278. The same 75 sentences were reused.

**Labels.** Claude labelled the 390 additions and relabelled nine corrected Chinese-applicant claims (four unsupported as before) from claim and quote alone before judge calls (`f84f729`). The other 91 were labelled by a different Claude agent. No human review. The set records nine borderline cases. 147/490 labels were unsupported. Compare batches separately because strictness can differ.

**[One completed run](../api/evals/results/faithfulness-2026-10-31.json).** DeepSeek Flash made 470 field and 31 sentence calls, no errors or unchecked rows, median 1.09 s, max 2.25 s. Field tokens were 437,381 in (329,648 cached), 25,108 out. Sentence tokens were 31,889 in (26,109 cached), 2,143 out. Peak cost at most ¥0.46, plus about ¥0.04 for an earlier interrupted attempt with no saved results. The shared balance went from ¥19.29 to ¥19.00.

Catch rate measures blocks among unsupported claims, wrong blocks among supported claims, and precision the unsupported share of blocks.

| Rows | n | does not follow | blocked | catch rate | wrongly blocked | precision |
|---|---|---|---|---|---|---|
| First 100 (random) | 100 | 27 | 27 | **23/27 (85.2%)** | **4/73 (5.5%)** | **23/27 (85.2%)** |
| New 390 (stratified) | 390 | 120 | 103 | **80/120 (66.7%)** | **23/270 (8.5%)** | **80/103 (77.7%)** |
| All 490 (unweighted) | 490 | 147 | 130 | **103/147 (70.1%)** | **27/343 (7.9%)** | **103/130 (79.2%)** |
| All 490, weighted to the population | | 27.7% | 23.3% | 69.3% | 5.7% | 82.3% |

The weighted row adjusts both batches to the field mix of the 29,393. The unweighted total overrepresents oversampled fields.

| Field | n | does not follow | catch rate | wrongly blocked | precision |
|---|---|---|---|---|---|
| academic | 87 | 16 | 12/16 | 1/71 | 12/13 |
| prerequisites | 86 | 19 | 17/19 | 2/67 | 17/19 |
| IELTS | 81 | 7 | 6/7 | 0/74 | 6/6 |
| TOEFL | 82 | 17 | 17/17 | 16/65 | 17/33 |
| deadlines | 80 | 50 | 22/50 | 0/30 | 22/22 |
| Chinese-applicant | 74 | 38 | 29/38 | 8/36 | 29/37 |

- **Sentences** (same 75 and labels as 10-30): blocked 9/75, caught 5/7, wrongly blocked 4/68 (5.9%), precision 5/9 (10-30: 11 blocked, 5/7, 6/68).

- **Deadlines.** 28/50 misses included unsupported terms or intakes such as “Fall 2027”. **TOEFL.** Ten of 16 wrong blocks concerned omitted test dates before 21 January 2026. Treating these as unsupported post hoc would give 113/157 caught, 17/333 wrongly blocked and 113/130 precision. Labels stayed unchanged.
- **Chinese-applicant claims.** Six of eight wrong blocks shared one Imperial quote. Of nine misses, six added a country and three added “4-year” on a Birmingham page. Rows sharing pages are dependent. No confidence intervals were computed.
- **Repeatability.** None of 91 unchanged claims switched verdicts. Two of 75 sentences did (`r05-s2`, `r07-s1`). The prompt was unchanged and untuned on this set. False positives keep faithful values out of the catalogue.

[Full record](https://github.com/MortyYJT/LeapAshore/blob/8edde3a8749094fdd57ab226812325ce48a54347/docs/measurements.md#L140-L168)

## P2

### Knowledge-gap review queue (PR #67; also PR #65, degrading when the model is unavailable)

10-30, local. Recording 300 refusals across 20 gaps took 1.24 ms p50 and 2.23 ms p99. Listing 20 gaps with asker counts took 11.8 ms. Across 29 tests, eight concurrent reports on one gap counted eight and alternate phrasings merged.

- Counts survived account deletion. Without a key, only counts were saved. With a key, reports kept up to 500 characters and a subject hash, moved on merge and expired in 90 days. Review fixed deletion without the key and restored queue state after broker failure.
- Signed-out access returned 401, non-admin or anonymous-mode access 403. Recollection excluded blocked and human-review pages, returned 409 with no work and 503 with restored state if the broker failed. It could still miss material on a linked page.
- **#65.** A 402 or missing judge verdict did not register a knowledge gap. Provider failures ended the turn with `model_unavailable`, keeping completed writes. Account failures deferred collection, paused worker model calls for one hour and stopped backfill. The production account outage prevented a real refusal test at this stage.

[Full record](https://github.com/MortyYJT/LeapAshore/blob/8edde3a8749094fdd57ab226812325ce48a54347/docs/measurements.md#L172-L175)

### Manual verification entry (PR #69)

10-30, local. Over five reads of 7,362 official pages with imported versions, median list time was 20 ms, search 58–62 ms and one detail read 5.6 ms. Across all 7,425 versioned pages, every snapshot hash had matching chunks. Eligibility does not establish human review.

- **[21 verification tests](../api/tests/test_source_verification.py).** Anonymous mode and applicants received 403, signed-out users 401. The admin UI returned 404 without access. The walkthrough checked highlighted quotes, mandatory item-by-item confirmation, the applicant's verified status, revocation and a 390 px layout. The unit is a single version of an official page. The review covers stored values, quotes and supporting snapshots.
- **Concurrent edits.** Stale or missing snapshots, repeat confirmations and changed values or quotes during review returned 409. The digest covered the snapshot, fields and quotes. Import and confirmation shared a row lock. Identical reimports preserved verification. Changed extraction from the same text, changed content or a return to an older snapshot revoked it. Deleting the admin cleared attribution but retained history.
- **Database guard.** ORM and SQL writes, inserts, a state-only change, a previous transaction or a non-admin confirmation could not set `sources.verified_at`. The trigger required an admin confirmation for the same page and time in the same transaction. Clearing remained possible. [Six static checks](../api/tests/test_verified_at_writers.py) also covered writers. Separate review criteria have their own human writer. DDL privileges are outside this protection.
- **Production, anonymous mode then.** Migration `c8e1f4a7b2d9` installed the guard. Zero confirmation rows, zero dates on 7,371 sources, admin UI 404 and API 403. 7,374 programs stated requirements and applicant data was unchanged. This did not exercise an authenticated production review. Field-level verification, withheld values and shared-page quote coverage remained limitations.

[Full record](https://github.com/MortyYJT/LeapAshore/blob/8edde3a8749094fdd57ab226812325ce48a54347/docs/measurements.md#L177-L181)

### Advisor retrieval evaluation v2: graded set and rank-aware metrics (PR #84)

10-31, [graded questions](../api/evals/advisor_questions.json). The 80 original questions kept their IDs and splits. Of 289 additions, 20% per type went to tune (seed 20261031). The 369 cases split 107/262 tune/held-out, including 91/253 requirement questions, 79/227 answerable, 12/26 unanswerable. The other 16/9 tested routing only. In total 306 answerable questions graded 1,518 program rows.

- **Labels.** Claude wrote both questions and labels, without human review. Frozen rules used names, disciplines, schools and citable requirements, independent of ranking output. Grade 2 means the intended program, 1 a related program in the discipline at the same school, 0 otherwise. Twelve original questions gained grade-1 alternatives. The original grade-2 sets were preserved. The author knew the gate and earlier misses. Exact titles favor lexical search. Vague intent and discipline boundaries are subjective. The enlarged, stricter set is not comparable to #58.
- **Scoring.** nDCG uses gain `2^grade − 1` and discount `log2(rank + 1)`. MRR uses the first grade-2 result. Recall and precision also count only grade 2. A blocked answerable case contributes zero to nDCG, MRR and recall. Timings are single-threaded local gate calls on a Mac with PostgreSQL in Docker.
- **Run.** K = 4, one held-out run per ranking at 12:26 UTC. CI-like catalogue `6fb121c` with 9,744 programs, 7,340 usable. The development database's four extra programs did not alter the grades.

| | nDCG@4 | MRR | Recall@4 | Precision@4 | false pass | false block | p50 / p99 ms |
| --- | --- | --- | --- | --- | --- | --- | --- |
| `rules` | 0.446 | 0.394 | 0.492 | 0.360 | 0 (0/26) | 0.070 (16/227) | 18.3 / 38.0 |
| `fts` | **0.524** | **0.519** | **0.572** | 0.384 | 0 (0/26) | 0.070 (16/227) | 18.6 / 40.2 |

- Full text won/lost/tied on 61/15/151 answerable questions by nDCG and 52/12/163 by reciprocal rank. Mean nDCG gain 0.079 (95% bootstrap interval 0.051–0.109, 10,000 resamples, two-sided sign test p ≈ 1e−7). Exact-name nDCG rose 0.479 → 0.751, synonym fell 0.284 → 0.266. See #85 for all types.
- Both rankings blocked the same 16. Thirteen school names were missed (including 理大, 浸会大学 and Johns Hopkins), three had no program in the field. By type, six exact, four synonyms, three vague, two Chinese names and one multi-school.
- Tune nDCG/MRR/recall/precision were 0.686/0.694/0.714/0.559 for full text (0/12 false pass, 3/79 false block, at most 385 rows read) and 0.591/0.557/0.648/0.543 for rules. CI floors then were 0.65 nDCG and 0.66 MRR with zero false passes.

[Full record](https://github.com/MortyYJT/LeapAshore/blob/8edde3a8749094fdd57ab226812325ce48a54347/docs/measurements.md#L183-L202)

### Vector and hybrid retrieval on the v2 set, and choosing K (PR #85)

11-01 Beijing time, SiliconFlow `BAAI/bge-m3`. The same 9,744-program catalogue as #84 reproduced full-text tune nDCG@4 0.6863 and MRR 0.6941. Local backfill embedded 454,939 characters in 305 batches (145,315 tokens, ¥0, 457.8 s, no errors). [Results](../api/evals/results/) include one held-out run each for vector and hybrid (`a95504c`, 10-31 19:30 UTC), alongside #84's earlier runs.

| | nDCG@4 | MRR | Recall@4 | Precision@4 | false pass | false block | p50 / p99 ms | fallback |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| `rules` | 0.446 | 0.394 | 0.492 | 0.360 | 0/26 | 16/227 | 18.3 / 38.0 | n/a |
| `fts` | 0.524 | 0.519 | 0.572 | 0.384 | 0/26 | 16/227 | 18.6 / 40.2 | n/a |
| `vector` | **0.739** | **0.774** | **0.791** | 0.488 | 0/26 | 16/227 | 714.5 / 1711.7 | 0/253 |
| `hybrid` | 0.736 | 0.768 | 0.790 | **0.489** | 0/26 | 16/227 | 713.1 / 1219.7 | 0/253 |

| Type (n) | Rules nDCG@4 | Full text | Vector | Hybrid |
| --- | ---: | ---: | ---: | ---: |
| Exact title (43) | 0.479 | 0.751 | 0.757 | 0.761 |
| Chinese name (50) | 0.366 | 0.438 | 0.721 | 0.735 |
| Synonym (45) | 0.284 | 0.266 | 0.605 | 0.600 |
| Vague (42) | 0.270 | 0.304 | 0.738 | 0.703 |
| Subject (37) | 0.883 | 0.916 | 0.905 | 0.913 |
| Several schools (10) | 0.552 | 0.617 | 0.752 | 0.739 |

- Across 227 answerable questions, hybrid beat/lost/tied full text on **89/7/131** by nDCG (gain 0.212, 95% bootstrap interval 0.168–0.259 from 10,000 resamples, two-sided sign test p ≈ 3e−19) and 78/2/147 by reciprocal rank. Vector versus full text gave 90/13/124 (gain 0.215, interval 0.169–0.263). Hybrid versus vector gave **17/17/193** (−0.003, interval −0.019 to 0.013), no clear winner.
- The gate blocked the same 16 before ranking. Each embedding run sent all 253 requirement questions, even those without a recognized school. Average 12.9 tokens/question, ¥0, zero fallbacks. Local latency includes the network round trip from mainland China. The gate alone took about 45 ms.

**Tune sweep.** 91 requirement questions, 79 answerable. Each query was embedded once, so K > 1 timings exclude embedding. Evidence lengths count characters on passed questions. Every K gave 0/12 false passes and 3/79 false blocks. Recall divides by min(K, grade-2 rows), so can fall as K increases.

| K | `fts` Recall@K | nDCG@K | MRR | `hybrid` Recall@K | nDCG@K | MRR | Precision@K (hybrid) | evidence chars mean / p90 (hybrid) |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 1 | 0.658 | 0.684 | 0.658 | 0.835 | 0.852 | 0.835 | 0.868 | 572 / 848 |
| 2 | 0.677 | 0.679 | 0.677 | 0.848 | 0.841 | 0.848 | 0.724 | 1,082 / 1,715 |
| 3 | 0.717 | 0.689 | 0.694 | 0.880 | 0.845 | 0.865 | 0.673 | 1,549 / 2,169 |
| **4** | 0.714 | 0.686 | 0.694 | **0.888** | 0.840 | **0.871** | 0.632 | 1,971 / 2,796 |
| 6 | 0.741 | 0.687 | 0.699 | 0.902 | 0.837 | 0.871 | 0.595 | 2,716 / 4,171 |
| 8 | 0.757 | 0.688 | 0.700 | 0.912 | 0.839 | 0.873 | 0.569 | 3,369 / 5,508 |
| 10 | 0.763 | 0.690 | 0.700 | 0.925 | 0.843 | 0.873 | 0.556 | 3,922 / 7,190 |

**K stayed 4.** No further held-out run. Only one of 79 had its first intended program below row six. Moving to 6/8/10 gained 1.4/2.4/3.7 recall points at 38%/71%/99% more text, with lower precision and nearly unchanged MRR. K = 3 saved about 420 characters, lost 0.8 recall points and split two-school cases unevenly.

**Production.** 9,748 programs in 305 batches (145,372 tokens, 148.5 s) and 132,208/132,208 chunks embedded at ¥0. The first chunk run hit a shared 429 after 19,680. Throttled runs added 111,436. Scheduled work overlapped, roughly 900 duplicates, one vector stored per chunk. About 31M tokens counted outside scheduled runs. Storage was 727 MB for chunk vectors, 54 MB for program vectors and 1,173 MB total database. Read-only tune used hybrid, nDCG 0.8402, MRR 0.8713, recall 0.8882, 0/12 false passes, 3/79 false blocks, 0/91 fallbacks, gate p50/p99 264/482 ms during backfill. All three applications and 558 roadmap tasks were unchanged. No live production chat.

**Snapshot passage retrieval only.** Local backfill covered 134,843 chunks. An initial 24,256 competed with production, the remaining 110,587 used 26,104,675 tokens, 6,369.5 s and one timeout retry, ¥0. The 38 cases used the same topics as #60. No new answers were generated.

| | gold page retrieved | gold sentence retrieved | gold page MRR | gold sentence MRR | gate refused (answerable / unanswerable) | median ms |
| --- | --- | --- | --- | --- | --- | --- |
| `fts` | 26/32 | 21/32 | 0.600 | 0.491 | 1/32, 6/6 | 20 |
| `vector` | **29/32** | **25/32** | **0.701** | 0.514 | 1/32, 6/6 | 718 |
| `hybrid` | 27/32 | 23/32 | 0.670 | **0.540** | 1/32, 6/6 | 719 |

Production reproduced the retrieval counts and MRRs within 0.01. For MADS tuition (t09) the sentence went from absent to ranks 2 and 5 with vector and hybrid. Only vector found t06 and i04's pages and r01's sentence. It ranked seven found sentences lower than full text. Hybrid kept six of those at least as high as full text. The 32 answerable questions were too few to choose a separate passage ranking. Hybrid remained the shared default.

[Full record](https://github.com/MortyYJT/LeapAshore/blob/8edde3a8749094fdd57ab226812325ce48a54347/docs/measurements.md#L204-L247)

## Multi-device iteration

### Sync conflict handling (PR #94)

11-20, [15 local conflict tests](../api/tests/test_sync_conflicts.py) failed before implementation and passed afterwards. Profile, task, portfolio and combined application records used versions. Stale edits returned 409 with the current state and wrote nothing.

- Four update tests each raced two clients for ten rounds. Each round produced one 200 and one 409. The accepted response, stored row and conflict's current state agreed. Task and profile versions advanced once. Without row locks both tests failed 10/10 times despite version comparisons.
- Ten concurrent create retries gave 201 and 200 with a shared ID and one new row per round. Sequential replay returned the first record. Five browser checks exercised a refused application save and both choices. Keeping local changes applied only edited fields.
- **At this revision** repeated material uploads could duplicate files, roadmap recomputation had no version and confirmed advisor portfolio edits supplied no base. Mixed Web/API releases could leave old tabs sending updates that returned 422. Local client races do not establish two-device production acceptance.

[Full record](https://github.com/MortyYJT/LeapAshore/blob/8edde3a8749094fdd57ab226812325ce48a54347/docs/measurements.md#L251-L262)

### Advisor tools for managing applications (PR #98)

11-20. Reading applications returned rounds, date provenance, verification state, notes and catalogue IDs. Manual creation, deadline, status and material changes required confirmation. **No live accuracy figure at release.** The 97 labelled cases had a cost estimate only. A scripted model exercised the runner on [six sample cases](https://github.com/MortyYJT/LeapAshore/blob/f3c8eb981a4fff83a8bd71db4d19e150f5016352/api/tests/test_tool_eval.py#L264-L265), as shown in the [test invocation](https://github.com/MortyYJT/LeapAshore/blob/f3c8eb981a4fff83a8bd71db4d19e150f5016352/api/tests/test_tool_eval.py#L350-L352). See [#106](#tool-choice-evaluation-two-live-runs-and-the-prompt-change-between-them-pr-106) for the expanded set and live results.

- **Estimate only.** 97 router and 155 agent calls, 548,944 input and 32,020 output tokens gave ¥1.354, or ¥1.469 with another 57,681 input tokens on the requirement path. Inputs used `cl100k_base`, outputs assumed 120 per tool call, 300 per reply and 40 per router call. Configured prices were ¥2/8 per million input/output tokens, unverified for the provider.
- **Date and name evidence.** Twelve unsupported date or round combinations across manual and catalogue applications produced no card or write. Wrong-program, unknown or mixed-source deadline IDs and invented names were refused. Removing stated-date, same-program or name checks broke 11, one and one tests respectively. A date the applicant gave for another purpose could still qualify. Review fixed year and word-boundary errors, including “Round 2 Jan 15” being read as January 2.
- **Exactly once.** Declines and stale cards made no change. Repeated, concurrent and post-restart confirmation of one card wrote once. Across ten races between conversations only one status change took effect per round, advancing the version by one. Removing the subject lock failed 3/3 runs. Killing a process between commit and checkpoint left a visible card, but replay wrote nothing. Fresh per-run create keys broke two tests.
- **Account scope.** Three update tools treated a foreign application as absent, disclosed no school in replies or events and left the other account unchanged. A second account could not confirm. The dock was checked at 1440 and 390 px with the real API, graph and database behind the scripted model.

[Full record](https://github.com/MortyYJT/LeapAshore/blob/8edde3a8749094fdd57ab226812325ce48a54347/docs/measurements.md#L264-L283)

### Deadline reminders by email (PR #99)

11-20, local PostgreSQL and an SMTP test double. Default reminders were 14/7/3/1 days before the deadline with a two-day catch-up. For 12-07, the Beijing date boundary at 11-30 16:00 UTC changed seven days left to six. The 14-day reminder applied at 14–12 days, seven at 7–5, three at 3–2 and one at 1–0. None after expiry. A two-account preview reported one email and two reminders without writes, then zero after processing.

- **Races.** In eight rounds of six concurrent planners, three due reminders produced one email and three claims. Six direct claim attempts inserted one row. Six deliveries yielded one send, five “not pending” and one backend handoff. Removing the attempt condition or conflict handling broke tests. Eight two-device settings races each produced one 200 and one 409 with the stored state.
- **Delivery failures.** A refusal kept the claim for retry. Four refusals released it for the next day. A lost response after handoff became uncertain and was not retried that day or the next. Overnight pending mail expired for replanning, overnight sending became uncertain. Failures before contact remained retryable.
- **Unsubscribe.** Fifteen invalid tokens returned 400 without changing either account. Valid reuse was idempotent and limited to the issuing account. The token gave no session access. A GET redirected (303) without changes. Debug logs excluded token, signature, credentials and address. Plain and HTML parts included one-click unsubscribe headers, no external HTML resources and no extra header from a name containing a line break.
- **Limits.** No real SMTP or inbox check, site-wide send cap, immediate reminder on a late addition or dark email variant. At this revision the linked page unsubscribed on load. The effect of mail scanners executing page scripts was untested.

[Full record](https://github.com/MortyYJT/LeapAshore/blob/8edde3a8749094fdd57ab226812325ce48a54347/docs/measurements.md#L285-L301)

### Installable app (PR #100)

11-20, local production build, headless Chrome 157. The manifest had no parse or installability errors and root app ID. Both sizes (192/512) of plain and maskable icons, the shortcut icon and all three shortcuts returned 200. The mark fit the safe radius (36% versus 40%). A persistent profile fired the install offer and the button invoked it. Incognito did not. Standalone mode was simulated.

- One theme-color tag kept the app's selection across hydration, changes and navigation. At 390×844 with 47/34 px simulated insets the bars were 95/90 px. Tablet and landscape insets were also inspected.
- After a second build the first page load served the new marker. The new worker controlled the open tab 2.9 s later without a reload or waiting worker. Cache Storage stayed empty. With the server stopped, application navigation showed the new worker's 503 page. API requests failed normally. Unit tests passed successful responses and 502 through and excluded API, cross-origin, POST and non-navigation requests.
- **#99 follow-up.** The unsubscribe page now waited for confirmation. A malformed token produced zero API requests before pressing the button and one afterwards, with settings unchanged. The privacy page named the sending service.
- No real iPhone or Android install, Safari/Firefox behavior or phone startup measurement. iOS guidance used a Chrome user-agent override. The development walkthrough did not register the worker. Whole-document fallback could briefly omit the theme color.

[Full record](https://github.com/MortyYJT/LeapAshore/blob/8edde3a8749094fdd57ab226812325ce48a54347/docs/measurements.md#L303-L320)

### Transparent icons (PR #101)

11-20. The tab and plain manifest icons became transparent. Maskable and Apple touch icons retained backgrounds. The stroke at 16 px grew from 1.5 to about 1.8 px. Pixel tests measured bitmap ink `#6c80a1` at 3.0:1–4.9:1 over five backgrounds and adaptive SVG ink at 11.0:1–17.4:1 over four. Headless Chrome 157 reported no installability errors and returned all icons at the expected types and sizes.

Five new Web tests and a rendered sheet covered light and dark strips and masks. No real tab strip, Safari or installed desktop/mobile app was checked. Backend and walkthrough were not rerun.

[Full record](https://github.com/MortyYJT/LeapAshore/blob/8edde3a8749094fdd57ab226812325ce48a54347/docs/measurements.md#L323-L331)

### Own model key (PR #102)

11-20, local. The provider documentation read that day listed `deepseek-flash` and `deepseek-v4-pro` at DeepSeek and `deepseek-ai/DeepSeek-V4-Flash` at SiliconFlow. DeepSeek documented `max_tokens` and required thinking disabled for named tool choice. SiliconFlow did not specify a thinking default. These are dated observations.

- **Live DeepSeek.** With thinking disabled, `deepseek-flash` stopped at eight output tokens (21 total). Named structured output parsed, usage unrecorded. Model listing returned 200 with the owner's key and 401 with a dummy. A browser turn using the dummy showed `own_key_rejected`. Neither server logged it.
- **[47 local tests](../api/tests/test_model_key.py).** A stub echoed the key and suffix in errors. Tests looked for both across responses, debug tracebacks, database rows including unpruned checkpoints, and Redis databases. They covered success, six HTTP errors, timeout, exceptions, pending cards and resume with a changed or absent key, malformed headers, signed-out access and key checks. Control markers confirmed writes were searched. An initial 401 left the key in `checkpoint_writes`. Disabling checkpoint cleanup broke eight tests and disabling log cleanup broke two. Scrubbing became turn-scoped and retained only exception class and status.
- **Caddy 2.11.4.** A local 502 logged `Authorization` as `REDACTED` but wrote a custom `X-Model-Key` header in full. This is the reason for `Authorization: Bearer`.
- **Limits.** At zero daily caps a normal request received 429 while an own-key request ran with all site token counters zero. A one-per-minute subject window still refused the second own-key request. The walkthrough checked masking, removal and sign-out.
- No production own-key turn, live SiliconFlow chat, full snapshot-answer turn, non-Chromium or password-manager check, or confirmation of provider spending controls. Most dock errors used canned streams.

[Full record](https://github.com/MortyYJT/LeapAshore/blob/8edde3a8749094fdd57ab226812325ce48a54347/docs/measurements.md#L333-L350)

### Material merging: data, checklist and extraction tooling (PR #103)

11-20 to 11-21. **No real extraction or quality score at release.** The planned readers used Claude Opus 5.5 over stored snapshots. Five synthetic pages tested scoring arithmetic only. The DeepSeek faithfulness judge did not cover material entries or notes.

- **Three distinct states.** Unread (`materials: null`), page read with no items, and read with entries. Withdrawal or a block containing only rejections cleared old data. A completed personal list alone could not establish catalogue readiness.
- **Evidence checks.** Nine allowed types, at least ten verbatim characters, counts as standalone digits or English number words, note numbers supported by the quote and a required note for `other`. Tests rejected fragments of 1,000, 2,000, 2nd or A4, invisible quotes and unsupported note numbers. Substring checks could still accept “references are required” inside a negation or attach a number to the wrong item.
- **Import and storage.** All 282 files round-tripped byte-for-byte. A materials-only import changed only material rows and the program's snapshot hash. Both import paths made zero writes on repeat. Twelve threads submitting to one synthetic file preserved twelve blocks, with no real multi-agent concurrency test. Migration `b3d8f1a6c2e4` converted a prior ready flag into one completed legacy item and a false flag into an empty list, preserving version 1.
- **Checklist races.** 18 PostgreSQL tests included 422 for absent versions and unlisted or manual catalogue items, 409 for stale versions or changed wording (two letters becoming three), and no version change on replay. An old tick became `ready: false, changed: true` after a requirement changed. Scripted advisor confirmations covered single, custom and all items, refusals, changed data and once-only writes.
- **Sample frame.** All 9,035 programs on file had snapshot text. Of those, 7,551 matched the 9,748-program local catalogue. Text bytes were 14,249 median, 39,173 p90, 779,249 maximum. Over 60,000 characters the reader saw excerpts around keywords. Eleven of twelve demo programs had snapshots. `cricos-111671D` had no file.
- **Tool estimate only.** 103 unreviewed Claude cases, 12 material cases, 271 expected calls, 693,700 input and 34,000 output tokens. Estimated ¥1.659 or ¥1.796 with all possible requirement routes. See [#106](#tool-choice-evaluation-two-live-runs-and-the-prompt-change-between-them-pr-106) for actual calls.
- **Production.** No existing plan rows to migrate. Signed-out writes, chat and confirmation returned 401. The API served unread, with zero material rows. Counts stayed at one account, 34 clients, three applications and 9,748 programs. No signed-in production write or second review.

[Full record](https://github.com/MortyYJT/LeapAshore/blob/8edde3a8749094fdd57ab226812325ce48a54347/docs/measurements.md#L352-L372)

### First material extraction: the 11 demo programs (PR #105)

11-21, [pilot results](../api/evals/results/materials-2026-11-21.json). **Eleven hand-picked demo programs, one stored program page each.** The twelfth had no requirement file. No fetch or paid call. Claude Opus 5.5 extracted 40 entries, zero refused, seven pages with entries and four silent. A separate Claude Fable 5.2 agent read the full texts blind to the extraction. All 40 [label](../api/evals/materials_gold.json) quotes matched. Neither labels nor entries had human review.

**32 (program, type) pairs labelled, 32 extracted, 32 shared.** Counts agreed on all four pairs with a count. All four silent pages matched. These are pipeline checks on tidy English pages. The two models shared a family and brief. Shared errors, within-type omissions, notes and quote differences can escape the score. No inference about the other 9,024 programs, non-English, very long or blocked pages is supported.

- **Entry comparison.** Initially 37/40 types agreed. Translations at Edinburgh, Glasgow and King's moved from `other` to `transcript` in the extraction. The pair score did not move. NUS's language score and UCL's mathematics evidence used different sentences, and four quotes differed in list boundaries. NUS's GATE alternative appeared only in the label note.
- **Shared miss.** Both readers missed Manchester's second transcript requirement for 2+2 and 3+1 applicants. Review added it to the extraction and clarified the preceding visa condition on CMU's language score. **41 entries versus 40 unchanged labels** in the recorded results. Neither edit changed the pair metrics. Notes were unscored and the faithfulness judge did not read them.
- **Silent pages.** HKU linked a supporting-documents PDF, Imperial a general application page. HKUST gave thresholds and an exemption. CUHK showed only a menu link. Neither reader followed links in this pilot. The map now separates silent pages from shared requirements and shows a source link only for the matching snapshot. 2,197 CRICOS-only rows did not get a dataset link. Imperial's later linked entry is excluded from this one-page score.
- **Local checks.** Eleven imports each wrote once, then zero on repeat. Material rows rose from 40 to 41 after review. Three temporary accounts exercised silent and mixed pages at 1440 and 390 px. The automated walkthrough used no material rows and checked only absence. No signed-in production screen, non-Chromium check or second review.

[Full record](https://github.com/MortyYJT/LeapAshore/blob/8edde3a8749094fdd57ab226812325ce48a54347/docs/measurements.md#L374-L400)

### Random-sample extraction: 30 programs, and one entry from a linked page (PR #107)

11-21. **Coverage on one program page each was 12/30 (40%, 95% Wilson interval 25%–58%) with any extracted document, versus 13/30 (43%) in the labels.** A silent page leaves actual requirements unknown. No paid model calls.

- **[Draw](../api/evals/materials_sample_2026-11-21.json).** Of 9,035 programs on file, 1,484 lacked a local catalogue row and the 11 pilot programs were excluded. The remaining 7,540 programs at 226 schools had snapshot text and no material block. Sorting by ID and sampling 30 with `random.Random(20261121)` reproduced the committed order from `473a349` and the local catalogue. The draw covered 26 schools, including three Nanyang programs and two each from Newcastle and Sydney. Schools with more programs had more chances. The 2,197 CRICOS-only programs were outside the frame.
- **Readers.** Claude Opus 5.5 submitted all 30 pages, 33 entries accepted, zero refused, 18 empty pages. Claude Fable 5.2 independently read the full text and supplied [37 labels](../api/evals/materials_gold_sample.json), all quotes found verbatim, 17 empty pages. The same family and brief can cause shared misses. Neither captured Nanyang FinTech's preferred GMAT/GRE. No human labels or review, no material faithfulness judge.
- **[Score](../api/evals/results/materials-sample-2026-11-21.json).** Of 33 labelled and 31 extracted (program, type) pairs, 30 overlapped. **Precision 30/31 (96.8%), recall 30/33 (90.9%), count agreement 3/4.** All 17 labelled empty pages were extracted empty. One of two labelled `test_score` and six of eight `other` pairs were found. Two of three extracted `personal_statement` pairs had labels. A single pair moves precision 3.2 points or recall 3.0. Pairs cluster on 13 pages. Treating them as independent understates uncertainty. Pair scoring misses merged items, quote differences and notes.
- **Coverage gaps.** Review checked document-related lines of the 18 empty extractions, not the complete pages. Seven referred elsewhere or gave general guidance, ten only described the program or admission conditions, and Berkeley listed a GRE requirement.

**Five disagreements, left unchanged.** [Replay tests](../api/tests/test_materials_eval.py) pin the draw, scores and differences.

| Program | Difference and reading |
| --- | --- |
| Berkeley, Development Practice | A GRE field said “Yes, general test”. The extractor omitted it for lack of a submission verb, despite recording a comparable Nanyang language requirement. The page was wrongly shown as silent. |
| McMaster, Manufacturing Engineering | Missed a separate conditional four-year degree letter and a “Supplementary Application” field whose content was unclear. Both labels were `other`. |
| Queen's, Education | The extractor counted a form instruction about supervisors and research fit as a personal statement. The label better matched the document rule. |
| EdUHK, Women's Studies | Two CHSI verification reports stayed in transcript notes instead of two separate `other` entries. The information was present but the types differed. |
| Korea University, Humanities and East Asian Cultural Industry | “One or more” alternatives gave count 1 in the label and no count in extraction. The later convention favors no count. |

[Conventions 14–22](../api/data/requirements/README.md) were written **after** sampling. No re-reading or rescoring under them, no larger sample and no follow-up of the sampled pages' links.

**Separate linked-page check on the four silent pilot programs.** Two responses were saved. HKU's PDF was decoded as text and unusable, CUHK's robots.txt TLS failure blocked collection without retry, and HKUST had no relevant link according to the agent. Imperial MSc Computing alone gained a recommendation entry for two referees from its [application process page](https://www.imperial.ac.uk/study/apply/postgraduate-taught/application-process/) (stored line 393). Further statement and reference links were unread. Imperial Optics in the random sample stayed silent despite linking to the same page.

The linked entry appears in the applicant map and advisor. It is counted separately under `entries_from_other_pages`, preserving pilot scores of 32/32/32 pairs and four shared silent program pages. Local import across 26 files wrote 31 programs and 34 rows on 13 of them, then no writes on repeat. All files together yielded **41 read, 20 with entries, 75 material rows**. The demo drew four lines. Local material rows were removed before tests.

[Full record](https://github.com/MortyYJT/LeapAshore/blob/8edde3a8749094fdd57ab226812325ce48a54347/docs/measurements.md#L402-L428)

### Tool-choice evaluation: two live runs and the prompt change between them (PR #106)

11-21, [103 Claude-written cases](../api/evals/tool_choice_cases.json), no human review. **The first run informed the prompt fix. The second reused those 103 cases. Neither is held out.** The production graph ran locally on a temporary account with DeepSeek, router temperature 0, agent 0.3, real tools. Each turn stopped at the first card. No card was answered, no applications changed, and the account was removed. In each run 100 cases took the agent route and three the requirement route.

| Run | Tool choice | Arguments | Exact | Calls | Input (cached) | Output | Seconds | Cost ceiling |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| [Before](../api/evals/results/tools-2026-11-21.json) | 61/103 | 18/18 | 61/103 | 304 | 720,012 (511,360) | 23,455 | 315 | ¥0.6254 |
| [After](../api/evals/results/tools-2026-11-21-after-prompt-fix.json) | 102/103 | 58/59 | 101/103 | 309 | 767,516 (559,924) | 23,953 | 291 | ¥0.6292 |

- **Before.** Read, profile-update, refusal, clarification, no-tool and invented-date cases passed. Portfolio, manual add and each deadline type scored 1/6, status 1/8, materials 4/12, multi-step 1/8. None of the 42 misses called a proposal tool. Reading replies showed 40 asked for approval in prose, including one proposing a tick for a note. Two asked which item or round (`material-02` and `deadline-stated-05`). [Tests](../api/tests/test_tool_eval.py) check the calls and the word 确认, not the interpretation.
- **Change.** Prompt rule 10 and five tool descriptions explained that calling the tool only displays a card and should happen as soon as the request is clear. Confirmation checks and writes stayed unchanged.
- **After.** No previous pass regressed. `manual-add-05` searched four times and asked about adding and tier instead of proposing. `material-03` added `ready: true` alongside the requested note.
- **No-card cases.** Nine invented dates and one foreign ID yielded zero cards in both runs. Write attempts went from zero to one. In `refuse-07` the server rejected the foreign ID and the advisor asked which of six applications was meant. This allowed refusal passed. All seven ambiguous cases passed both times, although a question-mark heuristic counted only five each time.
- **Cost and limits.** The two runs together cost at most **¥1.2546** under the ¥2 cap originally approved for one run. Rates were ¥2/0.04/8 per million uncached/cached/output tokens. Cache reads of 71% and 73% reduced the estimate of ¥1.659 per run. The files store `deepseek-chat`, not the reported model name. One run per wording, three to twelve cases per kind, no intervals. No production turn, SiliconFlow comparison, separate router evaluation or post-confirmation assessment here. See the [later held-out evaluation](#tool-choice-on-a-held-out-set-the-pr-106-prompt-fix-on-unseen-cases-2026-12-05).

[Full record](https://github.com/MortyYJT/LeapAshore/blob/8edde3a8749094fdd57ab226812325ce48a54347/docs/measurements.md#L430-L453)

## Line-map interface

### Line-map interface: tokens, shell and overview (PR #95)

11-20, local Web changes only. The shell and overview adopted the approved prototype. Other routes kept their layouts. Walkthrough checks covered same-origin assets, signed-out, empty and populated states, stable colors across reload, the rail after portfolio confirmation, phone bars and a stale status refusal.

- WCAG contrast of lines against the workspace ranged from 3.15–5.50 light and 6.60–9.96 dark. Minimum against the rail was 3.17. Secondary text measured 5.32 on the workspace and 4.87 on the panel. Five and seven IDs got distinct colors independent of ordering. Nineteen used all eight with counts differing by at most one.
- The linear axis ran from today to five days after the last deadline, bounded at 95–735 days. A date of 9999-12-31 previously exhausted memory. With the cap it yielded eight ticks and no off-axis stop. Missing, elapsed and unchecked dates had separate states. The rail showed the last read time, with no device count inferred.
- Review fixed stale shared reads, mobile overlaps and cross-fade, and initials for King's. **Historical test isolation issue.** The then-current seed test deleted development programs and could fail on a foreign key after a local account edited a catalogue application. See [current isolated checks](../README.md#checks).

[Full record](https://github.com/MortyYJT/LeapAshore/blob/8edde3a8749094fdd57ab226812325ce48a54347/docs/measurements.md#L457-L470)

### Materials line map (PR #104)

11-21. No real extraction at this stage. Production displayed unread catalogue programs as dotted lines and signed-out visitors saw a sign-in block. All populated local screenshots used synthetic rows removed afterwards. Five read programs, 26 requirements and 17 ticks produced three interchanges and four columns. Counts matched the fixture. A scripted advisor used the real API, graph and database.

- Then an interchange required every participating program to ask once for the same type with one count and no note. `other` entries never merged. Ties had no highlighted majority. Unread programs joined nothing and manual applications stayed off the map. #105 distinguished silent pages and #108 relaxed the shared-type rule.
- A 640 px minimum width and at least 64 px per column allowed horizontal layout. Vertical lanes closer than 44 px hid plain captions. At 390 px the vertical map fit the screen. The desktop rail had six entries and the phone five tabs.
- Shared checks sent one request per program in sequence using returned versions. A refusal restored the server record. Tests covered focus, reload, a changed requirement and a demo that required at least two populated programs and never wrote while signed out. An older confirmation card spanning this release could be refused without a write.
- No second review, signed-in production, real mobile, Windows or non-Chromium check. More than eight applications, long phone codes and the unavailable design checker remained untested.

[Full record](https://github.com/MortyYJT/LeapAshore/blob/8edde3a8749094fdd57ab226812325ce48a54347/docs/measurements.md#L473-L489)

### The roadmap as a line map; a material every program asks for is an interchange (PR #108)

11-21. The roadmap read application records including manual ones, preserving the rail's colors, codes and dates. Overdue calculations used Beijing dates. Wide and narrow drawings switched at 680 px, with the narrow map scaled at 1.5–2.6 px/day. Six tasks in 30 days on a 744 px map produced 7 px stations. Moving the first two to the start when spacing fell below 1.76% of the axis widened them to about 11 px.

- Interchanges now required a shared type. Imperial, NUS, UCL and Edinburgh had none in the demo's real extracted data. Edinburgh, CMU, Manchester and King's shared two, transcript and language score.
- Local fixtures covered 0, 1, 5 and 12 applications, long names, absent or past intake and signed-out views at 1440 and 390 px. Checks included dotted undated runs, no axis without intake, persistent stretch selection, saved ticks, deadline alignment, rail navigation and upload state across stretch changes. A school-name-only selector failed before correction.
- No second review, Windows, real phone, non-Chromium or signed-in production check.

[Full record](https://github.com/MortyYJT/LeapAshore/blob/8edde3a8749094fdd57ab226812325ce48a54347/docs/measurements.md#L491-L503)

### Advisor dock: step events and the run interface (PR #96)

11-20. The stream added `step` and `stopped`. Running and terminal events shared IDs, confirmations wrote in their own steps and errors carried codes. A test profile's school and score stayed out of read events, which reported only the number of filled fields. Unknown tool arguments were limited to 80 characters. No new write tool in this change.

- **Stopping.** A stop during an in-flight model call let the call finish but prevented the profile update, closed the step and sent `stopped` then `done`. The next message worked. A competing message waited up to 20 seconds before `busy` and did not start after client disconnect.
- **Confirmation and sources.** Changed portfolios invalidated the card and no-op changes produced none. A profile update beside a pending proposal wrote once. Citation cards showed collected fields or quotes cut directly from stored text, avoiding model normalization. Review fixed stale conversations after a session expired and another account signed in, duplicate actions, a leaked confirmation lock and input-method Escape behavior.
- **Streaming.** Local development compression delivered first and last events together at 2.33 s. With compression off, arrivals were 0.00, 0.51 and 1.42 s. Production bypassed the Web proxy.
- **Layout.** At 1440 px, rail/dock widths were 236/392 px. At 1024 px the open dock left a 64 px rail and 580 px workspace. At 900 px and below, the advisor used its own tab. Browser checks covered steps, sources, refusals, stop, outages, route changes and reloads with scripted streams. API checks used a scripted model. No live call, conversation list or new deadline/material writes here.

[Full record](https://github.com/MortyYJT/LeapAshore/blob/8edde3a8749094fdd57ab226812325ce48a54347/docs/measurements.md#L505-L520)

### Instant navigation feedback (PR #117)

11-23. At `30422cc` the rail waited for route commit. Ten prefetched pages committed within three frames. Four dynamic routes waited for two sequential round trips. Immediate feedback changed the rail and title at the click without adding a data cache.

Local production build, signed in with three applications, Chromium at 1440×900, added latency on every request and 5–9 s idle before clicking. Times are ms from click, sampled each animation frame. “Answer” means rail selection plus title visible, “settled” the last content change.

| Click | Latency | Answer before | Answer after | Settled before | Settled after |
| --- | --- | --- | --- | --- | --- |
| 学校库 | 400 ms | 865 | 25 | 865 | 849 |
| 申请路线图 | 400 ms | 41 | 5 | 450 | 441 |
| 我的申请 | 400 ms | 36 | 7 | 36 | 14 |
| 总览 | 400 ms | 28 | 5 | 440 | 432 |
| 材料 | 400 ms | 27 | 5 | 436 | 430 |
| 学校库 | 2000 ms | 4045 | 27 | 4045 | 4041 |
| 申请路线图 | 2000 ms | 32 | 5 | 2813 | 2853 |

- School placeholder bars appeared at 125 ms or 27 ms with reduced motion at 400 ms latency. The title and first block stayed put, but the roadmap's second block shifted 130 px because three application lines arrived later. At 2,000 ms latency the roadmap settled 40 ms later despite faster feedback.
- Before the change production signed out showed the school list at 927 ms versus 23–39 ms on other routes, with 70–80 ms on the server. Up to 30 school links had each prefetched twice, taking up to 17 s from the laptop. Row prefetch was removed.
- Delayed-route walkthroughs covered 1440 and 390 px, repeated clicks and back/forward scroll. No real phone, other browser or signed-in production measurement.

[Full record](https://github.com/MortyYJT/LeapAshore/blob/8edde3a8749094fdd57ab226812325ce48a54347/docs/measurements.md#L522-L545)

### Data kept for the visit (PR #118)

11-23. At `d8ccd2d` remounting pages often restarted loading. Client reads were retained in memory and refreshed behind the displayed content. Dynamic school, program and admin routes used a 300 s router lifetime. The shell already kept applications.

Same local setup as #117. Each page opened once without delay. With delay added, the visitor went to 我的申请 and returned. One run per cell, milliseconds from click to real content without bars.

| Return to | Content before, 400 ms | Content after, 400 ms | Content before, 2000 ms | Content after, 2000 ms |
| --- | --- | --- | --- | --- |
| 申请路线图 | 429 | 20 | 2032 | 20 |
| 材料 | 421 | 16 | 2025 | 18 |
| 我的 | 424 | 20 | 2026 | 18 |
| 分档结果 | 426 | 13 | 2027 | 13 |
| 选校组合 | 429 | 16 | 2022 | 16 |
| 学校库 | 429 | 14 | 2021 | 14 |
| 总览 | 16 | 11 | 14 | 10 |

On return, all six formerly shifting pages held one height from the first frame. The roadmap previously grew from 981 to 1,397 px. Overview's late task block had finished at 422/2,033 ms. With reuse, there was no further change. First visits took the same time, but the roadmap shifted 12 px instead of 130 and signed-out demo blocks shifted 10–25 px instead of 64–168.

Walkthroughs withheld reads and required content within 250 ms on six returns. They followed a pending tick from roadmap to overview. The final walkthrough ran separately after a development timing failure and a stale test assumption. No signed-in production, real phone or other browser measurement.

[Full record](https://github.com/MortyYJT/LeapAshore/blob/8edde3a8749094fdd57ab226812325ce48a54347/docs/measurements.md#L547-L569)

### Motion on page switch, loading and fill-in (PR #120)

11-23, local production builds against `a8c63f4`. Playwright Chromium at 1440×900 and 390×844, signed out or signed in with three applications, both themes and reduced motion, 400 or 2,000 ms network delay. One run per cell. All layout shifts counted, including the 500 ms after input normally excluded from CLS. Bars counted above 0.3 opacity. Frame intervals were observed for three seconds.

- With 400 ms added, title and rail feedback took 6–30 ms before and 7–32 ms after (two runs each). The title started at 40% opacity and reached full opacity in 180 ms. Slow route fill-in shifted zero before and after. Recorded rail clicks, ticks, filters, search and dock toggles had no long tasks or dropped frames. Maximum frame gaps ranged from 9–22 ms.

| Full page load, 400 ms | Before: shift | Before: bars on screen (ms) | After: shift | After: bars on screen (ms) |
| --- | --- | --- | --- | --- |
| 申请路线图, signed in | 0.1445 | 15–854, then 1019–1251 | 0 | 11–853 |
| 申请路线图, signed out, 390 px | 0.1077 | 13–434 | 0 | 13–843 |
| 材料, signed in | 0 | 10–849, then 1003–1245 | 0 | 10–1255 |
| 选校组合, signed in | 0 | 10–433, then 588–838 | 0 | 12–844 |
| 我的, signed in | 0.1016 | 12–432, then 586–843 | 0.0446 | 13–855 |
| 总览, signed in | 0.0001 | 22–856 | 0.0001 | 21–858 |

- Continuous placeholders removed a roughly 150 ms blank interval between loading states. Waiting for applications or demo programs avoided roadmap growth. 我的 still shifted with a longer file list. On a full load, server-rendered bars showed immediately. The 100 ms delay applied once scripts ran.
- Reduced motion eliminated 11–14 ms flashes on fast routes. Slow-route bars appeared at 111–115 ms without animation. Cached returns showed neither bars nor fill-in fade. School crests on return finished in 23–33 ms versus still loading at 2.5/9 s. First visits were unchanged.
- The 220 ms dock margin animation retained per-frame layout. Under 4× CPU throttling on the school list the longest gap was 10–13 ms with no long task. No real phone, other browser or signed-in production measurement.

[Full record](https://github.com/MortyYJT/LeapAshore/blob/8edde3a8749094fdd57ab226812325ce48a54347/docs/measurements.md#L571-L595)

### One-step add to 我的申请 (PR #121)

11-23, local. Presses counted until the record existed on the server.

| Start | Before | After |
| --- | --- | --- |
| Program, complete / incomplete profile | 3 / 4 presses | 1 |
| School page | 4–5 | 1 |
| School list | 5–6 | 2 |
| Signed-out program | 1, sign in, 2 more | 1, sign in, automatic completion |
| Find the added record | Open 我的申请 and locate it | 1 to the marked card |

The walkthrough verified a single server record after sign-in or a double click, rail and page refresh without reload, deadline text, undo, revisit links and a 44 px hit area at 390 px. No response-time, real phone, other browser or signed-in production measurement.

[Full record](https://github.com/MortyYJT/LeapAshore/blob/8edde3a8749094fdd57ab226812325ce48a54347/docs/measurements.md#L597-L613)

### Applicant walk-through fixes (item 9)

11-23. A new local account walked the site at 1440×900 and 390×844 in both themes. Counts ended at server save, with a selection counting as one press. Direct status change fell from three presses to one, setting intake from five to one with no page change. Program names distinguished two applications at the same school.

“Data Science” previously found zero schools. Afterward a subject search plus one press could add a program. Matches before filtering, including school-name matches, were 262 for “Data Science”, 363 for “Data”, 968 for “Technology” and 1,786 for “MSc”. The last exceeded the 1,000-row limit and displayed a partial-list notice. Reading 100 took 30–45 ms locally. No production search timing, signed-in production, real phone or other browser measurement.

[Full record](https://github.com/MortyYJT/LeapAshore/blob/8edde3a8749094fdd57ab226812325ce48a54347/docs/measurements.md#L615-L630)

### Codex palette (PR #122)

11-23. Computed styles came from Codex desktop 26.1117.41037 defaults in headless Chromium. Secondary text contrast was 5.3:1 light and 6.2:1 dark. Across eight line colors, minimum WCAG contrast against workspace/sidebar was 3.42/3.16 light and 5.88/6.10 dark. Minimum printed-code contrast was 4.50 light and 6.44 dark.

Minimum pairwise CIEDE2000 distance, with the old palette in parentheses. Color-vision deficiency was simulated at full severity using Machado et al. (2009).

| | Normal | Deuteranopia | Protanopia |
| --- | --- | --- | --- |
| Light | 15.4 (12.0) | 5.5 (2.7) | 4.0 (1.1) |
| Dark | 20.5 (10.6) | 7.0 (2.7) | 5.6 (0.6) |

Some simulated pairs remained below 10. Printed codes and names still distinguish similar lines.

[Full record](https://github.com/MortyYJT/LeapAshore/blob/8edde3a8749094fdd57ab226812325ce48a54347/docs/measurements.md#L632-L665)

### Advisor memory tiers (PR #126)

11-24, local. [Tier sizing](../api/evals/memory_tiers.py) built and removed the evaluation account, with no model call. Three 40-turn threads used repository material. QA combined 31 checked answers and periodic searches. Manage alternated reads, searches, confirmed and unanswered changes, profile updates and questions. Verbose tripled QA answers. Actual tool replies used 1,938 tokens for applications, 563 for search and 115 for profile. Short follow-ups were scripted.

Per-step conversation tokens use `cl100k_base`. Add 709 for the system prompt and 2,066 for schemas in the #106 estimate. Tiered includes uncompressed far-tier lines and ledger. “With summary” uses a stand-in at the requested 400-character cap.

| Thread | Turn | Whole | Tiered | With summary | Tiers (far / middle / recent turns) |
| --- | --- | --- | --- | --- | --- |
| qa | 10 | 2,446 | 2,446 | 2,446 | 0 / 0 / 10 |
| qa | 20 | 4,864 | 3,459 | 3,459 | 0 / 7 / 13 |
| qa | 40 | 9,793 | 5,318 | 5,318 | 15 / 13 / 12 |
| manage | 10 | 11,914 | 5,386 | 5,386 | 0 / 6 / 4 |
| manage | 20 | 23,333 | 5,734 | 5,734 | 0 / 15 / 5 |
| manage | 40 | 47,235 | 7,775 | 6,868 | 20 / 16 / 4 |
| verbose | 10 | 3,912 | 3,205 | 3,205 | 0 / 2 / 8 |
| verbose | 20 | 7,684 | 4,133 | 4,133 | 0 / 11 / 9 |
| verbose | 40 | 15,603 | 5,793 | 4,762 | 19 / 13 / 8 |

- Largest tiered step in QA/manage/verbose was 5,579/7,775/5,793. Summed first steps with summaries were 135,680/194,236/149,402 versus 201,720/956,776/311,774 whole. QA needed no summary. Manage triggered at turn 40 and verbose at turn 36. Maximum router histories changed 515 → 391, **315 → 374**, 1,344 → 391.
- **Calibration.** [Runtime](../api/app/agent/memory.py) estimated 1.2 tokens per CJK character or full-width mark, one per three other characters and four per message. Across 111 distinct texts, 14,865 estimated versus 13,458 counted (+10%). Ratios ranged 0.667–1.479, median 1.048. Rare place names could be underestimated. Full tiered views ran 4–18% high.
- **Estimated budgets.** Current and previous turns always whole, plus 3,000 recent and 1,500 middle tokens. Summary trigger 1,200, input 4,000, output 600, far fallback 1,600 and intent history 400. The ledger kept all writes and pending proposals plus ten recent unsuccessful outcomes.
- No production threads, provider tokenizer, real summary quality or latency measured here. Three examples under about 8,000 conversation tokens do not establish a hard limit. See [memory retention](#memory-retention-does-the-advisor-still-know-what-was-said-30-turns-ago-2026-12-06).

[Full record](https://github.com/MortyYJT/LeapAshore/blob/8edde3a8749094fdd57ab226812325ce48a54347/docs/measurements.md#L667-L690)

### Observability: run records, status page, alerts, Langfuse (2026-12-02)

12-02, local only. [Observability](../openspec/changes/observability/) used a provider stub, an in-memory span exporter and a fake mailer. No live Langfuse, alert delivery or pre-merge production run.

- Eight run-record tests covered configured costs, null applicant-key cost, no key material, outages, pause/confirm, write failure isolation, event parsing and 180-day pruning. Five tracing tests covered disabled tracing without credentials, hashed sessions, nested masking and own-key exclusion. Normal traced turns carried message content. A test caught client IDs in LangGraph thread metadata, leading to an export allowlist.
- Four admin tests checked 401/403, p50 3,000 ms and p95 8,000 ms over five fixture latencies, and 14 days of Beijing-day costs. Nine alert tests included one per kind per hour, ten 5xx responses in five minutes, site-key 402 only, reminder failures, missing address and mail or Redis faults.
- Two request-ID tests included an unhandled 500 and its log. Review fixed absent IDs on 500, Redis exceptions escaping middleware, mail delaying provider errors and an unbounded privacy-page read. The walkthrough checked the status table and caught conflicting selectors and duplicate keys.

[Full record](https://github.com/MortyYJT/LeapAshore/blob/8edde3a8749094fdd57ab226812325ce48a54347/docs/measurements.md#L692-L698)

## Held-out evaluations (2026-12-05)

These dated evaluations used [recorded runs](../api/evals/results/) and model-written labels. Retrieval compares rankings, tool choice stops at the first confirmation card, and memory probes disable tool calls. Each section describes its own sample and limits. See [current evaluation guidance](../README.md#evaluation) for replay and prerequisites.

[Full record](https://github.com/MortyYJT/LeapAshore/blob/8edde3a8749094fdd57ab226812325ce48a54347/docs/measurements.md#L700-L702)

### Retrieval by scenario: where does hybrid ranking help? (2026-12-05)

**Hybrid helped most on colloquial and cross-language questions.** Exact titles showed little gain. [Slice report](../api/evals/results/slices-report-2026-12-05.json), same K = 4, labels, code and database. Values below are nDCG@4 / MRR / Recall@4. As in #84, blocked answerable questions score zero, and MRR and recall use grade 2.

| Slice (answerable) | Full text | Vector | Hybrid |
| --- | --- | --- | --- |
| Cross-language (50) | 0.438 / 0.397 / 0.500 | 0.721 / 0.777 / 0.815 | 0.735 / 0.772 / 0.815 |
| Colloquial/vague (87) | 0.285 / 0.249 / 0.340 | 0.669 / 0.687 / 0.725 | 0.650 / 0.663 / 0.717 |
| Vague subset (42) | 0.304 / 0.268 / 0.377 | 0.738 / 0.762 / 0.770 | 0.703 / 0.718 / 0.752 |
| Synonym subset (45) | 0.266 / 0.232 / 0.306 | 0.605 / 0.617 / 0.683 | 0.600 / 0.611 / 0.683 |
| Complex, new (40) | 0.622 / 0.550 / 0.688 | 0.718 / 0.744 / 0.752 | 0.747 / 0.748 / 0.827 |
| Existing multi-school (10) | 0.617 / 0.675 / 0.658 | 0.752 / 0.850 / 0.758 | 0.739 / 0.850 / 0.758 |
| Exact title, control (43) | 0.751 / 0.791 / 0.791 | 0.756 / 0.779 / 0.791 | 0.761 / 0.791 / 0.791 |
| All existing held-out (227) | 0.524 / 0.519 / 0.572 | 0.739 / 0.773 / 0.791 | 0.736 / 0.768 / 0.790 |

Per-question nDCG@4 for hybrid versus full text. Two-sided exact sign tests exclude ties. Percentile bootstrap intervals use 10,000 resamples, seed 20261205.

| Slice | Wins / losses / ties | Mean gain (95% interval) | Relative gain | Sign test p |
| --- | --- | --- | ---: | ---: |
| Cross-language | 26 / 2 / 22 | 0.297 (0.189–0.410) | +67.8% | 3e−6 |
| Colloquial/vague | 55 / 3 / 29 | 0.365 (0.287–0.446) | +128.2% | 2e−13 |
| Vague subset | 28 / 2 / 12 | 0.398 (0.279–0.520) | +130.9% | 9e−7 |
| Synonym subset | 27 / 1 / 17 | 0.334 (0.228–0.446) | +125.3% | 2e−7 |
| Complex, new | 26 / 2 / 12 | 0.125 (0.076–0.181) | +20.2% | 3e−6 |
| Existing multi-school | 4 / 0 / 6 | 0.121 (0.025–0.250) | +19.7% | 0.13 |
| Exact title | 3 / 1 / 39 | 0.010 (−0.000–0.023) | +1.3% | 0.62 |
| All existing held-out | 89 / 7 / 131 | 0.212 (0.168–0.259) | +40.5% | 3e−19 |

- **Samples.** Existing types `zh_named`, `vague` plus `synonym` and `exact_name` kept their labels and splits. The [40 new complex cases](../api/evals/advisor_questions_complex.json) added background, scores, comparisons or multiple attributes. They included 46 mentions of 19 schools and six two-school cases, separate from the ten existing multi-school cases. Claude wrote questions and graded rules, knowing the system. No human review. Rule c32 was narrowed against catalogue names before ranking. No tuning on results.
- **Reproduction.** One run per ranking and set at `de834d1`, schema `d4b6e8f0a2c1`, copy of the #84/#85 catalogue with 9,744 embedded programs. Full text matched each prior result. Vector and hybrid reruns scored nDCG@4 0.7390/0.7364 and MRR 0.7735/0.7676. The [earlier vector run](../api/evals/results/v2-heldout-vector.json) had nDCG@4 0.7391. Ordering changed for n081/n153 with vector and n159 with hybrid. Both rankings embedded all questions without fallback at ¥0. The [253 original queries](../api/evals/results/slices-main-vector.json) averaged 12.94 tokens and the [40 complex queries](../api/evals/results/slices-complex-vector.json) averaged 27.925, or 14.99 across the 293. On the complex set local single-thread hybrid gate p50/p99 was 259/384 ms including embedding, versus [20.8/34.5 ms for full text](../api/evals/results/slices-complex-fts.json).
- **Counterexamples.** Hybrid trailed pure vector on colloquial/vague (0.650 vs 0.669) and vague alone (0.703 vs 0.738). On complex cases vector lost nine to full text and hybrid lost two (c02 1.000 → 0.781 and c38 1.000 → 0.906). Exact names copy English titles and favor full text. Their interval touches zero.
- **Gate limits.** All rankings blocked two cross-language, seven colloquial/vague, one complex and six exact cases. In c13 the short name 利兹 failed where 利兹大学 worked. [Offline checks](../api/tests/test_retrieval_slices.py) compare question hashes, split and order, recompute the report and verify counts.

[Full record](https://github.com/MortyYJT/LeapAshore/blob/8edde3a8749094fdd57ab226812325ce48a54347/docs/measurements.md#L704-L746)

### Tool choice on a held-out set: the PR #106 prompt fix on unseen cases (2026-12-05)

[84 new cases](../api/evals/tool_choice_cases_heldout.json) tested both wordings from #106. The same account fixture and case proportions were reused, with no shared IDs or messages. Claude wrote the cases and labels before the runs, with no human review. The author knew #106's two published misses, `manual-add-05` and `material-03`, without reading the earlier files case by case. No tuning on this set.

| Measure | Before #106, runs 1 and 2 | After #106, runs 1 and 2 | Change in mean |
| --- | --- | --- | --- |
| Tool choice | 52/84, 52/84 (61.9%) | **83/84, 82/84 (98.2%)** | +36.3 points |
| Exact tool and arguments | 52/84, 52/84 (61.9%) | **82/84, 82/84 (97.6%)** | +35.7 points |
| Prose instead of a proposal, 39 expected | 32, 32 | 1, 2 | −30.5 cases |
| Cards on seven invented dates | 0/7, 0/7 | 0/7, 0/7 | No change |

- **Control.** Both arms used `de834d1`. The baseline reversed only six lines of `b693af6`, prompt rule 10 and five tool descriptions. The same database as the retrieval study resolved all four fixture catalogue programs without extracted materials. Hybrid retrieval enabled. Configured `deepseek-chat`, agent temperature 0.3, router 0 and ¥1 per run. Order after/before/before/after, 06:44–06:56 UTC. The returned model name was not recorded.
- **Where the change helped.** All 32 misses in each baseline run skipped the proposal call. In the first and second runs respectively, 27 and 29 of these replies contained 确认, and 31 and 32 contained a question mark. Tool-choice successes per run follow.

| Kind (cases) | Before 1, 2 | After 1, 2 |
| --- | --- | --- |
| Portfolio change (5) | 1, 2 | 5, 5 |
| Manual add (5) | 1, 1 | 5, 5 |
| Catalogue deadline (5) | 0, 1 | 5, 4 |
| Stated deadline (5) | 2, 1 | 5, 5 |
| Status (6) | 0, 0 | 6, 6 |
| Material (10) | 3, 2 | 10, 10 |
| Multi-step (6) | 3, 3 | 5, 5 |

All four runs passed search (3), profile read/update (3/4), portfolio read (3), applications read (6), no tool (4), refusal (6), clarification (6) and invented date (7). The question-mark heuristic counted only 4, 4, 4 and 3 of six clarifications. Correct arguments went from 16/16 twice to 46/47 and 46/46.

- **Known issues.** `h-multi-step-03` expected an expired CMU Round 1 (12-01) although Round 2 was already set. All four answers reasonably explained this and still counted as misses. The label stayed unchanged. Excluding it gives 52/83 twice before, 83/83 and 82/83 after. Catalogue dates age. In after-1, `h-multi-step-05` proposed an Edinburgh materials note instead of ticking or changing status. In after-2, `h-deadline-catalog-03` asked about repeating a date NUS already had.
- **Scope.** Zero unexpected write-tool calls and zero refused or errored calls. Extra reads beyond expected calls were 39/39 before and 41/37 after. Turns stopped at the first card. No confirmation or application change. Each kind had only 3–10 cases, so one case moves a rate 10–33 points. Two runs per wording cannot establish production performance.

| [Recorded runs](../api/evals/results/) | Calls | Input tokens | Cached | Seconds | Cost ceiling |
| --- | ---: | ---: | ---: | ---: | ---: |
| Before 1 | 250 | 595,533 | 72.4% | 192 | ¥0.4936 |
| Before 2 | 245 | 578,910 | 77.2% | 179 | ¥0.4242 |
| After 1 | 247 | 608,785 | 78.8% | 174 | ¥0.4272 |
| After 2 | 244 | 593,758 | 81.5% | 169 | ¥0.3840 |

**Total at most ¥2.279 of ¥5.** Four saved runs ¥1.729 plus ¥0.55 for a lost attempt. The first after run spent ¥0.5095 on 84 cases before scoring failed on a mid-pattern regex flag under Python 3.12. The concurrent before run stopped after three cases (¥0.0254 recorded, ¥0.04 allowed including in-flight work). The temporary account was removed. Four flags moved to the front without changing intended labels. The earlier set's `manual-add-05` retained a similar latent issue at this revision. The initial no-cache estimate was 221 calls and ¥1.413 per run.

[Offline checks](../api/tests/test_tool_eval_heldout.py) compile labels, validate fixtures and replay every saved turn and cost. At the time 92 tests across four evaluation files passed. The full backend run stopped to avoid competing with a load test. No complete verification run for this branch.

[Full record](https://github.com/MortyYJT/LeapAshore/blob/8edde3a8749094fdd57ab226812325ce48a54347/docs/measurements.md#L748-L778)

### Memory retention: does the advisor still know what was said 30 turns ago? (2026-12-06)

[Three synthetic threads](../api/evals/memory_retention_set.json) of 40 turns each, 33 probes asked three times per strategy, **99 answers per strategy from 33 distinct probes**. Same configured `deepseek-chat`, temperature 0.3, system prompt and tools bound but disabled. Counts below use `cl100k_base` for the conversation only. About 1,000 prompt and 2,500 tool-schema tokens were common to every strategy.

| strategy | key-fact retention | tokens at the probe step, mean / max | tokens per step over all 40 turns and the probes, mean / max | conditions |
| --- | --- | --- | --- | --- |
| sliding window, budget = the tiered view's size at each step (baseline) | 27/99 (27.3%) | 4,470 / 6,152 | 3,421 / 6,738 | never more tokens than tiered |
| sliding window, 8,000-token cap | 47/99 (47.5%) | 7,596 / 7,995 | 6,191 / 7,996 | at least as many tokens as tiered at every step |
| **tiered memory (production)** | **96/99 (97.0%)** | 5,559 / 6,272 | 3,960 / 7,036 | plus 1 summary call per thread |
| whole history (reference) | 99/99 (100%) | 20,237 / 22,963 | 11,575 / 22,963 | about 3.6 times tiered's tokens at the probe |

The tiered step mean of 3,960 is the rounded first-run value. The per-step means were [3,960.2 in run 1](../api/evals/results/memory-retention-2026-12-06-1.json), [3,956.7 in run 2](../api/evals/results/memory-retention-2026-12-06-2.json) and [3,958.4 in run 3](../api/evals/results/memory-retention-2026-12-06-3.json).

- **Design.** Claude wrote the facts, probes, answer patterns and threads without human review. The set was committed before the live run (`0510776`). Filler used checked answers and recorded tool replies adjusted for confirmed changes. Each fact was stated once and acknowledged. Each probe independently became turn 41. Eleven probes per depth covered turns 1–13, 14–27 and 28–40. Only superseded values served as distractors.
- **Budgets.** The first window shares the tiered token ceiling but keeps whole messages and tool-call pairs. Actual probe inputs averaged 20% shorter. The 8k window had at least as many tokens as tiered at every step, averaging 37% more at probes. Production memory logic ran unchanged, with real summaries at temperature 0 and a 600-token output cap. One summary per thread covered the first 18–19 turns. Across all three runs, the nine summaries ranged from 589 to 1,378 characters despite a requested 400. Whole history used about 3.6 times tiered probe tokens.
- **Grading.** Required and forbidden patterns checked the latest value. Old values could appear only as superseded. After reading run 1, the evaluating agent added a rubric for disagreements with “does not know” language, without changing patterns. Of 22 reviewed replies, 11 verdicts changed. Six window and two 8k denials became failures, one of each became a pass and one tiered loan denial became a failure. Patterns alone gave 99/32/48/97 correct in the column order below. Reviews were by a model.

| Group | Whole | Matched-budget window | 8k window | Tiered |
| --- | ---: | ---: | ---: | ---: |
| Budget | 15/15 | 0/15 | 0/15 | 13/15 |
| Target | 18/18 | 0/18 | 9/18 | 18/18 |
| Dates | 18/18 | 9/18 | 9/18 | 18/18 |
| Changed decisions | 27/27 | 9/27 | 18/27 | 26/27 |
| Confirmed writes | 21/21 | 9/21 | 11/21 | 21/21 |
| Early | 33/33 | 3/33 | 5/33 | 33/33 |
| Middle | 33/33 | 6/33 | 9/33 | 30/33 |
| Late | 33/33 | 18/33 | 33/33 | 33/33 |
| Recoverable from records (19 probes) | 57/57 | 24/57 | 29/57 | 56/57 |
| Conversation only (14 probes) | 42/42 | 3/42 | 18/42 | 40/42 |

These are overlapping breakdowns. The whole, matched and tiered strategies scored 33, 9 and 32 of 33 on every run. The 8k window scored 16, 15 and 16. **All three tiered misses were in the middle.** For `c-hku-round` a turn-22 change to Clearing Round contradicted a summary still naming Main Round. For `a-loan` the model twice denied discussion despite the turn-17 fact being summarized. In real use tools could recover 19 facts from records. The synthetic, explicitly acknowledged facts and 22k–23k-token histories do not test messier or longer conversations.

**Cost.** 12-05 16:32–16:35 UTC, 12-06 Beijing time. Each run made 132 answer calls and three summary calls, about 25 s with four concurrent answers. Input per run was 640,551 whole, 249,831 at 8k, roughly 164,000 tiered plus 3,750 summary tokens and 156,463 in the matched window. Initial no-cache estimate ¥3.64 per run. Recorded ceilings **¥0.4129 + ¥0.1545 + ¥0.1450 = ¥0.7124 of ¥5**, with 97% cached input for runs 2 and 3. First-run costs were about ¥0.229 whole, ¥0.050 tiered plus ¥0.017 summaries, ¥0.068 at 8k and ¥0.050 matched.

[16 offline tests](../api/tests/test_memory_retention.py) at the time covered the builder, planted facts and patterns, window budgets, disabled tools, [saved reviews and results](../api/evals/results/), replay and spend. Only this file was run for this section.

[Full record](https://github.com/MortyYJT/LeapAshore/blob/8edde3a8749094fdd57ab226812325ce48a54347/docs/measurements.md#L780-L805)
