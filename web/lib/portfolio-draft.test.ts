import assert from "node:assert/strict";
import { test } from "node:test";

import {
  DRAFT_BASE_KEY,
  DRAFT_KEY,
  addToDraft,
  clearDraft,
  discardForeignDraft,
  draftOwner,
  draftChanged,
  draftDifferences,
  readDraft,
  readDraftBase,
  removeFromDraft,
  setPrimary,
  setStatus,
  writeDraft,
  writeDraftBase,
} from "./portfolio-draft.ts";
import type { PortfolioItem } from "./types.ts";

const item = (slug: string, overrides: Partial<PortfolioItem> = {}): PortfolioItem => ({
  programSlug: slug,
  program: { university: "悉尼大学", nameEn: slug },
  tier: "稳",
  confirmed: true,
  needsReview: false,
  isPrimary: false,
  status: "considering",
  ...overrides,
});

/** A stand-in for `sessionStorage`. */
function memoryStorage(): Storage {
  const data = new Map<string, string>();
  return {
    get length() { return data.size; },
    clear: () => data.clear(),
    getItem: (key) => data.get(key) ?? null,
    key: (index) => [...data.keys()][index] ?? null,
    removeItem: (key) => void data.delete(key),
    setItem: (key, value) => void data.set(key, value),
  };
}

test("a tiered program is added with its band and starts as considering", () => {
  const draft = addToDraft([], { programSlug: "a", program: null, tier: "冲", needsReview: false });
  assert.equal(draft.length, 1);
  assert.equal(draft[0].tier, "冲");
  assert.equal(draft[0].status, "considering");
  assert.equal(draft[0].isPrimary, false);
});

test("an untiered program keeps the band the applicant picked and is flagged for review", () => {
  const [row] = addToDraft([], { programSlug: "b", program: null, tier: "保", needsReview: true });
  assert.equal(row.tier, "保");
  assert.equal(row.needsReview, true);
});

test("adding a program already in the draft changes its band, not the row count", () => {
  const draft = addToDraft([item("a", { status: "applying" })], { programSlug: "a", program: null, tier: "冲", needsReview: false });
  assert.equal(draft.length, 1);
  assert.equal(draft[0].tier, "冲");
  assert.equal(draft[0].status, "applying");
});

test("marking another program moves the first choice", () => {
  const draft = setPrimary([item("a", { isPrimary: true }), item("b")], "b");
  assert.deepEqual(draft.map((r) => r.isPrimary), [false, true]);
  assert.deepEqual(setPrimary(draft, null).map((r) => r.isPrimary), [false, false]);
});

test("a status change touches one row", () => {
  const draft = setStatus([item("a"), item("b")], "b", "offered");
  assert.deepEqual(draft.map((r) => r.status), ["considering", "offered"]);
});

test("removing the first choice leaves no first choice rather than promoting another", () => {
  const draft = removeFromDraft([item("a", { isPrimary: true }), item("b")], "a");
  assert.deepEqual(draft.map((r) => [r.programSlug, r.isPrimary]), [["b", false]]);
});

test("a draft that restates the saved portfolio is not a change", () => {
  const saved = [item("a"), item("b", { isPrimary: true })];
  assert.equal(draftChanged([...saved].reverse(), saved), false);
  assert.equal(draftChanged(setStatus(saved, "a", "submitted"), saved), true);
  assert.equal(draftChanged(saved.slice(1), saved), true);
});

