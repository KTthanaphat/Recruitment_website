export type Language = "en" | "th";

export type Role = "system_admin" | "admin_recruiter" | "site_recruiter" | "viewer";

export type RequisitionStatus = "ongoing" | "filled" | "cancel";

export type RequisitionRequestType = "New" | "Replacement";

export type ProcessStage =
  | "First Contact"
  | "Phone Screen"
  | "HR Interview"
  | "Line Interview"
  | "Test"
  | "Reference Check"
  | "Offer"
  | "Rejected"
  | "Withdrawn";

export type ResultValue = 0 | 1 | null;

export type Profile = {
  id: string;
  email: string | null;
  full_name: string | null;
  nickname: string | null;
  site: string | null;
  role: Role;
  created_at: string;
  updated_at: string;
};

export type Requisition = {
  is_secret?: boolean;
  doc_id: string;
  is_priority?: boolean;
  pr_approved_date: string | null;
  site: string;
  position: string;
  department: string;
  section: string | null;
  level: string | null;
  head_count: number;
  person_in_charge: string | null;
  line_manager: string | null;
  request_type: RequisitionRequestType;
  replacement_names: string | null;
  status: RequisitionStatus;
  created_at: string;
  updated_at: string;
};

export type RequisitionLog = {
  log_id: number;
  doc_id: string;
  log_date: string;
  status: RequisitionStatus;
  remark: string | null;
  created_at: string;
};

export type PositionGroup = {
  is_secret?: boolean;
  group_id: string;
  group_position: string;
  channel_fb: boolean;
  channel_jobthai: boolean;
  channel_jobtopgun: boolean;
  channel_jobdb: boolean;
  channel_jobbkk: boolean;
  channel_linkedin: boolean;
  channel_walkin: boolean;
  channel_referral: boolean;
  channel_others: boolean;
  created_at: string;
  updated_at: string;
};

export type DocumentGroup = {
  doc_group_id: string;
  doc_id: string;
  group_id: string | null;
  group_position: string;
  channel_fb: boolean;
  channel_jobthai: boolean;
  channel_jobtopgun: boolean;
  channel_jobdb: boolean;
  channel_jobbkk: boolean;
  channel_linkedin: boolean;
  channel_walkin: boolean;
  channel_referral: boolean;
  channel_others: boolean;
  created_at: string;
  updated_at: string;
};

export type ApplicationSourcingType = "passive" | "active";

export type Candidate = {
  home_site?: string;
  created_by?: string;
  responsible_recruiter_id?: string | null;
  position_interests?: string | null;
  application_id?: string;
  application_state?: "active" | "closed";
  rating?: number | null;
  sourcing_type?: ApplicationSourcingType | null;
  candidate_id: string;
  name: string;
  nickname: string | null;
  phone_no: string | null;
  email: string | null;
  /** Legacy source requisition link. New candidates are group-level and leave this empty. */
  doc_group_id: string | null;
  group_id: string | null;
  channel: string | null;
  ref_name: string | null;
  first_contact_date: string | null;
  candidate_folder_url: string | null;
  created_at: string;
  updated_at: string;
};

export type CandidateProfile = Omit<Candidate, "application_id" | "application_state" | "sourcing_type" | "rating"> & { home_site: string | null };
export type CandidateApplication = {
  application_id: string;
  candidate_id: string;
  group_id: string;
  sourcing_type?: ApplicationSourcingType | null;
  rating?: number | null;
  state: "active" | "closed";
  closure_reason: string | null;
  closed_at: string | null;
  created_by: string | null;
  version: number;
  created_at: string;
  updated_at: string;
};
export type ApplicationAssignment = {
  assignment_id: string;
  application_id: string;
  group_id: string;
  from_group_id: string | null;
  started_at: string;
  ended_at: string | null;
  actor_id: string | null;
  reason: string | null;
  attribution_inferred: boolean;
};
export type MaskedCandidateSummary = { candidate_id: string; position_interests: string | null; created_by: string; creator_label: string; created_at: string };
export type CandidateProfileCapabilities = { candidate_id: string; creator_label: string; can_edit: boolean; can_read_note: boolean; can_edit_note: boolean; can_add_application: boolean; is_unmatched?: boolean; note_editor_label?: string | null };
export type ApplicationDestination = { group_id: string; group_position: string; sites: string[]; owners: string[]; doc_ids: string[] };
export type CandidateNote = {
  updated_at?: string;
  updated_by?: string | null;
  version?: number;
  note_id: string;
  candidate_id: string;
  body: string;
  created_by: string | null;
  created_at: string;
};
export type EnrichedApplication = EnrichedCandidate & { application_id: string };
export type CandidateReferenceStatus = "available" | "unavailable" | "archived";
export type CandidateReferenceChannel = "phone" | "email" | "line" | "other";

