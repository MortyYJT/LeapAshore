"use client";

import { fetchApplications, fetchMaterials, fetchProfile } from "../api";
import { toProfile } from "../assess";
import { toMaterials } from "../materials-source";
import { toPortfolioItems } from "../programs-source";
import { MATERIALS_KEY, PORTFOLIO_KEY, PROFILE_KEY } from "../resource-keys";
import { useResource } from "./useResource";

export async function loadProfile() {
  return toProfile(await fetchProfile());
}

export async function loadPortfolio() {
  return toPortfolioItems(await fetchApplications());
}

export function useProfile() {
  return useResource(loadProfile, PROFILE_KEY);
}

export function usePortfolio() {
  return useResource(loadPortfolio, PORTFOLIO_KEY);
}

export function useMaterials() {
  return useResource(async () => toMaterials(await fetchMaterials()), MATERIALS_KEY);
}
