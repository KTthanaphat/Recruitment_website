import { BadgeCheck, BriefcaseBusiness, Check, Circle, ClipboardCheck, Clock3, FileText, Phone, ShieldCheck, UserRoundCheck, X } from "lucide-react";
import {
  isDerivedResumeScreeningStage,
  PIPELINE_JOURNEY_STAGES,
  pipelineDisplayLabel,
  type PipelineDisplayStage
} from "@/lib/constants";
import { translate } from "@/lib/i18n/dictionary";
import type { Language, ProcessStage, RecruitmentLog } from "@/types/recruitment";

export type StageRailState = "passed" | "pending" | "failed" | "unreached";

type StageRailProps = {
  logs?: RecruitmentLog[];
  currentStage?: ProcessStage | "No activity" | null;
  currentResult?: number | null;
  compact?: boolean;
  label?: string;
  language?: Language;
  ariaLabel?: string;
  showSummary?: boolean;
  variant?: "default" | "candidate-workspace";
  /** Keeps Home's compact rail while using the Candidate Detail stage icons. */
  showStageIcons?: boolean;
  bareStageIcons?: boolean;
  showConnectors?: boolean;
};

export function StageRail({ logs, currentStage, currentResult, compact = false, label, language = "en", ariaLabel, showSummary = compact, variant = "default", showStageIcons = false, bareStageIcons = false, showConnectors = true }: StageRailProps) {
  const workspace = variant === "candidate-workspace";
  const currentPendingStage = logs?.find((log) => log.result === null)?.recruitment_process;
  const activeStage = currentStage && currentStage !== "No activity" ? currentStage : undefined;
  const activeIndex = activeStage ? PIPELINE_JOURNEY_STAGES.indexOf(activeStage) : -1;
  const hasCandidateRecord = Boolean(activeStage) || Boolean(logs?.length);
  const stageItems = PIPELINE_JOURNEY_STAGES.map((stage, index) => {
    const state = logs
      ? stageStateFromLogs(logs, stage, currentPendingStage, hasCandidateRecord)
      : stageStateFromCurrent(stage, index, activeIndex, currentResult, hasCandidateRecord);
    return {
      stage,
      state,
      isCurrent: !isDerivedResumeScreeningStage(stage) && activeStage === stage && state !== "passed"
    };
  });
  const summaryItem = stageItems.find((item) => item.state === "pending")
    ?? stageItems.find((item) => item.isCurrent)
    ?? [...stageItems].reverse().find((item) => item.state === "failed" || item.state === "passed");
  const summary = summaryItem
    ? `${pipelineDisplayLabel(summaryItem.stage, language)}: ${stageStateLabel(language, summaryItem.state)}`
    : translate(language, "noActivity");

  return (
    <div className={compact ? "relative z-0 grid gap-1.5" : variant === "candidate-workspace" ? "relative z-0 overflow-x-auto pb-1 pt-4" : "relative z-0 rounded-lg bg-white px-4 py-4"}>
      {label ? <h4 className={compact ? "text-xs font-semibold text-navy" : "mb-4 font-semibold text-navy"}>{label}</h4> : null}
      <ol
        aria-label={ariaLabel ?? label ?? translate(language, "candidatePipelineJourney")}
        className={compact ? `relative z-0 grid ${showStageIcons ? "h-8 w-44" : "h-4 w-36"} max-w-full items-center` : `relative z-0 grid md:grid-cols-7 md:gap-2 md:justify-items-center ${workspace ? "min-w-0 grid-cols-7 justify-items-center max-md:[container-type:inline-size]" : "min-w-[44rem] gap-4"}`}
        style={compact ? { gridTemplateColumns: `repeat(${stageItems.length}, minmax(0, 1fr))` } : undefined}
      >
        {compact && showConnectors ? (
          <span
            className={`absolute top-1/2 z-0 grid ${showStageIcons ? "h-0.5" : "h-1"} -translate-y-1/2 overflow-hidden rounded-full`}
            style={{
              left: `${50 / stageItems.length}%`,
              right: `${50 / stageItems.length}%`,
              gridTemplateColumns: `repeat(${Math.max(stageItems.length - 1, 1)}, minmax(0, 1fr))`
            }}
            aria-hidden="true"
          >
            {stageItems.slice(0, -1).map((item, index) => (
              <span
                key={`${item.stage}-connector`}
                data-stage-connector={`${item.stage}->${stageItems[index + 1]?.stage}`}
                data-stage-connector-state={stageConnectorState(item.state, stageItems[index + 1]?.state)}
                className={`${showStageIcons ? "h-0.5" : "h-1"} ${stageConnectorClass(item.state, stageItems[index + 1]?.state)}`}
              />
            ))}
          </span>
        ) : null}
        {stageItems.map(({ stage, state, isCurrent }, index) => {
          const nextState = stageItems[index + 1]?.state;
          if (compact) {
            return (
              <li
                key={stage}
                className="relative z-[1] grid place-items-center"
                title={`${pipelineDisplayLabel(stage, language)}: ${stageStateLabel(language, state)}`}
              >
                <span data-stage-icon={showStageIcons ? stage : undefined} className={bareStageIcons ? `grid size-7 shrink-0 place-items-center ${state === "passed" ? "text-[#146EFA]" : state === "pending" ? "text-[#B77900]" : "text-slate"}` : `grid shrink-0 place-items-center rounded-full ${showStageIcons ? (isCurrent ? "size-8" : "size-7") : (isCurrent ? "size-3.5" : "size-3")} ${stageDotClass(state, isCurrent, showStageIcons || variant === "candidate-workspace")} ring-2 ring-white`} aria-hidden="true">
                  {showStageIcons ? <StageIcon stage={stage} state={state} current={isCurrent} workspace /> : null}
                </span>
                <span className="sr-only">{pipelineDisplayLabel(stage, language)}: {stageStateLabel(language, state)}</span>
              </li>
            );
          }

          return (
            <li
              key={stage}
              aria-label={variant === "candidate-workspace" ? `${pipelineDisplayLabel(stage, language)}: ${stageStateLabel(language, state)}` : undefined}
              className={`relative z-[1] grid items-start gap-3 md:flex md:w-full md:flex-col md:items-center md:text-center ${workspace ? "w-full justify-items-center" : "grid-cols-[1.5rem_minmax(0,1fr)]"}`}
            >
              {index < PIPELINE_JOURNEY_STAGES.length - 1 ? (
                <>
                  {!workspace ? <span data-stage-connector={`${stage}->${stageItems[index + 1]?.stage}`} data-stage-connector-state={stageConnectorState(state, nextState)} className={`absolute left-3 top-6 h-[calc(100%+1rem)] w-1 rounded-full md:hidden ${stageConnectorClass(state, nextState)}`} aria-hidden="true" /> : null}
                  <span data-stage-connector={`${stage}->${stageItems[index + 1]?.stage}`} data-stage-connector-state={stageConnectorState(state, nextState)} className={`absolute z-0 h-1 rounded-full ${workspace ? "left-1/2 -right-1/2 top-1/2 -translate-y-1/2 md:left-[calc(50%+1.5rem)] md:right-[calc(-50%+1.5rem)] md:top-6 md:translate-y-0" : "hidden left-[calc(50%+0.75rem)] right-[calc(-50%+0.75rem)] top-3 md:block"} ${stageConnectorClass(state, nextState)}`} aria-hidden="true" />
                </>
              ) : null}
              <span className={`relative z-[1] grid shrink-0 place-items-center rounded-full md:mx-auto ${workspace ? "size-[clamp(1rem,9cqi,2.5rem)] ring-2 max-md:shadow-none max-md:[&>svg]:size-[55%] md:size-12 md:ring-4" : (isCurrent ? "size-8 ring-4" : "size-6 ring-4")} ${stageDotClass(state, isCurrent, variant === "candidate-workspace")}`}>
                <StageIcon stage={stage} state={state} current={isCurrent} workspace={workspace} />
                {variant === "candidate-workspace" && state === "passed" ? <span className="absolute -bottom-0.5 -right-0.5 grid size-[clamp(.5rem,3cqi,.875rem)] place-items-center rounded-full bg-[#16A34A] text-white ring-1 ring-white md:-bottom-1 md:-right-1 md:size-5 md:ring-2" aria-hidden="true"><Check className="size-3/4 md:size-3" strokeWidth={3} /></span> : null}
              </span>
              <div className={`min-w-0 md:mt-2 md:flex md:flex-col md:items-center md:justify-start ${workspace ? "hidden" : ""}`}>
                <p className="text-xs font-semibold leading-tight text-navy">{pipelineDisplayLabel(stage, language)}</p>
                {variant !== "candidate-workspace" ? <p className="mt-1 text-xs font-medium text-slate">{stageStateLabel(language, state)}</p> : null}
              </div>
            </li>
          );
        })}
      </ol>
      {showSummary ? <p className="text-[11px] font-medium text-slate">{summary}</p> : null}
    </div>
  );
}

