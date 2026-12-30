// Manual tier choices also consumed by the Mac client. School search uses the Ministry catalogue.
import type { DomesticTier } from "./types";

/**
 * Four tiers, matching the groups the recruitment rules and the baseline data can actually serve.
 * An earlier version split the non-211 group into 双一流, 一本 and 二本. Most programs record no
 * baseline for those groups, so the extra options produced an empty portfolio instead of a decision.
 */
export const DOMESTIC_TIER_OPTIONS: { value: DomesticTier; label: string; hint: string }[] = [
  { value: "985", label: "985 工程", hint: "共 39 所" },
  { value: "211", label: "211 工程（非 985）", hint: "" },
  { value: "双非", label: "双非本科", hint: "非 985、非 211 的本科院校" },
  { value: "专科", label: "专科 / 高职", hint: "" },
];

export const OVERSEAS_BAND_OPTIONS: { value: string; label: string }[] = [
  { value: "QS 1-50", label: "QS 前 50" },
  { value: "QS 51-100", label: "QS 51–100" },
  { value: "QS 101-200", label: "QS 101–200" },
  { value: "QS 201-500", label: "QS 201–500" },
  { value: "QS 500+", label: "QS 500 之后" },
  { value: "不确定", label: "不确定 / 不便透露" },
];
