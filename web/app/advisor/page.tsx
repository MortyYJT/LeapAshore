"use client";

import { useLayoutEffect } from "react";

import { Advisor } from "@/components/advisor/Advisor";
import { useAdvisorChat } from "@/components/advisor/AdvisorProvider";
import { useApplicationRecords } from "@/components/shell/ApplicationRecords";

/**
 * The advisor at full width: the phone's 顾问 tab, and the dock opened as a page. It is the same
 * conversation as the dock's, held in `AdvisorProvider`. `?q=` puts a question in the composer
 * without sending it.
 */
export default function AdvisorPage() {
  const { insert } = useAdvisorChat();
  const { select } = useApplicationRecords();
  useLayoutEffect(() => {
    // A project highlighted on a map must not open a blocking sheet on entering chat.
    select(null);
    const question = new URLSearchParams(window.location.search).get("q");
    if (question) insert(question);
  }, [insert, select]);
  return (
    <main className="advisor-route">
      <Advisor variant="page" />
    </main>
  );
}
