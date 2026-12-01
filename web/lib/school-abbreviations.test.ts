import assert from "node:assert/strict";
import { readdirSync, readFileSync } from "node:fs";
import test from "node:test";

import { lineCode } from "./overview.ts";
import { normaliseSchoolName, SCHOOL_ABBREVIATIONS, schoolAbbreviation } from "./school-abbreviations.ts";

// The short names are keyed by the names the catalogue itself writes: `_schools.json` (the school list
// the importer reads) and each requirement file's `school_name_en`, which is the English name stored in
// the database. A key outside these could never match a record, and a missing one would leave a school
// half-covered.

const REQUIREMENTS = new URL("../../api/data/requirements/", import.meta.url);

interface CatalogueSchool {
  school_key: string;
  name_zh: string;
  name_en: string;
}

const schools: CatalogueSchool[] = JSON.parse(readFileSync(new URL("_schools.json", REQUIREMENTS), "utf8"));

/** Every name the catalogue uses for each school, by school key. */
const catalogueNames = new Map<string, Set<string>>(schools.map((s) => [s.school_key, new Set([s.name_zh, s.name_en])]));
for (const file of readdirSync(REQUIREMENTS).filter((f) => f.endsWith(".json") && !f.startsWith("_"))) {
  const data = JSON.parse(readFileSync(new URL(file, REQUIREMENTS), "utf8")) as { school_key?: string; school_name_en?: string };
  if (data.school_key && data.school_name_en) catalogueNames.get(data.school_key)?.add(data.school_name_en);
}
const allNames = new Set([...catalogueNames.values()].flatMap((names) => [...names]));

test("every key is a name the catalogue uses", () => {
  for (const [code, names] of SCHOOL_ABBREVIATIONS) {
    for (const name of names) assert.ok(allNames.has(name), `${code}: ${name} is not in the catalogue`);
  }
});

test("each entry is one catalogue school and covers every name the catalogue gives it", () => {
  const seen = new Set<string>();
  for (const [code, names] of SCHOOL_ABBREVIATIONS) {
    const keys = schools.filter((s) => names.includes(s.name_zh)).map((s) => s.school_key);
    assert.equal(keys.length, 1, `${code} names exactly one school by its Chinese name`);
    const [key] = keys;
    assert.ok(!seen.has(key), `${key} has one entry`);
    seen.add(key);
    const own = new Set(names.map(normaliseSchoolName));
    for (const name of catalogueNames.get(key) ?? []) assert.ok(own.has(normaliseSchoolName(name)), `${code} covers ${name}`);
  }
});

test("no name leads to two codes", () => {
  const codes = new Map<string, string>();
  for (const [code, names] of SCHOOL_ABBREVIATIONS) {
    for (const name of names) {
      const key = normaliseSchoolName(name);
      assert.ok(!codes.has(key) || codes.get(key) === code, `${name} maps to ${codes.get(key)} and ${code}`);
      codes.set(key, code);
    }
  }
});

test("every code fits a bullet: up to four Chinese characters or two to five Latin capitals", () => {
  for (const [code] of SCHOOL_ABBREVIATIONS) {
    assert.match(code, /^(?:[㐀-鿿]{1,4}|[A-Z]{2,5})$/u, code);
  }
});

test("lookups ignore spacing, Latin case, a leading 'The', a bracketed English tag and traditional characters", () => {
  assert.equal(schoolAbbreviation("香港大學"), "港大");
  assert.equal(schoolAbbreviation("  香港大学 "), "港大");
  assert.equal(schoolAbbreviation("香港中文大学"), "港中文");
  assert.equal(schoolAbbreviation("澳门科技大学"), "澳科大");
  assert.equal(schoolAbbreviation("the  university of MELBOURNE"), "墨大");
  assert.equal(schoolAbbreviation("University of Melbourne"), "墨大");
  assert.equal(schoolAbbreviation("National University of Singapore"), "新国立");
  assert.equal(schoolAbbreviation("King’s College London"), "KCL");
  // A Chinese bracket is part of the name: it tells two schools of the same name apart.
  assert.equal(schoolAbbreviation("纽卡斯尔大学（英国）"), "纽卡");
  assert.equal(schoolAbbreviation("纽卡斯尔大学(英国)"), "纽卡");
  assert.equal(schoolAbbreviation("纽卡斯尔大学（澳大利亚）"), null);
  assert.equal(schoolAbbreviation("麦考瑞大学"), null);
  assert.equal(schoolAbbreviation(""), null);
});

test("a school without a short name never falls back to a code a listed school uses", () => {
  const listed = new Set(SCHOOL_ABBREVIATIONS.map(([code]) => code));
  const clashes: string[] = [];
  for (const school of schools) {
    for (const name of [school.name_zh, school.name_en].filter(Boolean) as string[]) {
      if (schoolAbbreviation(name)) continue;
      const code = lineCode(name);
      if (listed.has(code)) clashes.push(`${name} → ${code}`);
    }
  }
  assert.deepEqual(clashes, []);
  assert.equal(lineCode("University College Dublin"), "DUB");
  assert.equal(lineCode("Bond University"), "BON");
});
