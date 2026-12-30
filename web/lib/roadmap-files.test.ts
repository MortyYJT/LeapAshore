// Tests for which roadmap steps offer a file upload, and what a step's row shows for files.

import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

import { FILE_STEPS, producesFile, stepFiles } from "./roadmap-files.ts";
import { MATERIALS } from "./roadmap.ts";

test("all mirrored steps and both visa steps have the intended upload behavior", () => {
  const snapshot = new URL("../../scripts/roadmap-definition.snapshot.json", import.meta.url);
  const { materials }: { materials: { key: string }[] } = JSON.parse(readFileSync(snapshot, "utf8"));
  const mirrored = materials.map(({ key }) => key);
  assert.deepEqual(mirrored.slice().sort(), Object.values(MATERIALS).flat().map((item) => item.id).sort());
  // The two visa tasks are authored separately and excluded from the frontend mirror.
  const keys = [...mirrored, "visa-gs-responses", "visa-gs-evidence"];
  assert.equal(new Set(keys).size, 33);
  const tickOnly = [
    "sel-goal", "sel-shortlist", "sel-check", "sel-portfolio", "sel-primary",
    "lang-requirement", "lang-book", "lang-send", "sub-account", "sub-form", "sub-upload", "sub-fee",
    "dec-follow", "dec-interview", "dec-deposit",
  ];
  assert.deepEqual(keys.filter((key) => !producesFile(key)).sort(), tickOnly.sort());
  assert.deepEqual(keys.filter(producesFile).sort(), Object.keys(FILE_STEPS).sort());
  assert.equal(Object.keys(FILE_STEPS).length, 18);
});

test("a key nobody classified is tick-only, and inherited names are not keys", () => {
  assert.equal(producesFile("later-step"), false);
  assert.equal(producesFile("toString"), false);
});

const LIBRARY = [
  { title: "second.pdf", taskId: "task-1", createdAt: "2026-11-02T00:00:00Z" },
  { title: "first.pdf", taskId: "task-1", createdAt: "2026-11-01T00:00:00Z" },
  { title: "other.pdf", taskId: "task-2", createdAt: "2026-11-01T00:00:00Z" },
  { title: "loose.pdf", taskId: null, createdAt: "2026-11-01T00:00:00Z" },
];

test("a file step lists its own files, oldest first, and offers the upload", () => {
  assert.deepEqual(stepFiles("aca-transcript", "task-1", LIBRARY), { upload: true, attached: ["first.pdf", "second.pdf"] });
});

test("a tick-only step keeps the files already attached to it, without the upload", () => {
  assert.deepEqual(stepFiles("sel-goal", "task-2", LIBRARY), { upload: false, attached: ["other.pdf"] });
  assert.deepEqual(stepFiles("sel-goal", "task-9", LIBRARY), { upload: false, attached: [] });
});

test("a step whose row is not written yet claims no file, not the unattached ones", () => {
  assert.deepEqual(stepFiles("aca-transcript", null, LIBRARY), { upload: true, attached: [] });
});
