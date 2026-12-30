// The portfolio draft (spec application-portfolio): what the applicant has added on the result page and
// edited on /portfolio but not yet confirmed. It lives in session storage, so it survives moving between
// those two pages and nothing reaches the server until the confirm action writes it whole. Leaving
// without confirming changes nothing on the server, which is the spec's own scenario.

import type { AuthState } from "./auth.ts";
import type { PortfolioProgram } from "./programs-source.ts";
import type { ApplicationStatus, PortfolioItem, PortfolioTier } from "./types.ts";

export const DRAFT_KEY = "leapashore-portfolio-draft";
/** The saved rows the stored draft was first made from; see `writeDraft`. */
export const DRAFT_BASE_KEY = "leapashore-portfolio-draft-base";
const DRAFT_OWNER_KEY = "leapashore-portfolio-draft-owner";

/** Only an explicit no-login configuration is anonymous. An unanswered session is not a sign-out. */
export function draftOwner(state: AuthState | null): string | null | undefined {
  if (!state) return undefined;
  if (state.account?.id) return `account:${state.account.id}`;
  return state.authEnabled === false ? "anonymous" : null;
}

/** A different tab can end the session without clearing this tab's storage. Never adopt legacy rows. */
export function discardForeignDraft(storage: Storage, owner: string | null | undefined): void {
  if (owner !== undefined && (!owner || owner !== storage.getItem(DRAFT_OWNER_KEY))) clearDraft(storage);
}

/** One saved portfolio row as it was read: what `PUT /api/applications` takes in `base`. */
export interface BaseRow {
  id: string;
  version: number;
}

/** The base a replacement built from these saved items states. Items the server never stored have none. */
export function baseOf(saved: PortfolioItem[]): BaseRow[] {
  return saved.flatMap((row) =>
    row.rowId !== undefined && row.version !== undefined ? [{ id: row.rowId, version: row.version }] : [],
  );
}

const TIERS: readonly PortfolioTier[] = ["冲", "稳", "保"];
const STATUSES: readonly ApplicationStatus[] = [
  "considering", "applying", "submitted", "offered", "rejected", "excluded",
];

export interface DraftAddition {
  programSlug: string;
  program: PortfolioProgram | null;
  tier: PortfolioTier;
  /** True when the system did not tier the program and the band is the applicant's own pick. */
  needsReview: boolean;
}

export function addToDraft(draft: PortfolioItem[], addition: DraftAddition): PortfolioItem[] {
  const existing = draft.find((row) => row.programSlug === addition.programSlug);
  if (existing) {
    return draft.map((row) =>
      row.programSlug === addition.programSlug
        ? { ...row, tier: addition.tier, needsReview: addition.needsReview }
        : row,
    );
  }
  return [
    ...draft,
    {
      programSlug: addition.programSlug,
      program: addition.program,
      tier: addition.tier,
      needsReview: addition.needsReview,
      confirmed: true,
      isPrimary: false,
      status: "considering",
    },
  ];
}

export function removeFromDraft(draft: PortfolioItem[], programSlug: string): PortfolioItem[] {
  return draft.filter((row) => row.programSlug !== programSlug);
}

/** Mark one program as the first choice, or none with `null`. At most one row is ever marked. */
export function setPrimary(draft: PortfolioItem[], programSlug: string | null): PortfolioItem[] {
  return draft.map((row) => ({ ...row, isPrimary: row.programSlug === programSlug }));
}

export function setStatus(draft: PortfolioItem[], programSlug: string, status: ApplicationStatus): PortfolioItem[] {
  return draft.map((row) => (row.programSlug === programSlug ? { ...row, status } : row));
}

function signature(rows: PortfolioItem[]): string {
  return JSON.stringify(
    rows
      .map((r) => [r.programSlug, r.tier, r.status ?? "considering", r.isPrimary ?? false, r.needsReview ?? false])
      .sort((a, b) => String(a[0]).localeCompare(String(b[0]))),
  );
}

function rowSignature(row: PortfolioItem): string {
  return JSON.stringify([row.tier, row.status ?? "considering", row.isPrimary ?? false, row.needsReview ?? false]);
}

/**
 * What confirming `mine` would do to the portfolio `theirs`, as program slugs: add (`onlyMine`),
 * remove (`onlyTheirs`), or put a row both hold back to what the draft says (`changed`). Shown after
 * a refused confirm, so keeping the draft is a choice made knowing all three.
 */
export function draftDifferences(
  mine: PortfolioItem[],
  theirs: PortfolioItem[],
): { onlyMine: string[]; onlyTheirs: string[]; changed: string[] } {
  const stored = new Map(theirs.map((row) => [row.programSlug, row]));
  const drafted = new Set(mine.map((row) => row.programSlug));
  return {
    onlyMine: mine.filter((row) => !stored.has(row.programSlug)).map((row) => row.programSlug),
    onlyTheirs: theirs.filter((row) => !drafted.has(row.programSlug)).map((row) => row.programSlug),
    changed: mine
      .filter((row) => stored.has(row.programSlug) && rowSignature(stored.get(row.programSlug)!) !== rowSignature(row))
      .map((row) => row.programSlug),
  };
}

