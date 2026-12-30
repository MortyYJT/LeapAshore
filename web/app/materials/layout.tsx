import type { ReactNode } from "react";

// A direct visit to one project's URL must not seed the static route cache for all projects.
export const dynamic = "force-dynamic";

export default function MaterialsLayout({ children }: { children: ReactNode }) {
  return children;
}
