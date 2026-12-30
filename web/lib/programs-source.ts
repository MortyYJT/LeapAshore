// The API calls its Chinese name "name" and its English name "nameEn".
// In the catalogue view Program.name always means the English name.
import type { CollectedDeadline } from "./deadlines.ts";
import { APPLICATION_STATUSES, toSourceStatus } from "./taxonomy.ts";
import type { ApplicationStatus, PortfolioItem, PortfolioTier, Program } from "./types";

/** Only the UI renders this marker. Assessment reads null for unknown values. */
export const UNKNOWN = "未知";

export interface ServedProgram {
  slug: string;
  /** Chinese name. The English display name comes from nameEn. */
  name: string;
  nameEn: string | null;
  university: string;
  city: string | null;
  degreeLevel: string | null;
  field: string | null;
  duration: string | null;
  minimumMark: number | null;
  non211MinimumMark: number | null;
  requiresCognate: boolean;
  prerequisites: string[];
  englishRequirement: string | null;
  /** Added with the collected deadlines (openspec requirement-dates); an older server sends neither. */
  academicRequirement?: string | null;
  academicSourceUrl?: string | null;
  deadlines?: CollectedDeadline[] | null;
  dataStatus: string;
  source: ServedSource;
  /** Added with the international catalogue; an older server sends neither. */
  universityId?: string | null;
  country?: string | null;
}

export interface ServedSource {
  url: string;
  title: string;
  status: string;
}

/** The saved row and an unsaved choice both carry these two fields. */
export interface PortfolioProgram {
  university: string | null;
  nameEn: string | null;
}

export type ServedProgramRef = Pick<ServedProgram,
  "slug" | "name" | "nameEn" | "university" | "city" | "degreeLevel" | "dataStatus" | "deadlines"
>;

export interface ServedApplication {
  id: string;
  /** The program the row is a choice of, which is this side's `programSlug`. */
  programId: string;
  tier: string;
  status: string;
  isPrimary: boolean;
  officialDeadline: string | null;
  deadlineSourceUrl: string | null;
  needsReview: boolean;
  origin: string;
  program: ServedProgramRef | null;
  /** Grows with every change to the row. Optional only so fixtures captured before it existed still type-check. */
  version?: number;
  createdAt: string;
  updatedAt: string;
}

/** One row of the `PUT /api/applications` payload, as `ApplicationIn` reads it. */
export interface ApplicationRow {
  programId: string;
  tier: PortfolioTier;
  status: ApplicationStatus;
  isPrimary: boolean;
  needsReview: boolean;
}

/** The replacement route returns counts. Removed rows are outside the submitted list. */
export interface ApplicationReplaceResult {
  created: number;
  updated: number;
  kept: number;
  removed: number;
}

function optionalText(value: unknown): string | null {
  return typeof value === "string" && value.length > 0 ? value : null;
}

function requiredText(value: unknown, field: string): string {
  const text = optionalText(value);
  if (!text) throw new Error(`读取项目目录失败：条目缺少 ${field}`);
  return text;
}

/** Prefer the saved English name. A catalogue fallback must also be an English view name. */
export function toProgramLabel(program: Pick<PortfolioProgram, "nameEn"> | null | undefined, catalogueName?: string | null): string | null {
  const name = optionalText(program?.nameEn);
  if (name?.trim()) return name;
  return typeof catalogueName === "string" && catalogueName.trim() ? catalogueName : null;
}

export function toProgramRef(program: Pick<ServedProgramRef, "university" | "nameEn">): PortfolioProgram {
  return { university: optionalText(program.university), nameEn: toProgramLabel(program) };
}

export function toPortfolioProgram(program: Program): PortfolioProgram {
  return toProgramRef({ university: program.university, nameEn: program.name });
}

/** The API omits verification time and excerpt. Never infer either from the source status. */
export function toProgramView(program: ServedProgram): Program {
  return {
    slug: requiredText(program.slug, "slug"),
    university: requiredText(program.university, "university"),
    name: toProgramLabel(program),
    city: optionalText(program.city),
    degreeLevel: optionalText(program.degreeLevel),
    field: optionalText(program.field),
    duration: optionalText(program.duration),
    minimumMark: program.minimumMark ?? null,
    non211MinimumMark: program.non211MinimumMark ?? null,
    requiresCognate: program.requiresCognate ?? false,
    prerequisites: program.prerequisites ?? [],
    englishRequirement: optionalText(program.englishRequirement),
    academicRequirement: optionalText(program.academicRequirement),
    academicSourceUrl: optionalText(program.academicSourceUrl),
    deadlines: program.deadlines ?? [],
    source: {
      id: program.slug,
      title: requiredText(program.source?.title, "source.title"),
      url: requiredText(program.source?.url, "source.url"),
      excerpt: "",
      verifiedAt: null,
      status: toSourceStatus(program.source?.status),
    },
    dataStatus: toSourceStatus(program.dataStatus),
    universityId: optionalText(program.universityId),
    country: optionalText(program.country),
  };
}

/** Saved choices are confirmed. Preserve the id and version for optimistic concurrency. */
export function toPortfolioItems(rows: ServedApplication[]): PortfolioItem[] {
  return (rows ?? []).map((row) => ({
    programSlug: row.programId,
    rowId: row.id,
    version: row.version,
    program: row.program ? toProgramRef(row.program) : null,
    tier: row.tier as PortfolioTier,
    confirmed: true,
    needsReview: row.needsReview,
    isPrimary: row.isPrimary,
    status: toApplicationStatus(row.status),
    officialDeadline: row.officialDeadline ?? null,
    deadlineSourceUrl: row.deadlineSourceUrl ?? null,
    collectedDeadlines: row.program?.deadlines ?? [],
  }));
}

/** PUT replaces the entire portfolio. Restate the primary flag and omit read-only fields. */
export function toApplicationRows(items: PortfolioItem[]): ApplicationRow[] {
  return (items ?? []).map((item) => ({
    programId: item.programSlug,
    tier: item.tier,
    status: item.status ?? "considering",
    isPrimary: item.isPrimary ?? false,
    needsReview: item.needsReview ?? false,
  }));
}

/** A status unknown to the editor falls back to the stored column default. */
export function toApplicationStatus(value: unknown): ApplicationStatus {
  return APPLICATION_STATUSES.find((status) => status.value === value)?.value ?? "considering";
}
