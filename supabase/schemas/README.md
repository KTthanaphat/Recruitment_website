# Declarative Supabase Schemas

[Pipeline scoring and returns](70_pipeline_scoring_and_returns.sql) pairs with [forward migration](../migrations/20261219091620_candidate_pipeline_scoring_and_returns.sql). Apply the migration before using the new frontend. [Product behavior](../../docs/WEBSITE_STRUCTURE.md#pipeline-scoring-and-stage-returns) · [Disposable checks](../../docs/workflows/TEST_ENVIRONMENTS.md#pipeline-scoring-and-returns-fixture).

`66_recruitment_notifications.sql` owns the recipient-scoped in-app notification table, RLS, mark-read RPC, Bangkok-daily private generator, lifecycle triggers, and indexes. Forward migrations `20261108131608_recruitment_notifications.sql`, `20261108133002_notification_lifecycle_triggers.sql`, and `20261108134043_notification_offer_index.sql` were applied to Supabase project `mppnlkldlctvketcsald`; they enable `pg_cron`, schedule `recruitment-notifications-daily` for 02:00 UTC (09:00 Bangkok), resolve or reassign active reminders immediately when offer dates/status or requisition ownership changes, index the offer foreign key, and require one exact recruiter match in migration 20261108135516_notification_exact_recipient.sql. Migration 20261108135700_notification_reactivate_current.sql reopens an existing applicable reminder while preserving its read state. Keep the frontend paired with this database contract and verify recipient RLS plus the `cron.job` entry before release.

These files are the source of truth for the recruitment app database shape.
Edit these files first, then generate and review a migration with the Supabase CLI before deploying.

Recommended workflow:

```powershell
supabase db diff -f describe_change
supabase db reset
supabase db push --dry-run
```

Do not edit the remote database directly in Supabase Studio for schema or RPC changes. Direct remote edits bypass migration history and will not be reflected in future declarative diffs.

## Candidate applications

Additive person/journey schema: [12_candidate_applications.sql](12_candidate_applications.sql). Authorization, assignment stamping and lifecycle: [32_application_context.sql](32_application_context.sql). Versioned profile/create/transfer/note RPCs: [56_candidate_application_rpc.sql](56_candidate_application_rpc.sql); existing stage/offer/reference writes remain in [50_rpc_functions.sql](50_rpc_functions.sql).

Migration evidence and reconciliation live in [feature record](../../docs/work-items/independent-candidate-applications/implementation.md). Preserve legacy IDs/outcomes and original trigger modes during backfill. The legacy application migration stops on missing/ambiguous historical group site; new administrator-created profiles may have no home site. Legacy anchors must be null for several journeys; never select an arbitrary group. Isolated PostgreSQL rehearsal is provided by [rehearse-applications.cjs](../../scripts/rehearse-applications.cjs) and [SQL assertions](../../tests/db/candidate-applications.sql).

Application sourcing type is owned by [12](12_candidate_applications.sql), [56](56_candidate_application_rpc.sql) and [58](58_candidate_profile_contract.sql). [60](60_recruitment_list.sql) projects it into Pipeline history and [61](61_candidate_actions.sql) dispatches correction receipts. [Forward migration](../migrations/20261201085614_application_sourcing_type.sql) pairs with the frontend because application creation requires the new field. Verify with `node scripts/rehearse-profile-contract.cjs --application-sourcing`.

The application edit action combines group and sourcing changes in one transaction. [Forward migration](../migrations/20261201093721_edit_candidate_application.sql). Rehearse with `node scripts/rehearse-profile-contract.cjs --application-sourcing`.

## Creator privacy and single profile note

[13](13_candidate_profile_ownership.sql) owns immutable creator backfill, nullable administrator home site, and one current note/version. [32](32_application_context.sql) owns separate profile/note/application/PIC permissions. [58](58_candidate_profile_contract.sql) is the final profile API contract: redacted pool, capabilities, minimal cross-site destinations, duplicate review, creator-enforced profile v2, and single-note v2. It intentionally supersedes compatibility definitions in 56; old entry points delegate to the final rules. Do not grant profile reads merely to construct a masked row. Rehearse with [profile harness](../../scripts/rehearse-profile-contract.cjs) and [SQL assertions](../../tests/db/candidate-profile-contract.sql). [Feature evidence](../../docs/work-items/candidate-profile-redesign/implementation.md).

## One journey per historical group

[59](59_candidate_group_claims.sql) owns the private candidate/group claim ledger, conflict reconciliation, backfill and mutation triggers. [56](56_candidate_application_rpc.sql) reports `APPLICATION_GROUP_ALREADY_USED` before conflicting creation/transfer. Claims remain when an assignment ends or a journey closes; only the same journey may return. The internal table is not exposed or granted to API users; trigger-only execution is revoked again in [90](90_grants.sql). Existing RPC signatures are unchanged. Rehearse with `node scripts/rehearse-profile-contract.cjs --group-claims`; [SQL cases](../../tests/db/candidate-group-claims.sql), [feature record](../../docs/work-items/candidate-detail-refinement/implementation.md).

## Repeated Line Interview dates

Both derived Pending entry and corrected Outcome propagation must include earlier/later rounds of Line Interview as well as Test. The October 2026 repair migration handles both legacy `log` and current `l` SQL aliases; the original September string replacement missed the legacy alias. Keep the application-scoped definitions in 50 unchanged when repairing an older candidate-scoped project.

Regression: `node scripts/rehearse-repeat-round-dates.cjs tests/db/fixtures/repeat-round-legacy-functions.json supabase/migrations/20261026040217_fix_line_interview_round_date_derivation.sql`. It runs only in disposable PGlite, reproduces the old rejection, then checks Pending edit, Line Interview rounds 2/3 Pass, repeated Test, correction propagation, and replay safety. Authorization helpers are stubbed; this checks date behavior, not RLS. Uses the same temporary `recruitment-db-tools` PGlite dependency as the other rehearsal scripts.

## Dashboard summaries

Production migration 20261217045302_pipeline_timeout_links.sql materializes authorized assignment and document links for Pipeline summaries. The custom range 2025-11-01 through 2026-10-31 passed production administrator and recruiter output parity, and the administrator read completed under the eight-second timeout.

Pipeline & Sources Overview uses `app_dashboard_pipeline_summary_v2`, which returns the scoped funnel, sources, reassignments, and channel options. Version 1 also returns the company waterfall. Production project `sawiklexaafczfmzqhnr` applied the Pipeline Overview migration as version `20261216043257` and the range aggregation migration as version `20261216043303`. The same migrations were recorded in develop as `20261216024102` and `20261216024121`. The follow-up migration `20261216024121_dashboard_pipeline_range_aggregation.sql` aggregates authorized stage history once for all funnel rows and channels. Run `node scripts/rehearse-dashboard-pipeline-overview.cjs` for disposable SQL parity and custom-range timings.

The period-end migration `20261122151557_dashboard_period_end_start_confirmation.sql` adds the Active Requisitions v2 page and extends Performance v1. Supabase recorded the production application as version `20261122155733` under the same migration name. The develop project was inactive on 22 November 2026 and this migration remains pending there. See [reporting behavior](../../docs/WEBSITE_STRUCTURE.md#period-end-requisition-and-start-reporting) and [synthetic SQL rehearsal](../../scripts/rehearse-dashboard-period-end.cjs).

[61_dashboard_summaries.sql](61_dashboard_summaries.sql) owns aggregate Performance, Pipeline, Risk, Rejection, Home, and Sourcing summaries plus bounded Home/calendar/filter-option RPCs. The private Performance helper reads the company requisition feed under a fixed search path and authenticated-profile guard; public wrappers are invoker functions with explicit `authenticated` grants. Operational Home issue feeds and Rejection/Risk detail use bounded cursor pages. Calendar dates are bounded to 62 days and returned through 200-row `(date,id)` cursor pages. Sourcing charts use compact lifecycle aggregates and an optional selected-group stage/channel summary. Rehearse against disposable PGlite using `node scripts/rehearse-dashboard-summaries.cjs`; no connected database is used.

[64_home_welcome_summaries.sql](64_home_welcome_summaries.sql) owns the complete-population Welcome Back and Home banner aggregates. The welcome DTO preserves profile responsibility, PIM eligibility and its calendar-month cutoff; the banner DTO separately preserves header scope and the Home banner's month-prefix acceptance count. Both functions are invoker RPCs with explicit `authenticated` grants. Rehearse SQL against the test-only legacy Welcome helper using `node scripts/rehearse-home-welcome-summaries.cjs`, plus the ordered profile migration replay.

Dashboard report loading migration `20261106032530_dashboard_report_loading.sql` scopes Rejection events, shares Bottleneck history across report windows, and bounds Active Requisition enrichment when membership and sort permit it. Apply it before deploying the frontend that sends Bottleneck Auto. Rehearse with `node scripts/rehearse-profile-contract.cjs --dashboard-report-loading` for disposable full-schema RLS and before/after warm SQL samples. The small fixture and mock browser checks do not establish production latency.

### Independent Home sections

`61_dashboard_summaries.sql` adds `app_home_core_summary_v1(jsonb)` for essential counts only; the legacy combined Home response is unchanged. Work queue and quality remain separate existing invoker RPCs. `64_home_welcome_summaries.sql` reuses authorized populations and offer/close-date aggregates without changing responsibility/PIM results. Migration `20261103023353_home_loading_sections.sql` is additive and must precede the corresponding frontend release. Verify with `node scripts/rehearse-home-loading-contracts.cjs`, `node scripts/rehearse-home-welcome-summaries.cjs`, `node scripts/rehearse-dashboard-summaries.cjs`, and `node scripts/rehearse-profile-contract.cjs`. The dashboard rehearsal accepts `--home-performance` for a synthetic PGlite comparison and saved inner query plans; this is not a production latency or RLS benchmark.

## Committed candidate actions and bounded Pipeline

[61_candidate_actions.sql](61_candidate_actions.sql) adds allowlisted invoker candidate writes with exact-ID authorized receipts and the board location RPC. The application-page query in 60 selects eligible applications before canonical stage/touch processing and materializes page keys before display enrichment. No indexes were added. Migration `20261103080120_candidate_pipeline_latency.sql` precedes the frontend and keeps existing mutation/list interfaces. Run `node scripts/rehearse-profile-contract.cjs --candidate-latency` in disposable PGlite for full-schema RLS, mutation and cursor/location parity; production performance remains a release gate.

## Bounded sourcing records

`60_recruitment_list.sql` adds invoker `app_recruitment_sourcing_records_page_v1` and the `sourcing_records` dispatcher entity. It aggregates authorized requisition/group data without nested group-list or candidate-stage queries. Legacy sourcing APIs remain compatible. Migration `20261103154920_sourcing_records_loading.sql` must precede the frontend. Verify with `node scripts/rehearse-profile-contract.cjs --sourcing-records`; its disposable full-schema RLS fixture also saves an analyzed execution plan under `outputs/sourcing-records/`. No indexes are added; fixture plans do not establish production latency.

## Reconcile deployed recruiter read authorization

Migration `20261104015609_reconcile_recruiter_read_authorization.sql` reconciles the final private read helpers from canonical 30/32 without changing policies or broadening grants, and bounds `app_pipeline_summary_v1` history/offers to its authorized application population. It is a new forward migration; historical migrations are not edited. The deployed November 4 inventory is captured as metadata in `tests/db/fixtures/deployed-authorization-20261104.json`. Rehearse with `node scripts/rehearse-profile-contract.cjs --recruiter-read-upgrade`; it restores the actual live helper and policy definitions inside disposable PGlite before comparing the upgrade. This includes the deployed position-group policy difference from fresh-schema replay. Outputs under `outputs/recruiter-read-upgrade/` are fixture evidence, not production performance. No indexes were added.

## Committed requisition actions

[65_requisition_actions.sql](65_requisition_actions.sql) owns the invoker allowlist wrapper and exact-ID authorized receipts. The status function in 50 adds compatible returned identity/log fields. Migration 20261104063648_requisition_committed_results.sql must precede the frontend. Verify with `node scripts/rehearse-profile-contract.cjs --requisition-actions` in disposable PGlite. Existing validation, audit, automatic status and priority concurrency remain delegated to legacy operations; policies/grants are not broadened. [Delivery evidence](../../docs/work-items/requisition-committed-updates/implementation.md).

The requisition receipt release also requires forward migration 20261104073701_requisition_receipt_projection.sql. It uses existing group/candidate indexes to bound RLS evaluation before counting exact distinct candidates. Main EXPLAIN and rollback timing evidence is recorded in the feature implementation; no index or policy changes are included.

## Candidate deletion

The candidate branch of [50](50_rpc_functions.sql) supports profiles without a legacy group anchor. It collects requisitions from current applications, assignment history, explicit candidate links, legacy anchors and offers before cascading profile deletion; an empty collection is safe. The repair migration preserves each installed deployment's other entity branches and authorization. [Rollback-only SQL checks](../../tests/db/candidate-delete.sql) verify server role denial, talent-pool deletion, application/child cascades, retained shared records/audit and missing-record handling using synthetic fixtures.


Candidate registry column filters and bounded selected-ID export: 60 owns authorized projection predicates and validation; migration 20261108082731_candidate_registry_column_filters.sql is develop-only for local delivery. [Contract](../../docs/WEBSITE_STRUCTURE.md#candidate-registry-column-filters-and-selection), [rollback checks](../../tests/db/candidate-registry-column-filters.sql).


Bounded Requisition selected-ID export: 60 adds optional docIds to all requisition list/count paths. Develop-only local migration 20261108121827_requisition_selected_ids.sql preserves invoker security/signatures. [Contract](../../docs/WEBSITE_STRUCTURE.md#records-captured-selection), [rollback checks](../../tests/db/requisition-selected-ids.sql).




Records list limits: migration 20261108143127_records_dynamic_page_size.sql allows page sizes 1–100 while preserving count-only 0. Applied to mppnlkldlctvketcsald; canonical validators are in 60. [Adaptive pagination](../../docs/design/controls.md#records-tables-and-fixed-pagination).

## Contact lookup and confidential recruitment

[67](67_candidate_contact_lookup.sql) owns normalized exact-contact compatibility endpoints and v2 invoker lookup/application pages. The phone substring migration `20261123050257_candidate_lookup_phone_substring.sql` matches at least four consecutive digits and was applied to production as version `20261125045456`; active-only filtering precedes pagination. V1 contact lookup remains exact. See [prefix rollout and checks](../../docs/work-items/candidate-lookup-prefix/implementation.md). [29](29_confidentiality_primitives.sql) owns the private confidentiality predicates and security-invoker report populations; existing authorization/list/report files consume them. [68](68_confidential_requisitions.sql) owns transition/link/transfer triggers, guarded reveal/link-review APIs, unlinked-group paging, and notification/audit restrictions. `is_secret` columns originate in 10. Operational permissions and report eligibility have separate owners; preserve both when extending feeds or exports.

Run `node scripts/rehearse-profile-contract.cjs --contact-lookup --confidentiality` and `node scripts/rehearse-confidentiality-fresh.cjs`. The fresh fixture stubs extension installation/cron delivery; do not infer live scheduler or performance verification. [Migration rollout and exact limits](../../docs/work-items/confidential-recruitment/implementation.md).


## Today’s Work metric lists

[69_home_metric_drilldowns.sql](69_home_metric_drilldowns.sql) owns the additive authenticated invoker page. Migration `20261114081339_home_metric_drilldowns.sql` was CLI-generated and applied to `mppnlkldlctvketcsald` before enabling the UI. Existing aggregates remain unchanged; maintain parity whenever they change. Run `node scripts/rehearse-home-metrics.cjs` using existing disposable PGlite tooling (`RECRUITMENT_DB_TOOLS` overrides its installation root). [Behavior and verification](../../docs/work-items/home-work-metrics/implementation.md).
