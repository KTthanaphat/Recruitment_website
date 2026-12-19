"use client";

import { useState } from "react";
import { ArrowLeft } from "lucide-react";
import { Button } from "@/components/ui/Button";
import { Modal } from "@/components/ui/Modal";
import { ACTIVE_PIPELINE_STAGES, processIndex, processLabel } from "@/lib/constants";
import { compareApplicationLogs } from "@/lib/application-stage-order";
import type { CandidateApplication, Language, Offer, ProcessStage, RecruitmentLog } from "@/types/recruitment";

export type StageReturn = {
  application: CandidateApplication;
  current: RecruitmentLog;
  stages: ProcessStage[];
  restore: boolean;
  initialTarget?: ProcessStage;
};

export function getStageReturnOptions(application: CandidateApplication, logs: RecruitmentLog[], offers: Offer[]): StageReturn | null {
  const history = logs.filter(log => log.application_id === application.application_id);
  const latest = history.filter(log => !log.superseded_at && !log.superseded_by_stage_instance_id && ACTIVE_PIPELINE_STAGES.includes(log.recruitment_process)).sort((a,b) => compareApplicationLogs(b,a))[0];
  const restore = application.state === "closed" && application.closure_reason === "failed_stage" && latest?.result === 0;
  const hasOffer = offers.some(offer => offer.application_id === application.application_id &&
    (offer.start_confirmation === "started" || (offer.accepted_date && offer.start_confirmation !== "did_not_start")));
  const stages = latest ? ACTIVE_PIPELINE_STAGES.filter(stage => (restore ? processIndex(stage) <= processIndex(latest.recruitment_process) : processIndex(stage) < processIndex(latest.recruitment_process)) && history.some(log => log.recruitment_process === stage)) : [];

  if (!latest?.stage_instance_id || !stages.length || hasOffer || (!restore && application.state !== "active")) return null;
  return { application, current: latest, stages, restore };
}

export function StageReturnModal({ selection, language, onClose, onReturn }: {
  selection: StageReturn;
  language: Language;
  onClose: () => void;
  onReturn: (payload: Record<string, unknown>) => Promise<void>;
}) {
  const th = language === "th";
  const { application, current, stages, restore } = selection;
  const [target, setTarget] = useState<ProcessStage>(selection.initialTarget ?? (restore ? current.recruitment_process : stages[stages.length - 1]));
  const [reason, setReason] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const action = restore ? (th ? "คืนใบสมัคร" : "Restore application") : (th ? "ย้อนขั้นตอน" : "Move back");

  return <Modal open title={action} titleIcon={<ArrowLeft size={19} />} width="max-w-lg" closeDisabled={busy}
    closeLabel={th ? "ปิด" : "Close"} onClose={() => { if (!busy) onClose(); }}>
    <form className="grid gap-4" onSubmit={async event => {
      event.preventDefault();
      if (busy || !reason.trim()) return;
      setBusy(true);
      setError("");
      try {
        await onReturn({ application_id: application.application_id, candidate_id: application.candidate_id,
          expected_stage_instance_id: current.stage_instance_id, expected_updated_at: current.updated_at ?? current.created_at,
          kind: restore ? "restore" : "move_back", stage: target, reason: reason.trim() });
        onClose();
      } catch (failure) {
        const message = failure instanceof Error ? failure.message : "";
        if (message.includes("PIPELINE_RETURN_ACTIVE_APPLICATION_EXISTS")) {
          setError(th ? "ผู้สมัครมีใบสมัครที่เปิดอยู่ในกลุ่มงานนี้แล้ว" : "This candidate already has an active application in this group.");
        } else {
          setError(th ? "บันทึกไม่ได้ กรุณารีเฟรชและตรวจสอบสถานะล่าสุด" : "Could not change the stage. Refresh and check the current application status.");
        }
      } finally { setBusy(false); }
    }}>
      <p className="text-sm text-slate">{th ? "ขั้นตอนปัจจุบัน" : "Current stage"} · {processLabel(current.recruitment_process,language)}</p>
      <label className="grid gap-1 text-sm font-medium text-navy">{th ? "ขั้นตอนปลายทาง" : "Destination stage"}
        <select aria-label={th ? "ขั้นตอนปลายทาง" : "Destination stage"} value={target} onChange={event => setTarget(event.target.value as ProcessStage)} disabled={busy}
          className="min-h-11 rounded-md border border-[#D7DEE8] px-3 text-sm">
          {[...stages].reverse().map(stage => <option key={stage} value={stage}>{processLabel(stage,language)}</option>)}
        </select>
      </label>
      <label className="grid gap-1 text-sm font-medium text-navy">{th ? "เหตุผล (จำเป็น)" : "Reason (required)"}
        <textarea required maxLength={1000} rows={3} value={reason} onChange={event => setReason(event.target.value)} disabled={busy}
          className="rounded-md border border-[#D7DEE8] p-3 text-sm" />
      </label>
      {error ? <p role="alert" className="text-sm text-scarlet">{error}</p> : null}
      <div className="flex flex-wrap justify-end gap-2">
        <Button type="button" size="sm" variant="secondary" disabled={busy} onClick={onClose}>{th ? "ยกเลิก" : "Cancel"}</Button>
        <Button type="submit" size="sm" disabled={busy || !reason.trim()}>{th ? "ยืนยัน" : "Confirm"} {action.toLowerCase()}</Button>
      </div>
    </form>
  </Modal>;
}