/** A contactable employment reference, separate from the candidate sourcing-referral field. */
export type CandidateReference = {
  reference_id: string;
  candidate_id: string;
  reference_name: string;
  relationship: string;
  channel_type: CandidateReferenceChannel;
  channel_value: string;
  other_channel_label: string | null;
  status: CandidateReferenceStatus;
  status_reason: string | null;
  created_by: string | null;
  updated_by: string | null;
  created_at: string;
  updated_at: string;
};

/** The single final conversation record for one available reference. */
export type CandidateReferenceCheck = {
  application_id?: string;
  check_id: string;
  reference_id: string;
  checked_date: string;
  duration_minutes: number;
  conversation_summary: string;
  checked_by: string | null;
  created_at: string;
  updated_at: string;
};

export type RecruitmentLog = {
  application_id?: string;
  entry_assignment_id?: string;
  outcome_assignment_id?: string | null;
  log_id: number;
  candidate_id: string;
  log_date: string;
  recruitment_process: ProcessStage;
  round: number;
  interviewer: string | null;
  result: ResultValue;
  remark: string | null;
  estimated_action_date?: string | null;
  created_at: string;
  updated_at?: string;
  stage_instance_id?: string | null;
  outcome_date?: string | null;
  outcome_interviewer?: string | null;
  outcome_remark?: string | null;
  failure_actor?: "candidate" | "company" | null;
  failure_main_reason_id?: string | null;
  failure_detail_reason_id?: string | null;
  failure_reason_snapshot?: { actor: "candidate" | "company"; main_th: string; main_en: string; detail_th: string; detail_en: string } | null;
  outcome_recorded_at?: string | null;
  pending_edited_at?: string | null;
  pending_edited_by?: string | null;
  record_origin?: "user" | "auto" | "migration" | "correction" | null;
  migration_note?: string | null;
  superseded_at?: string | null;
  superseded_by_stage_instance_id?: string | null;
  superseded_reason?: string | null;
  pipeline_reversed?: boolean;
  pipeline_returned_at?: string | null;
  pipeline_return_from?: ProcessStage | null;
  pipeline_return_kind?: "move_back" | "restore" | null;
};

/** A pending process entry, kept separate from its eventual outcome for audit-safe UI. */
export type ActiveProcessStage = Extract<ProcessStage, "Phone Screen" | "HR Interview" | "Line Interview" | "Test" | "Reference Check" | "Offer">;

export type PendingStatusDetail = {
  openedDate: string;
  estimatedActionDate: string | null;
  interviewer: string | null;
  remark: string | null;
  editedAt: string | null;
  editedBy: string | null;
};

/** The pass/fail entry which resolves a pending process entry. */
export type OutcomeStatusDetail = {
  result: "pass" | "fail";
  date: string;
  interviewer: string | null;
  remark: string | null;
  recordedAt: string;
};

export type PipelineStageRecord = {
  logId: number;
  stageInstanceId: string;
  candidateId: string;
  stage: ActiveProcessStage;
  round: number;
  pending: PendingStatusDetail;
  outcome: OutcomeStatusDetail | null;
  origin: "user" | "auto" | "migration" | "correction";
  migrationNote: string | null;
  updatedAt: string;
};

export type Offer = {
  application_id?: string;
  offer_id: number;
  candidate_id: string;
  doc_id: string;
  accepted_date: string | null;
  first_working_date: string | null;
  start_confirmation: "started" | "did_not_start" | null;
  start_confirmed_at: string | null;
  start_confirmed_by: string | null;
  start_confirmation_reason: string | null;
  remark: string | null;
  created_at: string;
  updated_at: string;
};

export type SourcingWeeklyUpdate = {
  group_id: string;
  week_start: string;
  channel_fb: boolean;
  channel_jobthai: boolean;
  channel_jobtopgun: boolean;
  channel_jobdb: boolean;
  channel_jobbkk: boolean;
  channel_linkedin: boolean;
  channel_walkin: boolean;
  channel_referral: boolean;
  channel_others: boolean;
  applicants_fb: number | null;
  applicants_jobthai: number | null;
  applicants_jobtopgun: number | null;
  applicants_jobdb: number | null;
  applicants_jobbkk: number | null;
  applicants_linkedin: number | null;
  applicants_walkin: number | null;
  applicants_referral: number | null;
  applicants_others: number | null;
  updated_by: string | null;
  created_at: string;
  updated_at: string;
};

export type VacancyWaterfallCategory = "Week Start" | "Open" | "Filled" | "Total";

export type VacancyRequestType = RequisitionRequestType;

export type VacancyWeeklySnapshot = {
  snapshot_id: number;
  week_start: string;
  waterfall_category: VacancyWaterfallCategory;
  site: string;
  request_type: VacancyRequestType;
  vacancy_count: number;
  updated_by: string | null;
  created_at: string;
  updated_at: string;
};

