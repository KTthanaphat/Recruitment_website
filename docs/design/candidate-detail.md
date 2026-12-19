# Candidate Detail design

Reference symbols: `CandidateDetailHeader`, `buildRecordDetail`, `DetailGrid`, `SectionHeading`, `DetailDisclosure` in [RecruitmentWorkspace](../../src/components/RecruitmentWorkspace.tsx), plus [StageRail](../../src/components/ui/StageRail.tsx), [Drawer](../../src/components/ui/Drawer.tsx), [Operations](../../src/components/ui/Operations.tsx). Search symbols instead of reading the entire workspace file.

## Information order

Identity leads with candidate name / ID at 20px semibold navy, quiet circular person icon and smaller stage/result soft tags. Utility links and secondary actions use More/flat controls. Do not give every utility the same strength as Update.

Body begins with candidate-level warnings, then the expanded shared Candidate profile containing Position interests and the saved Profile note, followed by browser-style application tabs. Each selected tab contains Journey, Application details, Contact references, and Activity. Application/offer issues and Teams context stay inside the selected journey; profile warnings appear once above the shared profile, even before tab selection. Preserve conditional rendering rather than creating empty panels. Journey owns eligible Update and a clear blocked reason.

Use 18px semibold section headings with small accent icons. Candidate profile has its own neutral card; application sections remain flat with 16–20px spacing and thin neutral dividers. Separate sections with whitespace; do not nest a card around each field.

## Profile grid

Reuse workspace `DetailGrid`: icon tile → label above value → optional copy. Labels 11px medium slate, values 14px semibold navy, row separators. Collapse two columns to one on phones. Wrap contact/group/Doc IDs; missing values are neutral dashes without copy actions.

Preserve copy feedback/live announcement and localized names for icon controls. Value emphasis exceeds label emphasis. A copy row must not appear to be an edit control.

## Journey and activity

`StageRail` owns journey presentation, rounds and derived Resume Screening. Do not collapse stages, invent progress or flatten Pending/Outcome records through styling.

Activity prioritizes current Pending: compact amber-accented row, stage/round title, dates/interviewer below, meaningful estimate emphasis, capability-gated edit. All eligible completions follow automatically; no older-history disclosure is required. Keep Outcome-detail correction distinct from advancing a candidate.
Failed completions show the saved actor, main reason, detailed reason, and optional remark below the Outcome date/interviewer. Older unclassified failures show a quiet unclassified label. The Fail modal uses the same hierarchy and preserves the stage/date/interviewer context; its three selectors are required and reset dependent selections on parent changes.

History state is conveyed by the Journey marker and its accessible description/tooltip, without a standalone status line. Other surfaces retain existing semantic tags.

## Offers, interviews and disclosures

Keep compact offer details above Working Confirm, which owns attendance confirmation/correction. Distinguish acceptance from actual start. Reference checks and rejection records retain conditional disclosures. Interview status, time and Join action take priority over transport metadata.

Design does not authorize messages, meetings or database writes. External behavior is owned by [integration contracts](../maps/system/integrations.md).

## Overlay and responsive behavior

Reuse focus-managed Drawer. Stage-update modal appears above it and returns focus appropriately. Preserve record URL/group context. On phones wrap header actions and keep the primary action reachable. Below 768px, show seven status-colored stage icons in one horizontal row without visible text labels. Size the markers and completion checks to the available rail width, and center the connecting line behind the markers. Keep stage names and states available to assistive technology. At 768px and above, show the full row with icons, labels and connectors.

Inspect long bilingual names, absent contacts, Pending/failed/completed cases, viewer/writer roles, long history and nested controls. [Candidate/pipeline node](../maps/system/pipeline.md) identifies owners and focused checks; profile spacing does not require setup/deployment reading.

## Profile and application selection

[CandidateProfilePanel](../../src/components/candidates/CandidateProfilePanel.tsx) owns shared identity/notes, applications, addition and reassignment. [CandidateRegistry](../../src/components/candidates/CandidateRegistry.tsx) owns distinct-person filters/search. Registry opening begins at profile/application list; a single unambiguous journey may be selected. Pipeline/calendar/report links pass `applicationId` to select their exact journey. Several applications require explicit selection before stage actions.

Selected application content keeps the existing drawer hierarchy and stage controls. Summaries show current group, stage, lifecycle and transfer history. Earlier entry/outcome assignments remain labeled; a carried Pending states that it began before reassignment. Transfer review includes source, destination, stage, pending work, required reason and version. Use existing CV folder links; no upload redesign. The single profile note shows its saved text, last editor and edit time directly under Position interests, without an inline editor. Creator/admin edit through the existing profile form; application PICs read only; other readers see a locked placeholder. Phone registry rows use labeled fields and wrap long contacts/interests.

## Edit application

The Application details pencil matches the profile pencil and opens a single Edit application dialog. Active applications expose the group selector and a reason for a changed group. Search by group ID or position inside the opened Destination group dropdown. Closed applications show their group as read-only. Review in the same dialog shows only changes, previous and proposed values, and stage context for a transfer. Back to edit retains the draft. Cancel and Escape return focus to the pencil. A rejected save keeps the draft. Reload a stale application before reviewing it again.

