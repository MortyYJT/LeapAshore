"use client";

import { fetchProfile } from "../api";
import { toProfile } from "../assess";
export { toProfile } from "../assess";
import type { Profile } from "../types";
import { PROFILE_KEY } from "../resource-keys";
import { useResource } from "./useResource";

export async function loadProfile(): Promise<Profile> {
  return toProfile(await fetchProfile());
}

export function useProfile() {
  return useResource(loadProfile, PROFILE_KEY);
}
