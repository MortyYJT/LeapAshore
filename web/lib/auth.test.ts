import assert from "node:assert/strict";
import { test } from "node:test";

import { AuthApiError, authErrorFrom, displayIdentity, identityChanges, updateIdentity, passwordError, isPlausibleEmail, isSixDigits, normalizeEmail } from "./auth.ts";

test("an email is trimmed and lower-cased the way the server stores it", () => {
  assert.equal(normalizeEmail("  A@Example.COM "), "a@example.com");
});

test("only a plausible address is sent", () => {
  assert.equal(isPlausibleEmail("a@example.com"), true);
  for (const bad of ["", "a", "a@b", "a@@b.com", "a b@c.com"]) assert.equal(isPlausibleEmail(bad), false, bad);
});

test("a code is exactly six digits", () => {
  assert.equal(isSixDigits("012345"), true);
  for (const bad of ["12345", "1234567", "12a456", ""]) assert.equal(isSixDigits(bad), false, bad);
});

test("a refusal carries the server's code, message, wait and remaining guesses", () => {
  const error = authErrorFrom(429, { detail: { code: "too_soon", message: "请 42 秒后再试。", retryAfter: 42 } });
  assert.ok(error instanceof AuthApiError);
  assert.equal(error.code, "too_soon");
  assert.equal(error.message, "请 42 秒后再试。");
  assert.equal(error.retryAfter, 42);
  const wrong = authErrorFrom(400, { detail: { code: "wrong_code", message: "还可以再试 3 次。", remaining: 3 } });
  assert.equal(wrong.remaining, 3);
});

test("a refusal without a body still says something", () => {
  const error = authErrorFrom(502, null);
  assert.equal(error.code, "http_502");
  assert.ok(error.message.length > 0);
  assert.equal(authErrorFrom(422, { detail: [{ msg: "x" }] }).code, "http_422");
});

test("registration checks the same Unicode length as the API and requires confirmation", () => {
  const phrase = "春天在这片山谷里开满了白色的小花";
  assert.equal(passwordError(phrase, phrase), null);
  assert.ok(passwordError(phrase, phrase + " "));
  assert.ok(passwordError("😀".repeat(10), "😀".repeat(10)));
  assert.ok(passwordError("e\u0301".repeat(14), "e\u0301".repeat(14)));
  assert.ok(passwordError(phrase.repeat(10), phrase.repeat(10)));
});

test("local information is an opt-in preview for the current untouched account only", () => {
  const account = { id: "a", email: "a@example.test", createdAt: null, hasPassword: false, profileVersion: 0, displayName: null, avatar: null };
  const local = {name: "Before", avatar: "local"};
  assert.equal(displayIdentity(null, local).name, "");
  assert.equal(displayIdentity(account, local).localOnly, true);
  assert.equal(displayIdentity({ ...account, profileVersion: 1, displayName: "New" }, local).name, "New");
  assert.deepEqual(displayIdentity({ ...account, profileVersion: 2 }, local), {name: "", avatar: "", localOnly: false});
});

test("identity edits send only changes, explicit clears, or the entire local preview", () => {
  const account = { displayName: "林", avatar: "old" };
  assert.deepEqual(identityChanges(account, " 林 ", "old", false), {});
  assert.deepEqual(identityChanges(account, " 新 ", "old", false), { displayName: "新" });
  assert.deepEqual(identityChanges(account, "林", "new", false), { avatar: "new" });
  assert.deepEqual(identityChanges(account, " ", "", false), { displayName: null, avatar: null });
  const untouched = { displayName: null, avatar: null };
  assert.deepEqual(identityChanges(untouched, "", "", false), {});
  assert.deepEqual(identityChanges(untouched, "本机", "", true), { displayName: "本机", avatar: null });
});

test("a rejected identity edit sends the original version once and reports the conflict", async (t) => {
  const requests: unknown[] = [];
  t.mock.method(globalThis, "fetch", async (url: string, init: RequestInit) => {
    requests.push([url, init.method, JSON.parse(String(init.body))]);
    return Response.json({ detail: { code: "stale_version", message: "资料已修改" } }, { status: 409 });
  });
  const base = { id: "a", profileVersion: 4 };
  const changes = { displayName: "新昵称" };
  await assert.rejects(updateIdentity(base, changes), (error) =>
    error instanceof AuthApiError && error.status === 409 && error.message === "资料已修改",
  );
  assert.deepEqual(requests, [["/api/auth/identity", "PUT", { accountId: "a", version: 4, ...changes }]]);
});