export type ChangeLog = {
  is_secret?: boolean;
  log_id: number;
  entity: string;
  entity_id: string;
  action: string;
  changed_at: string;
  changed_by: string | null;
  changed_by_email: string | null;
  old_data: Record<string, unknown> | null;
  new_data: Record<string, unknown> | null;
};

export type RejectionLetterLanguage = "th" | "en";
export type RejectionLetterDraftStatus = "creating" | "draft_created" | "sending" | "sent" | "failed";

export type RejectionLetterTemplate = {
  template_id: string;
  name: string;
  language: RejectionLetterLanguage;
  subject_template: string;
  body_template: string;
  active: boolean;
  version: number;
  created_by: string | null;
  updated_by: string | null;
  created_at: string;
  updated_at: string;
};

export type RejectionLetterDraft = {
  draft_id: string;
  candidate_id: string;
  failed_stage_instance_id: string;
  template_id: string | null;
  template_version: number | null;
  language: RejectionLetterLanguage;
  recipient_email: string;
  subject: string;
  body: string;
  status: RejectionLetterDraftStatus;
  shared_mailbox: string | null;
  outlook_draft_id: string | null;
  flow_run_id: string | null;
  response_metadata: Record<string, unknown> | null;
  failure_summary: string | null;
  retry_of_draft_id: string | null;
  created_by: string | null;
  created_at: string;
  finalized_at: string | null;
};

export type RejectionReason = {
  reason_id: string;
  reason_kind: "main" | "detail";
  actor: "candidate" | "company";
  parent_id: string | null;
  label_th: string;
  label_en: string;
  sort_order: number;
  active: boolean;
  created_at: string;
  updated_at: string;
};

export type InterviewMeetingStatus = "creating" | "scheduled" | "rescheduling" | "cancelling" | "cancelled" | "failed";
export type InterviewInvitationTemplate = {
  template_id: string;
  name: string;
  language: RejectionLetterLanguage;
  subject_template: string;
  body_template: string;
  active: boolean;
  version: number;
  created_by: string | null;
  updated_by: string | null;
  created_at: string;
  updated_at: string;
};
export type InterviewMeeting = {
  meeting_id: string; candidate_id: string; stage_instance_id: string; stage: "HR Interview" | "Line Interview";
  starts_at: string; ends_at: string; interviewer_emails: string[]; note: string | null; status: InterviewMeetingStatus;
  organizer_mailbox: string | null; teams_event_id: string | null; join_url: string | null; flow_run_id: string | null;
  invitation_template_id: string | null; invitation_template_version: number | null; invitation_language: RejectionLetterLanguage | null;
  invitation_subject: string | null; invitation_body: string | null;
  failure_summary: string | null; created_by: string | null; created_at: string; updated_at: string;
};

export type DashboardData = {
  masked_candidate_pool?: MaskedCandidateSummary[];
  candidate_profile_capabilities?: CandidateProfileCapabilities[];
  application_destinations?: ApplicationDestination[];
  candidate_applications?: CandidateApplication[];
  candidate_application_assignments?: ApplicationAssignment[];
  candidate_notes?: CandidateNote[];
  profile: Profile | null;
  profiles: Profile[];
  requisitions: Requisition[];
  requisition_logs: RequisitionLog[];
  position_groups: PositionGroup[];
  document_groups: DocumentGroup[];
  candidates: Candidate[];
  candidate_references: CandidateReference[];
  candidate_reference_checks: CandidateReferenceCheck[];
  recruitment_logs: RecruitmentLog[];
  /** Includes superseded rows for the Pipeline Table audit-history filter. */
  recruitment_log_history: RecruitmentLog[];
  rejection_reasons: RejectionReason[];
  offers: Offer[];
  sourcing_weekly_updates: SourcingWeeklyUpdate[];
  vacancy_weekly_snapshots: VacancyWeeklySnapshot[];
  change_logs: ChangeLog[];
  rejection_letter_templates: RejectionLetterTemplate[];
  rejection_letter_drafts: RejectionLetterDraft[];
  interview_invitation_templates: InterviewInvitationTemplate[];
  interview_meetings: InterviewMeeting[];
};

export type EnrichedRequisition = Requisition & {
  sourcing_group_ids: string[];
  candidate_count: number;
  accepted_count: number;
  open_headcount: number;
  sla_restart_date: string | null;
};

export type EnrichedCandidate = Candidate & {
  doc_id: string | null;
  doc_ids: string[];
  group_id: string | null;
  group_position: string | null;
  sites: string[];
  person_in_charges: string[];
  site: string | null;
  person_in_charge: string | null;
  latest_process: ProcessStage | "No activity";
  latest_result: ResultValue;
  latest_log_date: string | null;
  accepted_date: string | null;
};