test("a different account in this tab cannot restore the previous draft or inherit its base", () => {
  const storage = memoryStorage();
  const savedA = [item("a", { rowId: "a-1", version: 3 })];
  const savedB = [item("b", { rowId: "b-1", version: 7 })];
  writeDraft(storage, [item("a-edit")], savedA, "account:a");
  assert.deepEqual(readDraft(storage, "account:a"), [item("a-edit")]);
  assert.equal(readDraft(storage, "account:b"), null);
  assert.equal(readDraftBase(storage, "account:b"), null);
  writeDraft(storage, [item("b-edit")], savedB, "account:b");
  // A confirm or a conflict from A can land after B has started editing.
  clearDraft(storage, "account:a");
  writeDraftBase(storage, [{ id: "a-1", version: 4 }], "account:a");
  assert.deepEqual(readDraft(storage, "account:b"), [item("b-edit")]);
  assert.deepEqual(readDraftBase(storage, "account:b"), [{ id: "b-1", version: 7 }]);
  writeDraftBase(storage, [{ id: "b-1", version: 8 }], "account:b");
  assert.deepEqual(readDraftBase(storage, "account:b"), [{ id: "b-1", version: 8 }]);
});

test("legacy rows and base without an owner cannot be claimed by a new session", () => {
  const storage = memoryStorage();
  storage.setItem(DRAFT_KEY, JSON.stringify([item("a")]));
  storage.setItem(DRAFT_BASE_KEY, JSON.stringify([{ id: "a-1", version: 3 }]));
  assert.equal(readDraft(storage, "account:b"), null);
  assert.equal(readDraftBase(storage, "account:b"), null);
  discardForeignDraft(storage, "account:b");
  assert.equal(storage.length, 0);
});

test("a session check preserves the same draft until another account or sign-out is confirmed", () => {
  const storage = memoryStorage();
  const account = {
    id: "a", email: "test@example.invalid", hasPassword: false, displayName: null, avatar: null,
    profileVersion: 1, createdAt: null,
  };
  const owner = draftOwner({ authEnabled: true, account });
  assert.equal(owner, "account:a");
  writeDraft(storage, [], [item("a", { rowId: "a-1", version: 3 })], owner);
  discardForeignDraft(storage, draftOwner(null));
  discardForeignDraft(storage, draftOwner({ authEnabled: true, account: { ...account, profileVersion: 2 } }));
  assert.deepEqual(readDraft(storage, owner), []);
  assert.deepEqual(readDraftBase(storage, owner), [{ id: "a-1", version: 3 }]);

  // Re-registering with the same email does not inherit the deleted account's draft.
  discardForeignDraft(storage, draftOwner({ authEnabled: true, account: { ...account, id: "b" } }));
  assert.equal(storage.length, 0);
  writeDraft(storage, [item("a")], [], owner);
  discardForeignDraft(storage, draftOwner({ authEnabled: true, account: null }));
  assert.equal(storage.length, 0);
});

test("only no-login mode can use the anonymous draft", () => {
  const storage = memoryStorage();
  const anonymous = draftOwner({ authEnabled: false, account: null });
  assert.equal(anonymous, "anonymous");
  writeDraft(storage, [item("demo")], [], anonymous);
  discardForeignDraft(storage, anonymous);
  assert.deepEqual(readDraft(storage, anonymous), [item("demo")]);
  assert.equal(readDraft(storage, "account:a"), null);
  writeDraft(storage, [item("a")], [], "account:a");
  assert.equal(readDraft(storage, anonymous), null);
});

test("the draft survives in session storage and a damaged copy is ignored", () => {
  const storage = memoryStorage();
  const owner = "account:a";
  assert.equal(readDraft(storage, owner), null);
  writeDraft(storage, [item("a")], null, owner);
  assert.deepEqual(readDraft(storage, owner)?.map((r) => r.programSlug), ["a"]);
  storage.setItem(DRAFT_KEY, "{not json");
  assert.equal(readDraft(storage, owner), null);
  storage.setItem(DRAFT_KEY, JSON.stringify([{ programSlug: "a", tier: "大" }]));
  assert.equal(readDraft(storage, owner), null);
  writeDraft(storage, [item("a")], null, owner);
  clearDraft(storage);
  assert.equal(readDraft(storage, owner), null);
});

