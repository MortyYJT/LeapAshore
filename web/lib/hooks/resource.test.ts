import assert from "node:assert/strict";
import { beforeEach, test } from "node:test";
import {
  beginRead, clearResourceCache, finishRead, invalidateResource, invalidateResources,
  peekResource, putResource, readStillCurrent, sameAccount, subscribeResource, type CacheEvent,
} from "../resource-cache.ts";
import { INITIAL, initialState, readThrough, saysSignedOut, settle } from "./resource.ts";

beforeEach(clearResourceCache);

test("a first read that fails has no data and says why", async () => {
  const state = await settle(() => Promise.reject(new Error("读取档案失败：500")), INITIAL);
  assert.deepEqual(state, { data: null, error: "读取档案失败：500", loading: false });
});

test("a reload that fails keeps what is on screen and adds the error", async () => {
  const shown = await settle(() => Promise.resolve({ major: "软件工程" }), INITIAL);
  const failed = await settle(() => Promise.reject(new Error("网络错误")), shown);
  assert.deepEqual(failed, { data: { major: "软件工程" }, error: "网络错误", loading: false });
});

test("a read that succeeds clears an earlier error", async () => {
  const failed = await settle(() => Promise.reject(new Error("x")), INITIAL);
  const ok = await settle(() => Promise.resolve(1), failed);
  assert.deepEqual(ok, { data: 1, error: null, loading: false });
});

test("a thrown value that is not an Error still produces a sentence", async () => {
  const state = await settle(() => Promise.reject("boom"), INITIAL);
  assert.equal(state.error, "读取失败，请稍后再试。");
});

test("a first read starts empty and a return visit starts with the cached result", async () => {
  assert.equal(peekResource("profile"), undefined);
  assert.deepEqual(initialState("profile"), INITIAL);
  assert.deepEqual(initialState(), INITIAL);
  const data = { major: "软件工程" };
  await readThrough("profile", async () => data, INITIAL);
  assert.deepEqual(initialState("profile"), { data, error: null, loading: false });
});

test("a failed background read keeps the data on screen and in the cache", async () => {
  const data = { major: "软件工程" };
  putResource("profile", data);
  const failed = await readThrough("profile", async () => { throw new Error("网络错误"); }, initialState("profile"));
  assert.deepEqual(failed, { data, error: "网络错误", loading: false });
  assert.equal(peekResource("profile"), data);
});

test("equal responses keep object identity, changes notify subscribed pages once", async (t) => {
  const stored = [{ id: "a" }];
  putResource("documents", stored);
  const events: CacheEvent[] = [];
  const stop = subscribeResource("documents", (event) => events.push(event));
  t.after(stop);
  const equal = await readThrough("documents", async () => [{ id: "a" }], initialState("documents"));
  assert.equal(equal?.data, stored);
  assert.equal(peekResource("documents"), stored);
  assert.deepEqual(events, []);
  const more = [...stored, { id: "b" }];
  const changed = await readThrough("documents", async () => more, initialState("documents"));
  assert.deepEqual(changed?.data, more);
  assert.deepEqual(peekResource("documents"), more);
  assert.deepEqual(events, ["changed"]);
  stop();
  putResource("documents", []);
  assert.deepEqual(events, ["changed"]);
});

// readThrough awaits the loader, so each synchronous write below lands before its answer.
test("a save, optimistic tick or appended document wins over an older read", async () => {
  const cases = [
    ["profile", { intake: "2027 S1", version: 1 }, { intake: "2027 S2", version: 2 }],
    ["roadmap", { tasks: [{ id: "t1", status: "pending" }] }, { tasks: [{ id: "t1", status: "completed" }] }],
    ["documents", [{ id: "a" }], [{ id: "a" }, { id: "b" }]],
  ] as const;
  for (const [key, previous, saved] of cases) {
    putResource(key, previous);
    const ticket = beginRead(key);
    const reading = readThrough(key, async () => previous, initialState(key), ticket);
    putResource(key, saved);
    assert.equal(sameAccount(ticket), true, key);
    assert.equal(readStillCurrent(ticket), false, key);
    assert.deepEqual((await reading)?.data, saved, key);
    assert.deepEqual(peekResource(key), saved, key);
  }
});

test("invalidation keeps the current page visible but a new mount must read again", async (t) => {
  const previous = [{ programSlug: "a" }];
  putResource("portfolio", previous);
  const events: CacheEvent[] = [];
  t.after(subscribeResource("portfolio", (event) => events.push(event)));
  const reading = readThrough("portfolio", async () => previous, initialState("portfolio"));
  invalidateResource("portfolio");
  assert.deepEqual((await reading)?.data, previous);
  assert.equal(peekResource("portfolio"), undefined);
  assert.deepEqual(events, ["invalidated"]);
  const fresh = [...previous, { programSlug: "b" }];
  assert.equal(finishRead(beginRead("portfolio"), fresh), true);
  assert.deepEqual(peekResource("portfolio"), fresh);
});

test("prefix invalidation affects only matching resources and their readers", () => {
  putResource("tier-programs:计算机", [1]);
  putResource("tier-programs:商科", [2]);
  putResource("programs-by-slug", [3]);
  const reader = beginRead("tier-programs:商科");
  invalidateResources("tier-programs:");
  assert.equal(finishRead(reader, [2]), false);
  assert.equal(peekResource("tier-programs:计算机"), undefined);
  assert.equal(peekResource("tier-programs:商科"), undefined);
  assert.deepEqual(peekResource("programs-by-slug"), [3]);
});

test("invalidating an uncached key still discards an in-flight read", () => {
  const pending = beginRead("tier-programs:new");
  invalidateResource(pending.key);
  assert.equal(finishRead(pending, [4]), false);
  assert.equal(peekResource(pending.key), undefined);
});

test("switching accounts clears every key and discards old reads even without subscribers", async (t) => {
  const data = { email: "previous@example.test" };
  putResource("profile", data);
  putResource("documents", [{ id: "a" }]);
  const events: CacheEvent[] = [];
  t.after(subscribeResource("profile", (event) => events.push(event)));
  const ticket = beginRead("profile");
  const other = beginRead("documents");
  const reading = readThrough("profile", async () => data, INITIAL, ticket);
  clearResourceCache();
  assert.deepEqual(events, ["cleared"]);
  assert.equal(sameAccount(ticket), false);
  assert.equal(await reading, null);
  assert.equal(finishRead(other, [{ id: "a" }]), false);
  assert.equal(peekResource("profile"), undefined);
  assert.equal(peekResource("documents"), undefined);
});

test("a 401 from a reader is recognised as the session having ended; other failures are not", () => {
  assert.equal(saysSignedOut("读取档案失败：401"), true);
  assert.equal(saysSignedOut("读取材料库失败：401 "), true);
  assert.equal(saysSignedOut("读取档案失败：500"), false);
  assert.equal(saysSignedOut("读取档案失败：4010"), false);
  assert.equal(saysSignedOut("网络错误"), false);
  assert.equal(saysSignedOut(null), false);
});

test("after the account changed, a failed first read for the new one shows nothing of the previous", async () => {
  putResource("profile", { email: "previous@example.test" });
  clearResourceCache();
  // useResource starts this read from INITIAL, not from what the page showed before the change.
  const next = await readThrough("profile", () => Promise.reject(new Error("读取档案失败：500")), INITIAL);
  assert.deepEqual(next, { data: null, error: "读取档案失败：500", loading: false });
});