function stageStateFromLogs(logs: RecruitmentLog[], stage: PipelineDisplayStage, currentPendingStage?: ProcessStage, hasCandidateRecord = false): StageRailState {
  if (isDerivedResumeScreeningStage(stage)) return hasCandidateRecord ? "passed" : "unreached";
  const stageLogs = logs.filter((log) => log.recruitment_process === stage).sort((a, b) => b.log_id - a.log_id);
  const latest = stageLogs[0];
  if (!latest) return "unreached";
  if (latest.result === 0) return "failed";
  if (latest.result === 1) return "passed";
  return currentPendingStage === stage ? "pending" : "unreached";
}

function stageStateFromCurrent(stage: PipelineDisplayStage, index: number, activeIndex: number, currentResult?: number | null, hasCandidateRecord = false): StageRailState {
  if (isDerivedResumeScreeningStage(stage)) return hasCandidateRecord ? "passed" : "unreached";
  if (activeIndex === -1) return "unreached";
  if (index < activeIndex) return "passed";
  if (index > activeIndex) return "unreached";
  if (currentResult === 0) return "failed";
  if (currentResult === 1) return "passed";
  return "pending";
}

function stageDotClass(state: StageRailState, current: boolean, workspace = false) {
  if (state === "passed") return current ? "bg-primary ring-[#BFEFFF] text-white shadow-[0_0_0_1px_rgba(255,255,255,0.85),0_6px_18px_rgb(var(--app-primary-rgb)/0.24)]" : "bg-primary ring-[#E4F8FF] text-white";
  if (state === "failed") return current ? "bg-scarlet ring-[#FFE1E1] text-white" : "bg-scarlet ring-[#FFF1F0] text-white";
  if (state === "pending") return current ? `bg-[#FFD43B] ring-[#FFF2A8] ${workspace ? "text-white" : "text-navy"} shadow-[0_0_0_1px_rgba(255,255,255,0.9),0_6px_18px_rgba(255,212,59,0.28)]` : `bg-[#FFD43B] ring-[#FFF8D6] ${workspace ? "text-white" : "text-navy"}`;
  return workspace ? "bg-[#EEF1F4] ring-[#F7F8FA] text-[#667085]" : "bg-[#DDEBFF] ring-[#F5FAFF] text-slate";
}