test("the draft remembers the saved rows it was first made from", () => {
  const storage = memoryStorage();
  const owner = "account:a";
  const saved = [item("a", { rowId: "row-a", version: 2 }), item("b", { rowId: "row-b", version: 1 })];
  assert.equal(readDraftBase(storage, owner), null);
  writeDraft(storage, removeFromDraft(saved, "b"), saved, owner);
  assert.deepEqual(readDraftBase(storage, owner), [{ id: "row-a", version: 2 }, { id: "row-b", version: 1 }]);

  // A later edit, after another device changed the portfolio and this page read it again, must not
  // move the base: the draft is still the one made from the older rows.
  const newer = [item("a", { rowId: "row-a", version: 5 })];
  writeDraft(storage, [item("a"), item("c")], newer, owner);
  assert.deepEqual(readDraftBase(storage, owner), [{ id: "row-a", version: 2 }, { id: "row-b", version: 1 }]);

  clearDraft(storage);
  assert.equal(readDraftBase(storage, owner), null);
  writeDraft(storage, [item("c")], newer, owner);
  assert.deepEqual(readDraftBase(storage, owner), [{ id: "row-a", version: 5 }]);
});

test("a draft made without a readable portfolio claims an empty one; an older build's draft has no base", () => {
  const storage = memoryStorage();
  const owner = "account:a";
  writeDraft(storage, [item("a")], [], owner);
  assert.deepEqual(readDraftBase(storage, owner), []);
  clearDraft(storage);
  // The portfolio could not be read, so the draft started from nothing. Stating an empty base makes
  // the server refuse the confirm if a portfolio does exist, instead of replacing it unseen.
  writeDraft(storage, [item("a")], null, owner);
  assert.deepEqual(readDraftBase(storage, owner), []);
  clearDraft(storage);
  storage.setItem(DRAFT_KEY, JSON.stringify([item("a")]));
  assert.equal(readDraftBase(storage, owner), null);
});

test("the differences between a draft and the server's portfolio name every program that would change", () => {
  const mine = [item("a"), item("b", { status: "considering" }), item("mine-only")];
  const theirs = [item("a"), item("b", { status: "submitted" }), item("theirs-only")];
  assert.deepEqual(draftDifferences(mine, theirs), {
    onlyMine: ["mine-only"],
    onlyTheirs: ["theirs-only"],
    // In both, but confirming the draft would put this row back to what the draft says.
    changed: ["b"],
  });
  assert.deepEqual(draftDifferences(mine, mine), { onlyMine: [], onlyTheirs: [], changed: [] });
});

// ---------- the draft and the saved portfolio kept for the visit ----------

import { followSaved } from "./portfolio-draft.ts";

test("followSaved: nothing read yet, no draft yet", () => {
  assert.equal(followSaved(null, null, null, true), null);
});

test("followSaved: a read that failed leaves an empty draft", () => {
  assert.deepEqual(followSaved(null, null, null, false), []);
});

test("followSaved: the portfolio kept from earlier in the visit is the draft at once, while it is read again", () => {
  const kept = [item("a")];
  assert.equal(followSaved(null, null, kept, true), kept);
});

test("followSaved: an untouched draft follows the fresh read", () => {
  const kept = [item("a")];
  const fresh = [item("a"), item("b")];
  assert.equal(followSaved(kept, null, fresh, false, kept), fresh);
});

test("followSaved: after a confirm, a re-read that starts or fails does not bring the old rows back", () => {
  const before = [item("a")];
  const confirmed = [item("a"), item("b")];
  // The page holds what it confirmed; the saved value is still the old one while it is read again.
  assert.equal(followSaved(confirmed, null, before, true, before), confirmed);
  assert.equal(followSaved(confirmed, null, before, false, before), confirmed);
});

test("followSaved: an edit stored for this tab is never replaced by a read", () => {
  const edit = [item("a"), item("mine")];
  const fresh = [item("a"), item("b")];
  assert.equal(followSaved(null, edit, fresh, false), edit);
  assert.equal(followSaved(edit, edit, fresh, false, [item("a")]), edit);
});

test("followSaved: a failed re-read keeps the draft", () => {
  const kept = [item("a")];
  assert.equal(followSaved(kept, null, null, false), kept);
});