## Application sourcing type

Show Sourcing type under Application details for the selected application, with sourcing in the Edit application dialog for users who can manage that application. Use the shared selector and an initially unselected placeholder beside Application group for each creation path. Show short definitions and carry the chosen value into save review, including after duplicate review. A talent-pool profile has no application selector for sourcing type. Use localized text for both choices and Not recorded.

In Pipeline Table, place the display column after Group and use a labeled value on mobile record cards. Each stage row displays the current value of its own application. The existing sort, filters and row membership apply. [Business rules](../WEBSITE_STRUCTURE.md#independent-candidate-profiles).

## Candidate deletion and application group labels

Show the trash icon beside the drawer Close control only to system admins. Match their button dimensions, icon size, and vertical alignment, retaining the expanded touch targets. It opens the existing irreversible delete confirmation and uses app_delete_recruitment_record for the whole candidate profile and linked data. In candidate record forms, show each group as Position name (GRP-ID) in options and selected or locked values; submit the unchanged group ID.

## Shared profile and application tabs

The complete person profile appears once above all applications. Use label/value hierarchy, copy feedback, wrapping, and optional CV link. Person-level responsibility is labeled Created by; application details show all linked requisition PICs. Hide site/recruiter inputs in New and Edit; place Name/Nickname next to each other on desktop. Site-recruiter creation derives its site; administrator creation permits no home site.

One current note, not a note timeline. Creator/admin edit the note through the profile form opened by the pencil icon; there is no always-visible note textarea or separate Review note button. Reads and audit responses enforce note permission; blur is a neutral placeholder, never actual private text. Draft changes survive a failed/stale save. Note edits use expected ID/version.

When the Edit form retargets another candidate, refresh every persisted profile field (name, nickname, interests, note and its expected ID/version, phone, email, channel, first-contact date and candidate-folder link) from that candidate. Clear fields and note metadata when the new candidate has no saved value; never retain the previous candidate's draft. Keep the optional Application group search inside the opened picker list in Edit and New Candidate, including when adding an application from an existing profile. Preserve talent-pool, workspace-locked groups, keyboard selection, loading/error/retry and pagination states.

Tabs use tablist/tab/tabpanel semantics, roving focus, arrows/Home/End, selected state, and a phone-local scroll strip. Include every authorized active and closed journey, active first then newest first, with group label/ID and lifecycle only. Omit creation dates and journey IDs from tabs and the summary below them; operational dates/closure context remain in Application details. The selected blue tab connects to one blue-bordered panel containing all selected content, controls, and assignment history. No tab delete/close action. Multiple registry journeys require selection; exact contextual links, refresh, back/forward, and access-loss handling preserve the correct application. Switching tabs never changes profile-note permission or mixes stage/reference/offer records.

Duplicate popup appears on Review changes, before ordinary save confirmation. It lists permitted matching IDs and contact categories, opens existing profiles separately to preserve the draft, and supports Close/Escape and Create Separate Cand. before ordinary save confirmation. Recheck on server writes; edited contacts or changed matches require a new review. No checkbox or inline duplicate banner.

Masked unmatched summaries show only ID/interests/creator/saved date and a clear private-profile state. No profile-edit, CV, note, reference, or first-application action is exposed to noncreators. Server capability and RLS contracts are owned by [candidate behavior](../WEBSITE_STRUCTURE.md#independent-candidate-profiles); checks and evidence: [implementation](../work-items/candidate-profile-redesign/implementation.md).

## Connected drawer refinement

Candidate profile reuses the same `DetailGrid` and `SectionHeading` primitives as Application details, including field icons, copy feedback, and responsive rows. Its pencil and the application plus are icon-only controls with localized accessible names/tooltips and 44px targets. Keep tabs horizontally scrollable within the drawer and all panels within its bounds.

A candidate may have only one journey per group across current and historical assignments; the original journey may return through reassignment. Never offer a new journey for a previously visited group. Server validation covers inaccessible history and concurrent changes without revealing other journeys. [Implementation and verification](../work-items/candidate-detail-refinement/implementation.md).

## Compact offers and Working Confirm

Remove the redundant Offer record title. Keep requisition ID and a labeled pencil utility. Accepted and Start dates share a compact wrapping line; remarks remain below. Working Confirm has shared icon-only attendance actions at the right of the heading row: green #167A3D Check on pale green #E8F5EC for Accept, red #C52B40 X on pale red #FCECEF for Reject, with 8px spacing and localized accessible names/tooltips. Preselect Started work / Did not start in the existing review flow. After either decision is saved, show one Edit start confirmation pencil for administrators and retain the saved outcome and reason in the editor. Keep the heading/actions on one row on phones, allowing the heading to wrap. Preserve attendance status below and share these controls with Home's Confirmation action. Escape dismisses an open tooltip before the drawer; a second Escape retains normal drawer behavior. Retain reason validation, date eligibility, administrator corrections, optimistic concurrency and audit history. Attendance does not change offer acceptance. Provide Thai/English labels and 44px phone/coarse-pointer targets. [Checks](../../tests/e2e/design-refinement.spec.ts).

### New-candidate profile selector and field order

The “Use existing candidate” control shows the selected candidate in its closed trigger. Search by ID/name appears at the top of the opened selector menu, above matching candidates; do not render a separate search field while the selector is closed or a user-facing next-page action. Keep server-side search and existing access/loading/error states so records beyond the initial page remain discoverable. In the new-candidate form, place First Contact Date, Position interests, and Profile note after Email and before Application group. Pair the date with a compact Position interests field on desktop; Profile note spans the form width. Stack these fields on phones and preserve validation and save behavior.

## Flat sections and contact-review warning

Candidate profile alone uses a white card, 1px #D7DEE8 border, 12px corners, 16px phone/20px desktop padding and no extra shadow. Its dedicated class avoids flat-wrapper overrides. Selected-application sections remain unboxed: retain 18px headings, field icons/copy/edit controls, 16–20px spacing and thin neutral separators. The selected application's blue connected tab/panel outline stays intact. Keep profile above tabs, existing Journey → application details → references → Activity order, privacy, deep links and Delete/Close geometry. Preserve warning/form/modal surfaces. Offer and Working Confirm summaries use labeled rows with restrained separators and their existing separate actions.

One localized Stage history rail shows pending work followed by every eligible completion for the selected application, outcome-date descending with log-ID tie-breaking. Render the complete authorized history immediately, without a three-entry cap, disclosure, nested scroll region or virtualization. PipelineStageMarker reuses Journey icons and state colors with 40px circles and centered connectors. Remove the standalone Pending/Pass/Fail line. The marker provides a localized accessible description and tooltip with stage, round and state. First detail sits 2px below the stage-and-round title; later metadata uses 2–4px proximity. Keep 16px between entries. Edited/Migrated remain quiet metadata; the pending edit utility must not increase the title-to-detail gap. Preserve dates, interviewers, estimates, both remarks, failure classifications, migration notes and authorized controls for every entry. No invented future events. Horizontal Journey, offers and Working Confirm remain separate.

The matching-contact modal uses `Modal compactWarning` with optional `subtitle` and decorative `titleIcon`; other Modal callers retain their defaults. Use a 560px maximum, 12px outer phone margins, viewport-bounded height, white surface and light `0 8px 24px rgba(11,19,43,.12)` shadow. The amber icon and navy heading lead; the slate review sentence sits beneath as an aria-describedby subtitle, without a title divider. Matching rows show only authorized IDs/contact categories and separate-tab profile links. Scroll the list internally while keeping the header/footer reachable.

There is no Back to form action. Close/Escape return to the intact draft. The single right-aligned **Create Separate Cand.** action (Thai: **สร้างผู้สมัครแยก**) uses #C74D5B with white text, scoped independently of delete/destructive controls. It opens ordinary Confirm Save without writing. Preserve server duplicate revalidation, failure handling, nested-overlay focus and keyboard behavior. [Warning checks](../../tests/e2e/seven-row-warning.spec.ts), [profile flow checks](../../tests/e2e/candidate-profile-redesign.spec.ts).


## Retained profile during application loading

RecruitmentWorkspace separates shell identity (scope + candidate ID), requested application key and loaded application key. Keep profile/note/identity and tabs mounted across application switches; select the tab and retain its blue outline immediately. Replace only its content with a structural skeleton until ready. No old application logs/offers/references/actions under a new tab. CandidateProfilePanel accepts applicationLoading, applicationError and onApplicationRetry. First opening uses the full skeleton; same-application refresh retains content. Cached reads add no artificial delay. Failure retains profile/tabs with in-panel Retry. Access loss clears inaccessible data and refreshes readable headers; candidate/scope changes discard the shell immediately. Preserve cancellation/generation guards, Promise return contract, scoped cache, scroll and tab focus. [Checks](../../tests/e2e/records-priority-history.spec.ts).

## Journey actions and stage returns

Place the selected application’s five-flower rating to the left of Edit profile. Use 36 px flowers in touch targets matching the pencil button. The suitcase opens **Next action** in a standard modal with a 512 px maximum width. Show the candidate name and ID in the header, then the stage name and icon in a tinted summary panel. For Line Interview and Test, group the round count, dated round rows with dividers, and Add round inside the panel. Use Journey yellow for Pending and put the edit pencil directly to its right.

Show all six stages in a labeled, connected horizontal rail below a divider. On narrow screens, scroll the rail horizontally. Disable stages that are unavailable. Earlier stages use red, the current stage yellow, and later stages the system primary color. Preselect the chosen earlier stage in the reason modal and retain reversed outcomes in history. [Behavior](../WEBSITE_STRUCTURE.md#pipeline-scoring-and-stage-returns)
