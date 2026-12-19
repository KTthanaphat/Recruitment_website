"use client";

import { useState } from "react";
import type { Language } from "@/types/recruitment";

export function ApplicationRating({ language, rating, onSave, compact = false, profile = false }: { language: Language; rating: number | null; compact?: boolean; profile?: boolean; onSave?: (rating: number) => Promise<void> }) {
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState(false);
  const th = language === "th";
  const label = rating === null ? (th ? "ยังไม่ได้ให้คะแนน" : "Unrated") : `${rating}/5`;
  return <span className="inline-flex flex-col">
    <span className="inline-flex items-center gap-0" role="group" aria-label={`${th ? "คะแนน" : "Rating"} ${label}`}>
      {[1, 2, 3, 4, 5].map(value => {
        const size = profile ? 36 : compact ? 15 : 18;
        const icon = <svg width={size} height={size} viewBox="0 0 24 24" aria-hidden="true" className={value <= (rating ?? 0) ? "fill-current text-primary" : "fill-current text-primary/20"}>
          <path d="M8.77 7.55C8.77 3.55 8.20 1.30 12.00 1.30S15.23 3.55 15.23 7.55C19.04 6.31 21.00 5.08 22.18 8.69S21.04 12.46 17.23 13.70C19.58 16.94 21.36 18.42 18.29 20.66S14.35 20.74 12.00 17.50C9.65 20.74 8.78 22.89 5.71 20.66S4.42 16.94 6.77 13.70C2.96 12.46 0.65 12.31 1.82 8.69S4.96 6.31 8.77 7.55Z" />
        </svg>;
        return onSave ? <button key={value} type="button" disabled={saving} aria-pressed={rating === value}
          aria-label={th ? `ให้คะแนน ${value} จาก 5` : `Rate ${value} out of 5`} className={`inline-grid place-items-center rounded hover:bg-lightgray focus-visible:outline focus-visible:outline-primary ${profile ? "size-11" : compact ? "size-6" : "h-10 w-9 md:h-8 md:w-7"}`}
          onClick={async () => {
            if (value === rating) return;
            setSaving(true);
            setError(false);
            try { await onSave(value); } catch { setError(true); } finally { setSaving(false); }
          }}>{icon}</button> : <span key={value} className={`inline-grid place-items-center ${profile ? "size-11" : ""}`}>{icon}</span>;
      })}
      <span className={compact || profile ? "sr-only" : "ml-1 text-xs text-slate"} aria-live="polite">{saving ? (th ? "กำลังบันทึก" : "Saving") : label}</span>
    </span>
    {error ? <span role="alert" className="text-xs text-scarlet">{th ? "บันทึกคะแนนไม่ได้ กรุณารีเฟรชแล้วลองอีกครั้ง" : "Could not save the rating. Refresh and try again."}</span> : null}
  </span>;
}