export type EnrichedOffer = Offer & {
  candidate_name: string | null;
  position: string | null;
  level: string | null;
  site: string | null;
  person_in_charge: string | null;
  request_type: RequisitionRequestType | null;
  /** Reduced server-list fields used when the complete offer/requisition ledgers are not loaded. */
  head_count?: number;
  accepted_count?: number;
  status?: string;
  age_days?: number | null;
};

/** Read-only, company-wide data intentionally exposed to the Dashboard report only. */
export type DashboardReportData = {
  requisitions: Requisition[];
  requisition_logs: RequisitionLog[];
  offers: Offer[];
};

export type EnrichedSourcingGroup = {
  group_id: string;
  group_position: string;
  sites: string[];
  owners: string[];
  doc_ids: string[];
  open_headcount: number;
  candidate_count: number;
  channel_fb: boolean;
  channel_jobthai: boolean;
  channel_jobtopgun: boolean;
  channel_jobdb: boolean;
  channel_jobbkk: boolean;
  channel_linkedin: boolean;
  channel_walkin: boolean;
  channel_referral: boolean;
  channel_others: boolean;
  latest_update: SourcingWeeklyUpdate | null;
  demand_count?: number;
  filled_count?: number;
  active_candidate_count?: number;
  readiness_label?: string | null;
  readiness_count?: number;
  readiness_total?: number;
  latest_saved_at?: string | null;
};

/** Operational sourcing projection, without candidate or Pipeline aggregates. */
export type SourcingRecordGroup = Pick<EnrichedSourcingGroup,
  "group_id" | "group_position" | "sites" | "owners" | "doc_ids" | "open_headcount" |
  "channel_fb" | "channel_jobthai" | "channel_jobtopgun" | "channel_jobdb" | "channel_jobbkk" |
  "channel_linkedin" | "channel_walkin" | "channel_referral" | "channel_others" | "latest_update">;
export type SourcingRecordRow = {
  group: SourcingRecordGroup;
  week_start: string;
  update: SourcingWeeklyUpdate | null;
  status: "saved" | "needs_recording";
};

/** A saved or expected Monday slot within one position group's sourcing lifecycle. */
export type SourcingLifecycleRow = {
  group: EnrichedSourcingGroup;
  week_start: string;
  update: SourcingWeeklyUpdate | null;
  status: "saved" | "needs_recording";
};

export type EnrichedUnmatchedSourcingGroup = {
  group_id: string;
  group_position: string;
  channel_fb: boolean;
  channel_jobthai: boolean;
  channel_jobtopgun: boolean;
  channel_jobdb: boolean;
  channel_jobbkk: boolean;
  channel_linkedin: boolean;
  channel_walkin: boolean;
  channel_referral: boolean;
  channel_others: boolean;
  created_at: string;
  updated_at: string;
};

export type ViewId =
  | "home"
  | "dashboard"
  | "configuration"
  | "workspace"
  | "requisitions"
  | "candidates"
  | "pipeline"
  | "offers"
  | "sourcing"
  | "admin"
  | "audit";

export type WorkspaceSection = "overview" | "sourcing" | "pipeline" | "offer" | "activity";

export type OfferDraftDefaults = {
  applicationId?: string;
  candidateId?: string;
  docId?: string;
  proposedAcceptedDate?: string;
};

export type OfferPassHandoff = {
  applicationId?: string;
  candidateId: string;
  docId: string;
  passedDate: string;
};

export type HiringJourneyStepId =
  | "requisition"
  | "setup"
  | "sourcing"
  | "candidates"
  | "pipeline"
  | "offer"
  | "closure";

export type HiringJourneyStepState = "completed" | "current" | "attention" | "blocked" | "not_started";

export type WorkspaceActionRequest =
  | { kind: "requisition.create" }
  | { kind: "requisition.edit" | "requisition.status"; docId: string }
  | { kind: "group.create"; docId?: string }
  | { kind: "group.match"; docId: string; groupId?: string }
  | { kind: "sourcing.update"; groupId: string; weekStart: string; payload?: Record<string, unknown> }
  | { kind: "candidate.create"; docGroupIds: string[] }
  | {
      kind: "candidate.process";
      applicationId?: string;
      candidateId: string;
      intent: "start" | "advance" | "maintain_test" | "update_offer" | "manual";
      targetStage?: ProcessStage;
    }
  | ({ kind: "offer.upsert"; offerId?: number } & OfferDraftDefaults)
  | { kind: "record.open"; entity: "candidate" | "requisition"; id: string };

export type RpcResult = {
  ok: boolean;
  id?: string;
  error?: string;
  offer_handoff?: {
    application_id?: string;
    candidate_id: string;
    passed_date: string;
    group_id?: string | null;
    requisitions?: Array<{ doc_id: string }>;
  } | null;
};