/** Whether confirming the draft would change the saved portfolio. Row order is not a change. */
export function draftChanged(draft: PortfolioItem[], saved: PortfolioItem[]): boolean {
  return signature(draft) !== signature(saved);
}

function isItem(value: unknown): value is PortfolioItem {
  const row = value as Partial<PortfolioItem> | null;
  return (
    typeof row?.programSlug === "string" &&
    TIERS.includes(row.tier as PortfolioTier) &&
    (row.status === undefined || STATUSES.includes(row.status))
  );
}

/** The stored draft, or null when there is none or the stored copy cannot be read. */
export function readDraft(storage: Storage, owner: string): PortfolioItem[] | null {
  if (owner !== storage.getItem(DRAFT_OWNER_KEY)) return null;
  const raw = storage.getItem(DRAFT_KEY);
  if (raw === null) return null;
  try {
    const parsed: unknown = JSON.parse(raw);
    return Array.isArray(parsed) && parsed.every(isItem) ? parsed : null;
  } catch {
    return null;
  }
}

/**
 * Store the draft, and with the first write the saved portfolio it was made from.
 *
 * The base is what the confirm action sends so the server can refuse a draft made from a portfolio
 * another device has since changed. It is recorded once per draft and kept until `clearDraft`: the
 * draft outlives a page load, and a page that read the newer portfolio and then stated it as the
 * base would overwrite the other device's change without either side being told.
 */
export function writeDraft(storage: Storage, draft: PortfolioItem[], saved: PortfolioItem[] | null, owner: string): void {
  discardForeignDraft(storage, owner);
  storage.setItem(DRAFT_OWNER_KEY, owner);
  // A page whose read of the portfolio failed starts its draft from nothing, and says so: an empty
  // base is refused by the server when a portfolio does exist, where a base taken later from a fresh
  // read would let the draft replace it unseen.
  if (storage.getItem(DRAFT_BASE_KEY) === null) writeDraftBase(storage, baseOf(saved ?? []), owner);
  storage.setItem(DRAFT_KEY, JSON.stringify(draft));
}

/** The saved rows the stored draft was made from, or null when that was never recorded. */
export function readDraftBase(storage: Storage, owner: string): BaseRow[] | null {
  if (owner !== storage.getItem(DRAFT_OWNER_KEY)) return null;
  const raw = storage.getItem(DRAFT_BASE_KEY);
  if (raw === null) return null;
  try {
    const parsed: unknown = JSON.parse(raw);
    const valid =
      Array.isArray(parsed) &&
      parsed.every((row) => typeof row?.id === "string" && typeof row?.version === "number");
    return valid ? (parsed as BaseRow[]) : null;
  } catch {
    return null;
  }
}

/** Restate the base, after a refused confirm showed the applicant the portfolio the server holds. */
export function writeDraftBase(storage: Storage, base: BaseRow[], owner: string): void {
  if (owner !== storage.getItem(DRAFT_OWNER_KEY)) return;
  storage.setItem(DRAFT_BASE_KEY, JSON.stringify(base));
}

/** Logout clears the entire tab. A late confirm must only clear the draft it belongs to. */
export function clearDraft(storage: Storage, owner?: string): void {
  if (owner !== undefined && owner !== storage.getItem(DRAFT_OWNER_KEY)) return;
  storage.removeItem(DRAFT_KEY);
  storage.removeItem(DRAFT_BASE_KEY);
  storage.removeItem(DRAFT_OWNER_KEY);
}

/**
 * The draft a page should hold, given the draft it holds, the one stored for this tab, and the
 * saved portfolio as last read (which may be the value kept from earlier in the visit, with a fresh
 * read on its way). `previous` is the saved portfolio the page saw the last time it asked.
 *
 * - A draft stored for this tab is the applicant's edit: it is taken as it is and never replaced by
 *   a read.
 * - Without one, the draft is the saved portfolio, and it follows the saved portfolio only when a
 *   read brings a different one. So a page opened from the kept value shows the server's rows as
 *   soon as they arrive, and the first edit is made on, and based on, those. A read that starts, or
 *   fails and keeps the old value, changes nothing: after a confirm the page holds what it confirmed.
 * - Before anything has been read there is no draft yet; a read that failed leaves an empty one.
 */
export function followSaved(
  current: PortfolioItem[] | null,
  stored: PortfolioItem[] | null,
  saved: PortfolioItem[] | null,
  loading: boolean,
  previous: PortfolioItem[] | null = null,
): PortfolioItem[] | null {
  if (current === null) {
    if (stored) return stored;
    if (saved === null) return loading ? null : [];
    return saved;
  }
  if (stored || saved === null || saved === previous) return current;
  return saved;
}
