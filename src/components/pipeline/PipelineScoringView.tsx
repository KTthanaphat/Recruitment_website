"use client";

import { useEffect, useState } from "react";
import type { SupabaseClient } from "@supabase/supabase-js";
import { ApplicationRating } from "./ApplicationRating";
import { Button } from "@/components/ui/Button";
import { Panel, SectionTitle } from "@/components/ui/Panel";
import { RecordPagination } from "@/components/ui/RecordsControls";
import { processLabel } from "@/lib/constants";
import { formatCandidateName } from "@/lib/format";
import type { Language, ProcessStage } from "@/types/recruitment";

export type SaveApplicationRating = (candidateId: string, applicationId: string, rating: number, previous: number | null) => Promise<void>;

type ScoringRow = {
  candidate_id: string;
  application_id: string;
  name: string;
  nickname: string | null;
  group_position: string;
  rating: number | null;
  stage: ProcessStage | null;
  result: number | null;
  can_rate: boolean;
};

export function PipelineScoringView({ client, language, scope, accessScope, revision, initialSearch, controls, onOpen, onRate }: {
  client: SupabaseClient | null;
  language: Language;
  scope: Record<string, unknown>;
  accessScope: string;
  revision: number;
  initialSearch: string;
  controls: React.ReactNode;
  onOpen: (id: string, applicationId: string) => void;
  onRate?: SaveApplicationRating;
}) {
  const th = language === "th";
  const [search, setSearch] = useState(initialSearch);
  const [ascending, setAscending] = useState(false);
  const [filter, setFilter] = useState("");
  const [page, setPage] = useState(0);
  const [retry, setRetry] = useState(0);
  const scopeKey = JSON.stringify(scope);
  const requestKey = JSON.stringify([accessScope, scopeKey, search, ascending, filter, page, revision, retry]);
  const [result, setResult] = useState<{ key: string; rows: ScoringRow[]; total: number; error: boolean }>();
  const current = result?.key === requestKey ? result : null;

  useEffect(() => {
    if (!client) return;
    const controller = new AbortController();
    const timer = setTimeout(() => {
      void (async () => {
        try {
          const { data, error } = await client.rpc("app_pipeline_scoring_page_v1", {
            p_search: search, p_scope: JSON.parse(scopeKey), p_rating: filter === "" ? null : Number(filter), p_ascending: ascending, p_page: page,
          }).abortSignal(controller.signal);
          if (controller.signal.aborted) return;
          if (error) throw error;
          const total = Number(data?.total ?? 0);
          if (page > 0 && page * 20 >= total) setPage(Math.max(0, Math.ceil(total / 20) - 1));
          else setResult({ key: requestKey, rows: data?.rows ?? [], total, error: false });
        } catch {
          if (!controller.signal.aborted) setResult({ key: requestKey, rows: [], total: 0, error: true });
        }
      })();
    }, 150);
    return () => { clearTimeout(timer); controller.abort(); };
  }, [client, requestKey, scopeKey, search, ascending, filter, page]);

  return <Panel className="min-w-0">
    <SectionTitle title={th ? "คะแนนผู้สมัคร" : "Candidate scoring"} action={controls} />
    <div className="my-3 flex flex-wrap items-end gap-3">
      <label className="grid min-w-40 flex-1 gap-1 text-xs text-slate">{th ? "ค้นหาผู้สมัครหรือบทบาท" : "Search candidate or role"}
        <input type="search" value={search} maxLength={200} onChange={event => { setSearch(event.target.value); setPage(0); }} className="min-h-10 rounded-md border border-[#D7DEE8] px-3 text-sm text-navy" />
      </label>
      <label className="grid gap-1 text-xs text-slate">{th ? "คะแนน" : "Rating"}
        <select aria-label={th ? "กรองตามคะแนน" : "Filter by rating"} value={filter} onChange={event => { setFilter(event.target.value); setPage(0); }} className="min-h-10 rounded-md border border-[#D7DEE8] px-3 text-sm text-navy">
          <option value="">{th ? "ทุกคะแนน" : "All scores"}</option><option value="0">{th ? "ยังไม่ได้ให้คะแนน" : "Unrated"}</option>
          {[1, 2, 3, 4, 5].map(value => <option key={value} value={value}>{value}/5</option>)}
        </select>
      </label>
      <label className="grid gap-1 text-xs text-slate">{th ? "เรียงตามคะแนน" : "Sort by rating"}
        <select aria-label={th ? "เรียงตามคะแนน" : "Sort by rating"} value={ascending ? "asc" : "desc"} onChange={event => { setAscending(event.target.value === "asc"); setPage(0); }} className="min-h-10 rounded-md border border-[#D7DEE8] px-3 text-sm text-navy">
          <option value="desc">{th ? "สูงสุดก่อน" : "Highest first"}</option><option value="asc">{th ? "ต่ำสุดก่อน" : "Lowest first"}</option>
        </select>
      </label>
    </div>
    {!client || current?.error ? <div role="alert" className="flex flex-wrap items-center gap-3 text-sm text-scarlet">{th ? "โหลดคะแนนไม่ได้" : "Could not load application scores."}{client ? <Button type="button" size="sm" onClick={() => setRetry(value => value+1)}>{th ? "ลองอีกครั้ง" : "Retry"}</Button> : null}</div>
      : !current ? <p role="status" className="py-3 text-sm text-slate">{th ? "กำลังโหลดคะแนน" : "Loading scores"}</p>
      : current.rows.length === 0 ? <p className="py-3 text-sm text-slate">{th ? "ไม่พบใบสมัคร" : "No matching applications."}</p>
      : <ul className="divide-y divide-[#D7DEE8] border-y border-[#D7DEE8]">
        {current.rows.map(row => <li key={row.application_id} className="grid gap-1 px-1 py-3 md:grid-cols-[minmax(0,1.1fr)_minmax(0,1fr)_minmax(0,0.8fr)_auto] md:items-center md:gap-3">
          <button type="button" onClick={() => onOpen(row.candidate_id, row.application_id)} className="break-words text-left text-sm font-semibold text-navy hover:text-primary">{formatCandidateName(row)}<span className="block text-xs font-normal text-slate">{row.candidate_id}</span></button>
          <span className="break-words text-sm text-navy">{row.group_position}</span>
          <span className="text-xs text-slate">{processLabel(row.stage ?? "No activity", language)}{row.result === 0 ? (th ? " · ปิดแล้ว" : " · Closed") : ""}</span>
          <ApplicationRating language={language} rating={row.rating} onSave={row.can_rate && onRate ? rating => onRate(row.candidate_id, row.application_id, rating, row.rating) : undefined} />
        </li>)}
      </ul>}
    {current && current.total > 20 ? <RecordPagination language={language} page={page+1} pageSize={20} totalCount={current.total} canPrevious={page > 0} canNext={(page+1)*20 < current.total} onPrevious={() => setPage(page-1)} onNext={() => setPage(page+1)} /> : null}
  </Panel>;
}