function stageConnectorState(state: StageRailState, nextState?: StageRailState) {
  return nextState === "failed" || nextState === "pending"
    ? nextState
    : state === "passed" && nextState === "passed"
      ? "passed"
      : "unreached";
}

function stageConnectorClass(state: StageRailState, nextState?: StageRailState) {
  const segmentState = stageConnectorState(state, nextState);
  if (segmentState === "failed") return "bg-scarlet";
  if (segmentState === "pending") return "bg-[#FFD43B]";
  if (segmentState === "passed") return "bg-primary";
  return "bg-[#DCEBFF]";
}

export function JourneyStageIcon({ stage, size = 18 }: { stage: PipelineDisplayStage; size?: number }) {
  const Icon = stage === "Resume Screening" ? FileText : stage === "Phone Screen" ? Phone : stage === "HR Interview" ? UserRoundCheck : stage === "Line Interview" ? BadgeCheck : stage === "Test" ? ClipboardCheck : stage === "Reference Check" ? ShieldCheck : BriefcaseBusiness;
  return <Icon size={size} strokeWidth={2.2} aria-hidden="true" />;
}

function StageIcon({ stage, state, current, workspace }: { stage: PipelineDisplayStage; state: StageRailState; current: boolean; workspace: boolean }) {
  if (workspace) return <JourneyStageIcon stage={stage} size={state === "pending" || current ? 22 : 18} />;
  if (!current) return null;
  if (state === "passed") return <Check size={14} strokeWidth={3} />;
  if (state === "failed") return <X size={14} strokeWidth={3} />;
  if (state === "pending") return <Clock3 size={14} strokeWidth={2.5} />;
  return <Circle size={10} strokeWidth={3} />;
}

function stageStateLabel(language: Language, state: StageRailState) {
  if (state === "passed") return translate(language, "passed");
  if (state === "failed") return translate(language, "failed");
  if (state === "pending") return translate(language, "current");
  return translate(language, "notReached");
}

/** Reuses Journey state colors and stage icons for actual history events. */
export function PipelineStageMarker({stage,state}:{stage:PipelineDisplayStage;state:StageRailState}) { return <span aria-hidden="true" className={"relative z-[1] grid size-10 shrink-0 place-items-center rounded-full ring-2 ring-white "+stageDotClass(state,state==="pending",true)}><StageIcon stage={stage} state={state} current={state==="pending"} workspace/>{state==="passed"?<span className="absolute -bottom-1 -right-1 grid size-4 place-items-center rounded-full bg-[#16A34A] text-white ring-2 ring-white"><Check size={10} strokeWidth={3}/></span>:null}</span>; }
