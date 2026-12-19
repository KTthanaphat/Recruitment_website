# Recruitment Website Structure

Last updated: 2026-08-01

## Overview

The recruitment tracking website is a Next.js app backed by Supabase:

```text
Browser UI
  -> Next.js App Router pages and React workspace state
  -> Supabase Auth and protected admin API routes
  -> Supabase Postgres with RLS, RPC write functions, and audit logs
```

The Home page is the first screen after opening or signing in. Dashboard is now a dedicated Vacancy Waterfall reporting page.
Sidebar navigation preserves the current `lang`, `site`, `pic`, and `sourcingWeek` query parameters when moving between routes.
Requisitions have a shared `is_priority` flag, initially false. Their detail drawer uses a bookmark in place of the inline pencil; edit remains in More. Priority bookmarks use fixed system blue (#0A3CDC), independent of site colors. The requisition table places its bookmark after the Doc ID value. Priority is editable by system/admin recruiters and site recruiters assigned to the site or PIC. `app_set_requisition_priority_v1` enforces that scope, rejects stale timestamps and records the change in the existing audit trail. The icon-only header bookmark sits between PIC and Language and toggles All/Priority requisitions. It narrows requisition-related records, group candidate pools and company dashboard reports while preserving Site/PIC filters. `priority=only|all` persists in URLs and contextual navigation, with each user's last filter selection saved locally. An empty priority scope retains the header toggle and empty states. The overview PNG identifies priority scope in its filter context.

Authenticated route headers show only the route title plus the compact top-right command row. Site and Person in Charge filters live in that row before language, refresh, and account controls, using the same blue command-control treatment; their visible stacked labels and Clear button are intentionally removed while accessible labels remain. There is no separate page subtitle or sticky filter card.

The core product surface is the five-section Hiring Workspace:

1. Home
2. Requisitions
3. Sourcing
4. Candidates
5. Pipeline

The workspace is not read-only. It embeds transactional surfaces for requisition creation and change, sourcing-group creation and matching, candidate creation and update, pipeline movement, and offer recording. These actions use the command dispatcher pattern so the UI opens the right modal, drawer, or follow-on flow from the current context.

The previous Python/SQLite app remains in the repository as a legacy reference:

```text
app.py
schema.sql
web/
```

Do not deploy the legacy SQLite database files to public cloud.

## Folder Structure

```text
recruitment_website/
  src/
    app/
      page.tsx
      login/
      home/
      dashboard/
      requisitions/
      sourcing/
      candidates/
      pipeline/
      offers/
      admin/
      audit/
      api/admin/users/
    components/
      requisitions/
      sourcing/
      candidates/
      pipeline/
      offers/
      audit/
      ui/
    lib/
      constants.ts
      dictionary.ts
      supabaseClient.ts
  supabase/
    migrations/
    seed/
  tests/
    e2e/
    db/
  docs/
```

## Routes And Navigation

- `/login`: Supabase email/password app account login.
- `/`: redirects to `/home`.
- `/home`: action center with responsible summary, candidate pipeline preview, stale weekly sourcing updates, needs action, and admin recent activity.
- `/dashboard`: Vacancy Waterfall report, opened requisition detail (PNG/XLSX), and Pipeline Funnel (PNG).
- `/requisitions`: requisition list, new/replacement request type, replacement names, headcount progress, create/change, status log, and detail drawer. In Change mode, Doc ID is editable so a temporary placeholder can be replaced after approval; the new ID must be unique and nonblank, and requisition logs, sourcing matches, offers, and explicit candidate links follow the change while retaining their history.
- `/sourcing`: weekly applicant/channel updates per active `group_id`, position groups, and requisition matches.
- `/candidates`: candidate list, create/change, latest process/result, candidate folder link, and candidate detail drawer.
- `/pipeline`: group-based candidate board from Phone Screen through Offer, with keyboard-accessible next-step updates and drag/drop shortcut.
- `/offers`: offer records for Offer-pass candidates, available Doc ID filtering by candidate group, and automatic requisition fill logic.
- `/admin`: system-admin user administration.
- `/setup`: compatibility redirect to `/sourcing`.
- `/audit`: newest-first audit trigger history with event summaries, scoped filters, record links, and expandable old/new field values.

Hiring Workspace behavior:

The [Workspace design contract](design/workspace.md) specifies the picker, header, tabs, and section presentation. The route, record, permission, and hiring rules remain in this section.

- The workspace is organized around a group-scoped hiring journey rather than static tabs.
- The same candidate, requisition, and offer records are reused across the journey, with each surface opening the correct transactional action for the current stage.
- Group-aware navigation keeps `group_id` context available when moving between Sourcing, Candidates, Pipeline, and Offer-related actions.
- Workspace actions should preserve the current `lang`, `site`, `pic`, and `sourcingWeek` query parameters where applicable.
- Workspace selection is group-only. `/workspace` opens the Groups picker; `/workspace?type=group&id=...` is the canonical hiring-case entry. The picker defaults to ongoing groups; All groups also includes authorized linked groups after filling or cancellation, while excluding unlinked groups. Rows show readiness status without a fraction, filled/total demand and active/total candidate ratios, a linked-requisition preview, latest sourcing save, and attention/name/age sorts. Attention ranks active work before terminal groups, then least-ready state, open demand, localized name, and Group ID. The preview and search include authorized filled and closed links; selecting a preview row opens its existing requisition detail window.
- Workspace URL context is breadcrumb state, not disposable filter state. Group `type`, `id`, and `section` identify the hiring case; `lang`, `site`, `pic`, and `sourcingWeek` remain preserved across links and actions. Legacy group `doc` is removed without narrowing the group. A legacy requisition Workspace link resolves to its sole eligible linked group, a filtered Groups picker if several are eligible, or the existing requisition detail window over the picker if none is eligible.
- Every Workspace tab shows aggregate authorized group information. Linked requisitions appear in the Hiring journey's Requisition step; each opens its existing detail window for record-specific actions.
- When no workspace is selected, `/workspace` renders the searchable workspace picker directly instead of a redundant empty workspace header.
- The Workspace Groups picker has a role-gated New menu for the existing Requisition and Group creation flows. Group creation still links one or more requisitions atomically and opens aggregate group Workspace Sourcing.
- `section=offer` is the canonical workspace URL for offer creation and follow-up. Legacy `section=outcome` links are replaced with `section=offer` without adding browser history.
- Ongoing Workspace targets require at least one linked requisition with open headcount. Authorized historical group URLs remain selectable and show their existing tabs in read-only context, with authorized corrections allowed for already-saved sourcing weeks; filtered-out or unauthorized direct URLs show the invalid-target picker state.
- The selected group context shows a back arrow to the scoped Groups picker, breadcrumbs, title, meta, readiness/SLA, and four summary metrics. It has no Open Sourcing or More header actions. It remains sticky at desktop widths and collapses to title and ID after page scroll. Phones show the four metrics in two rows beneath the title.
- Workspace section navigation uses underline tabs for Overview, Sourcing, Pipeline, Offer, and Activity in the same bordered box as the selected panel, with keyboard arrow/Home/End navigation. URL `section` state remains unchanged. Overview highlights the next actionable group journey row alongside all scoped data-quality issues in severity order under the Data quality heading; selecting that row opens its existing tab. Its Requisition step opens linked record detail windows. The issues list scrolls within its equal-height desktop card and follows page scroll below desktop width; Workspace alone displays specific English/Thai issue copy without changing issue detection or destinations.
- Workspace Sourcing sums applicants and channel counts from complete saved updates through the selected week. From 1080px its three equal-height cards show an independently centered cumulative applicant number with bottom-aligned selected-week addition, then a compact eight-week trend spanning the completeness-bar width, with its label below the graph, an upper y-axis tick rounded up to the next ten from 110% of the highest displayed weekly count, with enough top padding to show its label, point tooltips, and a divided Weekly update completeness line with recorded/expected weeks and percent above its bar; a **Channel distribution** card with a larger solid-color donut and every nonzero channel in its right-side legend, with a subtitle directly under the title naming up to three leading channels and their combined saved-applicant count and share; and six hiring-stage horizontal bars of distinct group candidates split by recorded channel, including Unknown. Each card heading has bilingual metric help available by hover, focus, or tap. Stage rows have compact spacing, light separators, stronger totals, single-line names with full-name tooltips, segment tooltips, and an accessible channel breakdown without a separate visible legend. The cards stack in the same order on smaller screens. The candidate bars use canonical stage entries, including pending and failed entries but excluding superseded records, through the earlier of the selected week's Friday and Bangkok today. Candidate records and aggregate weekly applicant counts are distinct measures. The cumulative selected-week addition is plain bottom-aligned `(+N)` text. The donut, channel legend, stage bars, and editor dots share fixed cheerful channel colors. Weekly update completeness is updated-week records divided by all expected weeks through the selected week; a saved but incomplete update counts as a record. Select week and Sourcing update heading areas have matching desktop height. Flat, divided editor rows align each channel name, right-aligned numeric input, and parenthesized preceding-slot difference; comparison appears only when both counts are known. The draft total is an unboxed divided row and displays its preceding-week change while the summary remains saved data until Save succeeds. The status tag sits immediately left of the save icon at the editor's upper right. Incomplete channel data remains unknown. Workspace Activity shows an actor only from a stored sourcing updater or an unambiguous matching audit entry; otherwise it shows Unknown.
- Workspace Pipeline exposes New Candidate whenever the selected context has an eligible document-group link. One eligible Group ID is locked; multiple eligible links remain selectable only within that workspace context.

Sidebar order:

1. Home
2. Workspace
3. Records
4. Dashboard
5. Audit Log

Records is an expandable sidebar parent, not a route. It uses the pencil icon and contains Requisitions, Sourcing, Candidates, Pipeline, and Offers while preserving the existing page URLs. Administration remains visible only to `system_admin` near the control/audit area.

Desktop sidebar supports the persisted icon-only collapsed rail and Records child hierarchy. Below 1024px, a dedicated safe-area mobile bottom bar contains Home, Workspace and Records only. Records opens a focus-managed sheet containing Requisitions, Sourcing, Candidates, Pipeline and Offers in that order; contextual language/site/PIC/priority/sourcing-week values remain. At 1024px desktop navigation resumes.

Dashboard, Configuration, Audit and Administration are desktop-only presentation destinations for every role. Direct mobile URLs remain intact and show a localized desktop-required notice, Home/Workspace links and Records navigation. Language/account/sign-out remain; page filters/Refresh do not. Initial unavailable pages verify authentication and read only the signed-in profile. Allowed mobile operations retain existing data/catalogs without the company report RPC. Viewport resolves before loading; stale results are discarded. Resizing preserves URL/preferences and defers the notice while an existing editor/detail/save/export is active. RLS/role permissions remain the access boundary. Visual ownership: [Mobile navigation](design/mobile-navigation.md).

### Phone-first recruiter operations

- Phones prioritize the next update: compact headers, one-column forms, full-width detail drawers, and a sticky Cancel/Review or Save footer. Desktop grids and sticky table headers start at `md`.
- Records use cards on phones; filters and secondary actions use bottom sheets. Wide report tables and the Pipeline board may scroll **inside their own surfaces only**, never at page level.
- Pipeline keeps its horizontal stage board and adds a stage-jump selector. Stage headers remain visible while a column is read; candidate actions remain behind one touch-safe action control.
- Sourcing weekly forms stay one column. The Selected-week Group Summary is mobile cards (identity, site/PIC, requisition/open-headcount/candidate/applicant metrics and save state) and remains the sortable table on desktop.
- Shared date selectors become viewport-safe phone sheets/popovers while preserving `DD/MM/YYYY` display, Bangkok defaults, and submitted ISO values.

## Home Page

Home is the operational landing page.

Current order:

1. Today's Work / Workspace Watchlist with two phone or four tablet/desktop summary metrics and navy metric values. Urgent Items still counts the derived work queue, but the panel has no critical-work list beneath the metrics and ends at its content height.
2. Recruitment Calendar for unresolved canonical Pending stage events with an optional `estimated_action_date`, plus offered-candidate start-working events from `offers.first_working_date`, inside the current authorized Site/PIC filter scope. Future starts remain neutral; due unconfirmed starts are red, confirmed starts are green, and confirmed no-shows are omitted. Stage-event cards open Candidate Detail; start-working events open the shared New Hire Confirmation presentation and review described below. Desktop chips show a semantic icon and one ellipsized candidate-name line while retaining full accessible context. A separate sibling panel directly below the Calendar shows a bounded Today's Events list for Bangkok today, independent of the viewed month. Its date sits beside the title and the event count remains at the right. Left-aligned columns are Candidate, Event context, Status, Site / owner, and Remark; stage candidate names open Candidate Detail, start-working names open New Hire Confirmation, and IDs remain secondary. Pending stage events read Awaiting in this table only. Remark comes from the event's current pending log, or shows a dash when absent, including start-work events. An unconfirmed start due on today’s date reads Due today; a confirmed start reads Started work confirmed. The panel refreshes when visible and across Bangkok midnight without changing the viewed month. Phones retain the selected-day agenda without a duplicate list.
3. Recruitment Records rows in this fixed order:
   - Open Headcount
   - Candidate Pipeline
   - Sourcing Updates
   - Data Quality
   - New Hire Confirmation, shown only when the user's role has start-confirmation write permission

The selected Home tab contains all applicable records in a bounded vertically scrollable aligned row list on desktop and stacked, labeled rows following page scroll on phones, with horizontal hairline dividers and no row cards or vertical column borders. Phone action targets are at least 44px high. Every tablet/desktop list has left-aligned column headers suited to its records. Open Headcount shows a live requisition count at left and a compact Sort by selector at right; it retains the established oldest-first restartable SLA age order (age descending, then open demand descending) and offers Oldest first, Most open demand, and Position A–Z. Its columns are Open Requisition, Remaining Vac., Sourcing link readiness, Age/SLA, and Owner. The requisition title opens detail; ID is secondary. Age/SLA uses `48d/30d` style, with a smaller red `18d overdue` line only when the existing SLA rule marks it overdue. Candidate Pipeline shows a live count of its displayed active candidates and a compact Sort by selector: Oldest touch first by default, Newest touch first, Candidate A–Z, or Progression (furthest stage first); missing touch dates sort last for date orders, and ties use name then ID. Its columns are Candidate, Stage, Site / owner, Last Touch, Pending Remark, and Progress. Last Touch is the latest non-future canonical recorded stage `log_date` or `outcome_date`, falling back to First Contact Date, with Bangkok day age secondary; scheduled estimates never count as touches. Pending Remark is the newest unresolved canonical pending log remark or a dash, without historical fallback. Progress shows bare blue completed, yellow pending, and grey upcoming stage icons without a secondary stage summary; failed stages remain explicitly labeled. Tablet lists scroll horizontally within this tab; phones retain labeled rows without page overflow. Sourcing Updates uses Group, Linked requisitions, Open vacancies, Site / owner, Week status, and Last saved; Data Quality uses Record, Issue, Severity, Explanation, Context, and Action; New Hire Confirmation uses Candidate, Requisition, Site / owner, First working date, Confirmation state, and Action. Record names open their record or sourcing workspace; distinct quality actions and Confirm Start remain. Start confirmations remain role-gated. Home record tabs use an underline selected state, horizontal scrolling on narrow screens, and Arrow/Home/End keyboard support. Switching tabs resets the list scroll. Home does not use URL state for the selected tab.

Each six-column Home tab uses one bounded tablet/desktop table viewport for horizontal and vertical scrolling, with its aligned header visible during vertical scroll. The phone layout follows page scroll.
The Thai Recorded sourcing tag reads **บันทึกข้อมูลแล้ว** wherever that shared tag appears. New Hire Confirmation keeps its existing action and role gate in a compact labeled secondary button that opens the same confirmation flow.
Home Candidate Pipeline's compact progress icons have no connector segments; other journey rails keep theirs. Missing Home Sourcing Updates and embedded Workspace Sourcing records read **Update needed / ต้องอัปเดตข้อมูล**, distinct from Incomplete and Recorded; Records > Sourcing keeps its work-board wording. Home Data Quality keeps its existing English issue copy and translates titles, explanations, and available actions in Thai using the same issue codes as Workspace, with existing text as fallback.

The Recruitment Calendar opens on the current Bangkok month and keeps Previous, Next, and Today navigation in local Home state. Today’s Work and Calendar share a 1:3 desktop row, but Today's Work ends after its metrics; narrower screens stack them. Desktop uses 96px Sunday-first day cells with the date top-left and the `(N)` count top-right, aligned on one header row. Desktop event chips show an icon and ellipsized candidate/context text while preserving full accessible names and titles. Event eligibility and accessible detail-drawer behavior remain unchanged.

Home-only recruiter bottleneck:

- Home metrics retain urgent-work, aging-candidate and sourcing-gap counts; Recruitment Records exposes the actionable records.
- The tabbed Recruitment Records surface replaces the former standalone Home Data Quality, Candidate Pipeline, Sourcing Updates, Open Headcount, Recent Activity, and recruiter bottleneck panels.
- Workspace sections may show diagnostics and commands for the selected hiring case, but Home remains the only page that aggregates recruiter bottlenecks across all assigned work.
- Recommendation and next-action language is removed. Use factual risk labels and explicit commands such as Open, Edit, Save, or Create Offer.

The Welcome Back popup appears once per browser session/login. It summarizes actionable responsible records, links users toward Pipeline work, and uses a warm professional message selected by the user’s current-calendar-month filled responsible vacancy ratio in `Asia/Bangkok`.

Welcome Back message logic:

- Ratio is `floor(accepted offers from the first Bangkok day of the current month through today / responsible PIM-eligible requisition headcount × 100)`. PIM eligibility is PR date on/before month end, not cancelled, and no resolved close date before month start. Accepted offers require a valid, non-future `accepted_date`; a zero denominator yields `0%`; only the visual progress bar caps at `100%`.
- Message text comes from `recruitment_daily_messages_th_en.csv`, mirrored at runtime in `src/lib/daily-messages.ts` to avoid runtime CSV parsing.
- Select the current local weekday row with the highest `Filled%_min` less than or equal to the filled vacancy ratio.
- Use `Current_Thai_Version` in Thai and `English_Version` in English; replace `{name}` with nickname, full name, email, or system fallback.
- If no CSV row matches, fall back to the legacy dictionary ratio message.
- The popup shows the selected message, monthly ratio percentage, and monthly `{filled}/{total}` helper from the lightweight invoker `app_home_welcome_message_v1` query; the original full-summary RPC supplies the four count cards separately. Candidate Pipeline cards, permissions, exports, and the CSV message bands remain unchanged.

## Dashboard Page

Recruitment Performance and Pipeline & Sources provide one Export chooser for PNG image and Excel workbook in static report headers. Excel includes all summary and readable source sheets defined in the [data-export contract](design/dashboard-data-export.md). Exports capture effective common/header/local scope and share the screen's calculation models. Performance includes current/comparison populations and exact requisition/acceptance contributions; Pipeline includes distinct stage/hire and unique group/week/channel sourcing contributions. Candidate names/IDs use existing authorized operational records only; unavailable identity stays blank without altering company-report aggregates. Contact information and free-text notes are excluded. Preparation locks the chooser, success initiates download, and failures preserve it for retry. Typed numeric/date cells and literal text preserve exact values; empty valid reports export, while invalid ranges prevent export. Each workbook contains exactly two localized sheets (Summary Data and Source Data), with stacked filterable tables and section jump links; its guide is collapsed at the end of Summary Data.

The Dashboard portal has Recruitment Performance and Pipeline & Sources main tabs under one common filter panel. `DashboardPortal` owns Period (MTD/YTD/PIM/Custom), one month/year or Custom date pair, multi-select Site/Department/Job Level, resolved dates and report preferences. The typed report registry declares supported filters; unsupported filters are named explicitly. Stable report IDs come from one validated metadata catalog shared by URL/session restoration and portal rendering. Each report receives only its declared common filters, within the authorized header population; unsupported selections remain saved for other reports. A report without Period support receives an empty valid date range and can render while the saved Custom range is invalid. Unknown/removed IDs fall back to the saved registered report or the first registered report. Above five groups, navigation uses a report selector. The common panel remains visible when users switch tabs/subviews; report content stays open. Dashboard filter values/choices use 14px normal weight, matching the original Performance Site selector; labels use 12px medium weight.

Header Site, PIC and Priority define the outer scope. Dashboard filters can only narrow it: OR within each multi-selection, AND between filters. Empty selections mean All within header scope. Site choices use the header-scoped feed; Department choices follow Site, independently of period/level. Scope changes prune unavailable selections after data loads and show a notice. Level uses L0–L3/L4–L6/L7–L9/L10–L14; All includes unknown levels, selected bands exclude them. Existing chart job categories remain unchanged. Channel affects only Pipeline Health and Source Effectiveness; requisition table search/filter/sort, Status/Activity/Accum and export columns remain local. Existing group-based sourcing attribution remains unchanged.

One inclusive date resolver supplies every report: MTD starts at selected month start, YTD at January 1, and both end today in Bangkok for the current month or at selected month end otherwise. PIM covers the whole month. Custom uses validated real dates with start on/before end, defaults to the preceding completed sourcing reporting range, and preserves its draft when modes change. Performance Custom uses PIM-style eligibility and compares with the immediately preceding equal-length period. Invalid Custom ranges show a correction message instead of report results/export controls. Selection changes apply immediately. Dashboard Reset restores current-month MTD and clears dashboard selections while preserving header scope.

Canonical URLs use `dashboardTab`, `dashboardPeriod`, `dashboardMonth`, `dashboardStart`, `dashboardEnd`, `dashboardSites`, `dashboardDepartments`, and `dashboardLevels`; arrays use JSON, preserving commas in names. Explicit URL values override session preferences. Preferences are stored per authenticated user and Supabase environment in session storage, survive route navigation, and clear on sign-out; storage failure leaves URL/in-memory behavior available. Back/Forward restores tabs and filters. Legacy overview/report/funnel parameters remain readable. Explicit tab wins; otherwise infer overview → report → funnel, restore that group's period, and promote overview Site/Department and funnel Level into common scope before canonicalizing the link. Retain local `funnelChannel`, `funnelLegend`, `requisitionStageMode` and `dashboardBreakdown`; remove obsolete report-collapse flags during canonicalization. Existing unrelated/header URL context is preserved. Report-specific preferences, including export columns, survive tab switches and session navigation. Exports identify dates/common scope and relevant local controls. Presentation is specified by the [portal contract](design/dashboard-portal.md).

The overview uses eligible approved headcount as Total Vacancies, accepted positions in the selected range as Filled (capped at each requisition's headcount), and their difference as Open. It uses the existing report eligibility and no-show/SLA rules. Filled PCT is Filled divided by Total Vacancies; Filled in SLA PCT excludes unknown SLA outcomes and shows their count separately; average time to fill is PR approval to accepted offer in calendar days. A zero denominator displays an unavailable value. KPI deltas compare MTD and Performance in Month with the immediately preceding equal-length range, and YTD with the corresponding prior-year range; percentage deltas use percentage points.

Performance screen metrics and cells come from `app_dashboard_performance_summary_v1`; the response contains only current/prior ranges, totals, cells and site labels. Excel retrieves the complete authenticated company report feed before building source/contribution rows; an incomplete or duplicate source response blocks the download. Home summary values use `app_home_summary_v1` while record lists remain separately paged. The Recruitment Calendar requests its visible date window from `app_recruitment_calendar_v1`, limited to 62 inclusive dates and returned in 200-row `(date,id)` cursor pages. The client loads all pages before publishing the event list. Database-wide Site/Department choices use `app_dashboard_filter_options_v1` within the active header scope.

Its charts use one filtered population: New/Replacement approved headcount by job level with cumulative vacancy share, Filled/Open by site and level, and on-time/late/unknown-SLA fills by site and level. Bands are NML L0–L3, FML L4–L6, MML L7–L9, SML L10–L12, Executive L13–L14, plus Unknown for invalid or missing levels. The matrix and SLA rows descend from Executive; the composition chart ascends from NML; Unknown is appended. Keep all standard chart categories and scoped site axes even with zero records, while leaving empty matrix value cells blank and retaining empty-state messages and KPI zero/unavailable values. Waterfall shows only populated Opening, site Open/Filled and Closing columns, with an empty message when no movement exists. Matrix and SLA count scales are shared across their site columns. The SLA axis rounds highest fills × 1.1 up to the next even count (minimum 2), and percentages always follow the end of the entire stacked bar. Recruitment Performance, Vacancy Waterfall, Active Requisitions and Pipeline Health use static title/date/action headers with always-open report content; internal Waterfall breakdown remains optional. Chart help is localized and available on hover, focus and tap. An overview PNG captures a complete desktop report with title, dates, applied filters, metrics and charts regardless of viewport size. Presentation is specified in the [Recruitment Performance visual contract](design/recruitment-performance.md).

The Waterfall has no Y-axis. Readable stacked segments show centered white absolute vacancy counts; short segments defer to grouped site-count braces beside both Week Start and Total. Preserve established colors, legend, connectors, print, and PNG capture.

Active Requisitions stage controls are ordered Activity, Status, Accum, with Status as default. Accum counts unique candidates who entered a stage from that requisition's PR-approved date through the selected end date, including pending/passed/failed canonical records and excluding superseded or pre-PR records; its drill-down shows the first qualifying stage record.

Vacancy Waterfall and Requisitions Active in Selected Period share the common reporting period and always-open subview. Static headings retain distinct Waterfall PNG and Requisitions export actions. Waterfall summary/chart precede the requisition table and Activity/Status/Accum control. Legacy collapse flags are ignored and removed from canonical URLs. Only the internal Waterfall breakdown is expandable.

- MTD: selected month start through end; PR date ≤ end, derived SLA deadline ≥ start, and no resolved close before start.
- YTD: 1 January through selected month end; PR date ≤ end, derived SLA deadline ≥ 1 January, and no resolved close before 1 January.
- PIM: selected month start through end; PR date ≤ end and no resolved close before start.
- Custom range: required inclusive Start/End dates, with PIM eligibility. Defaults to the completed sourcing week: Saturday seven days before the current Bangkok sourcing-cycle Saturday through its preceding Friday. Restored URL dates and user-edited dates take precedence and survive switching metric views. Invalid or reversed ranges show no report data and disable exports. Calendar views use `reportView` + `reportMonth`; custom uses `reportView=custom` + `start` + `end`.
- Requisitions cancelled by the cutoff are excluded. A later cancellation does not remove historical membership. The first authenticated requisitions page returns the Waterfall for the same authorized dashboard population. Aggregate movements use the whole scope across all pages. Search, column filters, sort and Activity/Status/Accum control only the table.
- Week Start is uncovered approved headcount carried into the period. Open adds new approvals and capacity released by confirmed no-shows. Filled subtracts actual increases in accepted-offer coverage, capped at approved headcount. Corrections that restore coverage are fills. Total equals the sum of available period-end open headcount in the table, by site and request type.

The report shows only columns with nonzero vacancy counts, including Opening and Closing only when populated; empty selections retain the baseline and empty message without zero-value columns. The screen and PNG use the same filtered columns. The report keeps running-total connector logic between the remaining bars and uses right-side curly brace callouts for final stack segments.

Dashboard export actions:

- Dashboard export buttons show a localized **Export** label with an image-download icon for PNG and a spreadsheet icon for XLSX; distinct accessible names identify the report and format. The Requisitions launcher opens its format-choice dialog with a general export icon.
- `Export PNG` for the Vacancy Waterfall chart report, active requisitions, and Pipeline Funnel. A shared in-viewport capture surface waits for fonts/layout, captures the complete localized report at 2× resolution, validates non-blank pixels, then downloads its title, `DD/MM/YYYY` date range, metadata, and all report rows/segments.
- `Export XLSX` for requisitions active in the selected period. Preparation and failures name Excel or PNG according to the selected format. Export retrieves every cursor page in the selected sort order, verifies unique rows and exact totals, and retries with fresh reads after failure. Date, filter, refresh, access changes or unmount prevent an obsolete download. Format/column/close controls are disabled during preparation; failures remain visible in the dialog for manual retry.

Dashboard has no PDF export. PNG download uses deterministic names: `vacancy-waterfall-<start>-to-<end>.png`, `active-requisitions-<start>-to-<end>.png`, and `pipeline-funnel-<start>-to-<end>.png`; the existing preparation overlay applies to every PNG export.

The active-requisition XLSX begins at `B2` (row 1 and column A blank; A width 2). It is a native Excel `TableStyleMedium2` table with Sarabun font, worksheet gridlines hidden, all value columns width 20, centered/middle non-wrapping headers, and wrapped middle-aligned values; Department and Position values are left/middle aligned.
The Requisitions export selector also offers nine optional numeric applicant columns, one per configured sourcing channel, after total Applicants. They are unchecked by default and use the same group links, saved weekly updates, and selected dates as total Applicants. A group linked to multiple requisitions contributes its full counts to each linked requisition. Preview, XLSX and selected-column PNG show the same values and ordering; the on-screen table remains unchanged.

### Period-end requisition and start reporting

Use the selected period's inclusive final Bangkok day or current time for future periods. Historical requisition and offer values are reconstructed from retained audit snapshots. Current permissions and confidentiality rules still govern membership. Recruiter display and filtering use the reconstructed assignment. Known history gaps are marked and affected vacancy rows are excluded from Waterfall counts.

The requisition table shows **Opened in Period** when PR approval falls within the selected dates, for either request type. Vacancy shows approved and remaining headcount. **Status at Period End** is Filled when accepted offers still cover all approved headcount at the cutoff. **Filled Date** is when coverage most recently reached capacity. A recorded Filled log supplies a legacy fill only when there is no accepted-offer evidence. SLA restarts are bounded by the fill date or cutoff. **Start Status at Period End** shows accepted offers as Started, Scheduled, Awaiting confirmation, Did not start, or Start date unavailable, with counts for multiple attempts. The PNG and XLSX use the same page fields.

The Performance matrix's Start confirmation remark counts each accepted offer with a historical first working date due during the period, including earlier acceptances and requisitions filled before the period. Confirmed no-shows are counted per site. Confirmed starts divided by all due hires gives the site rate, with pending hires in the denominator. The Total uses summed counts with the same calculation. Zero due and incomplete history show an unavailable rate. Confidential records are excluded. The overview PNG and workbook summary use the same aggregate values.


Recruitment Pipeline Health is an always-open report in Pipeline & Sources, consuming common period/level scope and retaining local channel/legend controls plus PNG export. Funnel rows are `Applicants`, derived `Resume Screening`, then active pipeline stages. `Resume Screening` is display/reporting-only and is counted from candidates who have reached Phone Screen. Real stage funnel counts are passed-only and de-duplicated per candidate per stage. With its legend on, funnel bars stack channel contributions with the fixed Workspace Sourcing colors; the legend lists nonzero channels in configured order, plus Unknown for missing or unrecognized candidate channels. A selected channel displays only its segment. Applicants use saved weekly channel counts, while stage segments use distinct candidates; each row's segments sum to its existing count, and Count/Conversion/Yield retain their definitions. Segment names/counts remain accessible in both legend states.
Pipeline Health and Source effectiveness consume the common MTD/YTD/PIM/Custom date and level scope. Channel remains local and applies to both sides of this panel. Existing `funnelStart`/`funnelEnd` links without `funnelView` restore as Custom. A keyboard-operable rounded-square Channel legend switch defaults on; off shows solid total bars without changing the counts. Its shared track-and-thumb design tokens follow the ON/OFF reference: a fixed system-blue rounded rectangle with a white rounded-square thumb on the right when on, and a light-blue track with the thumb on the left when off; the visual track is 64×32px with a 44px-high phone touch target. Local Channel and Channel legend occupy one compact row on desktop; common controls are above the report tabs. Smaller screens may wrap. Its five columns are Funnel, Stage, Count, Con%, Yield. The Funnel column narrows to give Stage room for complete English and Thai names, wrapping when needed. Square bars grow leftward from the right edge of the Funnel cell at their actual applicant-relative width. The Dashboard Funnel omits the duplicate Applicants total at the card top right; its Applicants row retains the total. The chart-title help explains that Applicants use saved weekly counts, real stages use distinct candidates with passed outcomes dated in the range who are explicitly associated with an eligible requisition, and derived Resume Screening counts those associated candidates who reached Phone Screen regardless of result. Shared position groups continue to supply saved weekly Applicants totals. Source Phone Screening and Hired use the same explicit requisition associations. Con% compares with the preceding stage and Yield with Applicants.
Source effectiveness sits beside Pipeline Health from a 1080px browser width in a 3:2 Pipeline/Source split and below it on narrower screens. It shows three channel-composition bars and channel details for saved weekly Applicants, distinct candidates who passed Phone Screen, and distinct candidates whose offers were accepted in range. Its visible measure name is Phone Screening (คัดกรองโทรศัพท์); the help retains the passed-only definition. Accepted offers remain historical after a no-show, and repeat offers for one candidate count once. Source candidate/offer joins use authorized operational offers narrowed to the report requisitions; company report offers deliberately omit candidate IDs and supply aggregate measures only. Channels sort by Applicant count descending with fixed-order ties; a zero-applicant channel remains when it has candidate activity, and missing/unrecognized candidate channels appear as Unknown. Each composition-bar heading contains its measure total (for example, Applicants: 24). The 20px screen and 24px export bars give every channel its exact share of that measure's total, without a minimum segment width or horizontal scrolling. Show a segment's count and percentage in Prompt 300 light white type without a shadow only when the text fits; omit the in-bar label for narrower segments while retaining exact counts and percentages in tooltips and accessible descriptions. Chart-title help explains these same-period measures and denominators. At 1080px and above, including with the sidebar open, Source details use four columns: Channel, Applicants, Phone Screening and Hired. On phones, each channel instead stacks its three measures. In both views, each numeric value and ratio are right-aligned before a mini bar that grows into its remaining equal-width metric column, with a small right inset. In a narrow four-column Source panel, each value sits above its bar to prevent percentage labels from colliding. Applicants mini bars scale to the largest visible channel, while Phone Screen and Hired show their count against that channel's Applicants baseline, with a 25%-channel/75%-white remainder and a capped over-100% marker. The unused outer track stays neutral. Phone Screening and Hired numeric percentages still use each channel's preceding measure; a zero denominator shows a dash, and independent same-period activity may exceed 100%. The combined Pipeline PNG captures both complete panels in a 3:2 split, filters, legend setting, every channel label, and the full four-column table on a 1920×1080 presentation surface. Its export-only Funnel wrapper has no scrolling; the full-card-width Funnel grid uses compact, content-sized rows and all stage rows fit within the slide. Export-only Source labels and table type remain readable at presentation size; detail row height adapts to the number of visible channels without scrollbars or clipped content. Both cards end at their content height rather than stretching rows to fill the slide. A 2× capture of the 1920×1080 presentation surface produces a 3840×2160 Pipeline PNG with the reference-style card headings, static info icons, selectively visible single-line composition labels, and Source values above their mini bars. The date range and applied-filter summary stay above both cards.

### Risk and bottleneck subviews

Recruitment Performance contains Performance / Vacancy & Requisitions / Risk & Aging; Pipeline & Sources contains Overview / Stage Bottlenecks. Explicit main-group links without a child open the default. `performanceSubview=overview|vacancy|risk` and `pipelineSubview=overview|bottlenecks`, risk grouping/detail filters and queue status/stage/PIC/search restore from explicit URL before user/environment session preferences; browser history restores both views and filters. Common Reset leaves local detail filters to their own Clear action.

Dashboard uses the normal off-white system canvas, dark blue sidebar and assigned-profile site accent. Compact Desktop controls are 32px; phone/coarse-pointer targets remain at least 44px. The two new reports use compact system panels while retaining all metrics, trends and context. Global Site/PIC/Priority remain the outer scope, presented inline beside Language/Refresh/account controls with a visible summary. Common Period/Site/Department/Level remain above the report navigation. Existing overview reports and other pages retain their behavior.

Legacy Vacancy URLs/session selections migrate to the corresponding Performance child without changing period/local filters. Canonical child values win; invalid children fall back. Canonical writes remove obsolete Vacancy/collapse parameters. Old collapse flags cannot hide report bodies. The internal Waterfall breakdown remains optional. All Dashboard data bars are square-ended in screen and PNG; controls/markers retain shared shapes. The Performance screen/PNG has four KPI cards; AVG Time-to-Fill remains in Excel and contribution calculations. Focused presentation is owned by the [portal](design/dashboard-portal.md) and [Risk/Bottlenecks](design/dashboard-risk-bottlenecks.md) contracts.

Snapshots use `min(selected end, Bangkok today)` and include existing open records independent of period start. Completed attempts use selected start through snapshot. A wholly future range keeps today's snapshot, with no completed population or comparison; invalid dates block reports/exports. Historical classification/group membership uses current authoritative metadata. Event timestamps normalize to Bangkok dates.

Risk calculates capped remaining approved headcount after historical effective acceptances, excludes cancelled/covered records, and retains no-show reopenings. SLA starts at approval or latest reopening on/before cutoff. Strict levels 0–14 use existing 30/45/60-day rules. Remaining >7 is On track, 0–7 Approaching, <0 Overdue; invalid level/date is Unknown. Exposure is (Approaching + Overdue) / known-SLA headcount; a zero denominator is unavailable. Priority at risk counts remaining headcount on flagged Approaching/Overdue requisitions. Its card denominator is all open priority headcount, including flagged On track/Unknown rows; Overdue/Approaching card denominators are all open headcount, including Unknown. Zero denominators have unavailable percentages. Exposure continues to use known SLA only. Grouping defaults Site + Department; local detail filters do not alter headlines. Needs attention orders priority risks by overdue, least remaining, greatest headcount, then ID. Review opens an authenticated operational drawer, or exposed company fields in a read-only drawer when the row is outside operational access.

Bottlenecks normalize canonical and legacy attempts per candidate/stage/round, retain mixed history and exclude superseded entries. Passed/failed completed attempts with real entry/outcome dates contribute once; outcome-only/inferred/clamped/reversed/missing dates are excluded with source explanations. Same-day duration is zero; pooled median and stage P90 use PERCENTILE.INC interpolation. All six stages remain visible with sample counts; primary is longest median, tied by queue size, oldest wait and stage order.

Queue counts each authorized candidate once across matching groups, requires an open associated requisition at cutoff, uses the latest applicable unresolved attempt and suppresses terminal/accepted candidates and gaps between stages. All scoped requisition/PIC contexts remain visible. Conflicting unresolved entries are disclosed. Reliable due dates classify overdue/today/upcoming; absent dates are Unscheduled. Deadlines edited after cutoff, invalid dates or migration history without reliable provenance are Unavailable. They retain waiting counts but suppress affected overdue comparisons/trend points. Source exports leave unavailable historical due dates blank. Follow up hydrates authorized records and opens the current detail drawer; retrospective context stays labeled.

Up to eight snapshot observations and non-overlapping completion buckets supply real mini charts. Comparison periods use the shared Performance convention and explicit dates. Prior zero has no percentage denominator; unavailable comparisons stay blank. Local status/search/stage/PIC controls filter the 20-row action list only. Detail drill-downs show removable chips and focus the action section.

Extended authorized inputs load lazily with primary-key pagination and exact-count/duplicate/page validation. Partial failures show retry; no partial report is published. Cache keys include user, environment and profile access context; Refresh/sign-out clear caches. Detail hydration uses authenticated reads. Candidate identity is not added to company RPC payloads; contacts and free-text notes are excluded from report loading/exports.

Stage Bottlenecks omits its four KPI cards from the screen only. PNG retains their values, trends/comparisons and complete action rows; Excel retains all summaries/contributions. Its primary-bottleneck banner is white with a semantic amber border on screen/PNG; notices and analysis/queues remain.

Each new view owns its PNG/Excel chooser in a static report header. Excel contains exactly Summary Data / Source Data: summary metrics/groups/statistics/trends and dated contribution ledgers, with local inclusion flags. PNG renders all filtered action rows. Shared generation locking, typed/literal cells and workbook styling follow the [export contract](design/dashboard-data-export.md); layout and owners are indexed in [Risk/Bottlenecks design](design/dashboard-risk-bottlenecks.md) and [Reporting](maps/system/reporting.md#risk-and-bottleneck-subviews).

## Configuration Page

Configuration opens at a root with Candidate failure reasons, Rejection letter formats and Teams invitation formats. The desktop view pairs a 260px folder navigator with breadcrumbs and contents. Reasons nest Actor → Main reason → Detailed reason; templates nest Thai/English → Format. Folders derive from existing data and have stable category/actor/language/reason-ID paths; no folder table or custom folder operations exist. `configurationFolder` restores the selected folder and invalid paths fall back to the closest existing parent. Phones use Browse folders in the existing mobile sheet; selection closes it and focuses the contents heading.

Search covers the selected subtree's bilingual reason labels and template names, showing parent paths. All/Active/Archived defaults to All, and displayed counts match results. Main reasons are folders with Edit, Active and Add detail controls; leaf reasons/templates are contents items. Reasons follow sort_order with ID tie-breaks; templates follow name with ID tie-breaks. Empty folders show a localized message and contextual Add where valid. Tree arrows/Home/End/Enter and visible focus are required.

Only System Admin/Admin Recruiter manage Configuration. Reason classification is fixed when editing; contextual creation prefills actor/parent, template creation prefills language. Archived mains remain named and editable but cannot receive new details until active. Existing reason validation, history snapshots, template variable tokens and template endpoints remain authoritative. `ConfigurationItemEditor` uses a drawer with parent context and localized fields. Dirty exit offers Save, Discard or Continue editing; navigation is disabled during writes, and browser unload protects unsaved drafts. Failed writes keep drafts and confirmed Active state. Successful writes followed by read failure offer refresh-only retry, without writing again. Reasons refresh only their catalog; templates refresh only both template catalogs. Refresh preserves selection, expansion and scroll. See the [folder contract](design/configuration.md).

## Recruitment Workflows

Requisitions:

- `Position` appears after `Section`.
- `Level (L)` is a dropdown from `0` to `14`.
- Interactive UI surfaces that present a requisition as a named record use `Position (L#)` as the primary identity. The shared formatter accepts stored numeric levels `0`-`14` with or without one case-insensitive `L` prefix, so `4`, `L4`, and `l4` all display as `L4`; missing, blank, malformed, or out-of-range levels omit the suffix and preserve the stored position text.
- Mobile requisition cards shorten a position longer than 30 characters to `trimmed position... (L#)`; tables, details, exports, and payloads retain the full position.
- The Select a hiring workspace picker applies that same 30-character requisition title rule at every breakpoint; its group cards use display position as title and immutable Group ID as secondary metadata.
- Requisition ID is compact secondary metadata. Native selection options use `Position (L#) — Requisition ID` so duplicate titles remain distinguishable. Raw IDs remain unchanged in breadcrumbs, dedicated Doc ID fields and columns, candidate Doc IDs, audit/destructive/data-quality records, URLs, search values, and payloads.
- Candidate Pipeline cards remain candidate-first and unchanged because a group can inherit multiple requisitions. Exports, Vacancy Waterfall reporting, PDFs, XLSX, and CSV schemas continue to use their existing raw requisition fields.
- SLA age starts from `pr_approved_date` and uses calendar days, except after a confirmed `did_not_start`, when it restarts from the latest Bangkok confirmation date without overwriting the PR date.
- Dashboard Waterfall uses the [period-end vacancy movement rules](#period-end-requisition-and-start-reporting). Performance effective fills exclude no-shows and Source Hired retains distinct historical accepted candidates. The active-requisition table/export shows Actual Age (PR-to-today) beside historical SLA age.
- SLA thresholds are L0-L6: 30 days, L7-L9: 45 days, and L10-L14: 60 days.
- Operational overdue styling applies only to open requisitions with open headcount, valid PR approved date, valid level threshold, and age greater than SLA.
- Requisition list and Home Needs Action show age/SLA context; overdue open Doc IDs render red.
- Requisition Sourcing link readiness shows Linked or Not linked from document_groups with a non-empty group_id, independent of candidates and fill status. Linked group IDs appear as context. Records use tone-colored text; Home and detail headers use their existing soft tags. Matching/unmatching refreshes readiness with the loaded data. Group Workspace readiness continues to summarize candidate coverage.
- Replacement requisitions require exactly one replacement name for every Headcount vacancy. The modal automatically adds fields when Headcount rises and confirms before trailing names are removed when it falls.
- Replacement names are stored as newline-delimited text in `replacement_names`; the RPC enforces the same non-empty-name/Headcount count.
- New Position requisitions submit `replacement_names` as null.
- After a new requisition is saved, the guided sourcing flow starts automatically.
- Department and Section are dropdowns sourced from `dep_sec_data.csv` through `/api/department-sections`. Department options are filtered by selected Site, Section is disabled until Department is selected, and the form submits Thai values for unambiguous organization choices, including previously saved English labels with a unique directory match. Duplicate English section labels include the Thai name. Unresolved legacy values remain selectable so recruiters can confirm the section before changing it.

Guided flow:

```text
Open requisition
  -> Create sourcing group
  -> Add match
  -> Ask whether candidate already exists
  -> Create candidate
  -> Candidate pipeline
```

Sourcing:

- Production sourcing writes use the selected Saturday reporting date unchanged for `week_start` and channel `effective_week`; do not shift it to Monday. Monday-key lookups remain a read compatibility fallback for older datasets.
- Sourcing help and applicant-entry descriptions show the selected reporting period from the preceding Saturday through Friday in English and Thai.

- Supported channels: Facebook, JobThai, JobTopGun, JobsDB, JobBKK, LinkedIn, Walk-in, Referral, Others.
- Workspace > Sourcing shows every expected group update week in a bounded date list beside one selected-week applicant editor from 1024px; smaller widths stack them. Selecting a date synchronizes the week picker and `sourcingWeek` context. An unsaved applicant draft requires confirmation before switching weeks. Existing save, validation, and role rules remain.
- A `group_id` can span sites when System Admin or Admin Recruiter adds a match. Site Recruiters may add requisitions only from a site already represented in the group; their normal assigned-site or matching-nickname/PIC permission still applies. Empty groups may take their first link as before. Admin-created mixed-site groups expose all represented sites throughout sourcing views. New Group remains limited to one site.
- Records > Sourcing shows unmatched Group IDs in a red warning section immediately above Weekly Work for System Admins and Admin Recruiters only; each item offers Details plus Link Group with that value prefilled. Site Recruiters and Viewers do not see this exception list.
- Records > Sourcing header order is `New Group`, Work Board/History toggle, then Week Starting. New Group uses `app_create_and_match_sourcing_group_v2` to create the group and one or more selected eligible requisition links in one transaction, then opens aggregate group Workspace Sourcing. System Admin and Admin Recruiter may select eligible open requisitions from one site; Site Recruiters may select only their assigned-site, matching-nickname/PIC requisitions; Viewer sees no setup action. The red unmatched exception panel retains its System Admin/Admin Recruiter-only Link Group action for historical cleanup.
- Site Recruiters can inspect every linked open group at their assigned site. Peer-owned cards remain read-only; only a PIC of an active, open linked requisition can save sourcing data or alter that group's matches.
- Weekly sourcing updates only show channels marked on the group or match snapshot.
- Group Details uses compact channel checkboxes, Save for display-name changes, and a confirmed icon-only Unmatch command.
- Group Details initializes the channel effective date from the selected sourcing week each time it opens. Each channel switch shows that week's saved state when available, and its confirmation names the effective date.
- Weekly sourcing saves applicant counts only. It does not clear or change channel booleans; channel marking is changed through sourcing setup. Unsaved weeks prefill applicant inputs from the latest saved group update.
- The Sourcing Conversion Quality panel is collapsible in Records > Sourcing and collapsed by default there.
- AppShell's compact top-right Site and Person in Charge selectors are the only Site/PIC controls. Shared `site` and `pic` URL parameters filter Records > Sourcing and Workspace > Sourcing; legacy `sourcingSite` and `sourcingOwner` links are read only when shared values are absent, then replaced without browser history. The filters constrain weekly cards, bulk scope, and the read-only Sourcing Groups table; Workspace also intersects them with its selected hiring case. Site Recruiters cannot widen their authorized scope.
- The Sourcing Groups table is a selected-week operational summary: Group ID (linked to Workspace), position, Site, PIC, requisitions, open headcount, candidate count, weekly applicants, and last saved time. It is not an editing or history surface.
- Sourcing Groups has a table-local Advanced Filters panel for text search, position, weekly-save status, and applicant-total state. It narrows only the summary table after the existing header Site/PIC and responsibility scope are applied; Clear restores the scoped table.
- Group Details > Add Match keeps ongoing, open-headcount, globally unmatched, and requisition-management eligibility. System Admin and Admin Recruiter can choose across sites; Site Recruiters can choose only requisitions from any site already represented in the group and must satisfy their assigned-site or matching-nickname/PIC permission. Header Site/PIC filters continue to scope sourcing records and do not narrow Add Match choices. New Group remains restricted to one site.
- Workspace’s Groups picker remains in the Groups toggle after creating an unlinked group; after a link succeeds, it opens that matched group’s workspace rather than the requisitions toggle.
- Doc ID options include position context, for example `DOC-001 - Accountant`.
- Unmatch removes one `document_groups` link. Candidates remain in the group pool; their requisition-match reference moves to another group match when available, otherwise clears.

Candidates:

- Candidates are reusable person profiles with an immutable creator. Site-recruiter creations inherit the creator site; administrator creations may have no home site. `candidate_applications.group_id` owns each hiring journey; legacy profile group columns are compatibility anchors only.
- Candidate channel is a dropdown filtered by the selected group’s marked sourcing channels.
- The creator/admin starts an unmatched profile’s first application in any eligible group across sites; creator/application-group PIC/admin may start further applications. The restricted destination directory lists groups with ongoing demand and remaining headcount, without exposing unrelated pipelines. `app_upsert_candidate_profile_v2` atomically saves a profile, its optional note, and optional initial application.
- New Candidate required fields are Name, Channel, and First Contact Date. Home site and Responsible recruiter controls are absent in New and Edit; the server owns creation defaults and ordinary edits preserve them. Name and Nickname share a desktop row and stack consecutively on phones. An application group is optional. Phone and Email are optional in New mode; supplied phone must be a valid Thai 10-digit number and supplied email must be valid. Email remains optional in Change mode, while Phone is required. Candidate ID remains optional in New mode because it is generated.
- New Requisition shows a Doc ID example (`RMP-0000-00-00-0000`) and a localized Line Manager name example. Pipeline Pending and Outcome remarks show localized, stage-aware guidance only; placeholder text is never saved.
- PR Approved Date, First Contact Date, and Pipeline Outcome date use the shared day-date selector. It displays Gregorian `DD/MM/YYYY`, submits the unchanged `YYYY-MM-DD` value, and uses Asia/Bangkok for today defaults; chronology and validation rules are unchanged.
- Name remains the official required identity; Nickname is optional, stored as nullable text, and every candidate label uses `Full name (nickname)` when a nickname exists (otherwise the full name alone).
- New and Change Candidate use localized identity placeholders. Thai Name is `โปรดใส่ชื่อจริง นามสกุล (เช่น จริงใจ กล้าหาญ)` and Thai Phone is `โปรดหมายเลขโทรศัพท์ 10 หลัก (เช่น 0941231234)`; the Name example is guidance only.
- Phone No. is optional for New Candidate and is stored as `NULL` when omitted. Any supplied value, and every Change write, must be exactly ten digits matching `^0[0-9]{9}$`; valid values display as `000-000-0000`. Existing invalid legacy values remain readable unchanged but must be corrected before a Change save.
- Reference Name is visible and required only when Channel is `Referral`; changing to another channel omits `ref_name` from the submitted candidate payload.
- Candidate contact and Pipeline stage dates may precede PR Approved Date, so recruiters can record pre-approval outreach. They still follow the existing Pipeline chronology and Bangkok-business-date rules.
- Candidate folder URL is stored in `candidate_folder_url` and shown as an external link in candidate detail.
- Candidate detail shows the complete shared profile, position interests, and one current profile note before accessible application tabs. Selected application content contains Journey, Application details, Contact references, and Activity; shared identity is not repeated.
- Candidate Pipeline Journey includes a derived first `Resume Screening` dot. It is shown as passed for recorded candidates, but it is not stored in `recruitment_logs` and is not an active Pipeline board column.
- Candidate detail keeps stage/result in tags instead of duplicate summary boxes. The Update process action only appears when the candidate is updateable; secondary navigation remains in the detail drawer action menu. Record tables/cards expose only the magnifying-glass View detail action.

Group doc URL context:

- Group-level document URLs are part of the shared workspace context, not isolated record links.
- Candidate detail, offer filtering, and requisition matching should resolve through `document_groups` so the UI can show the correct group, site, PIC, and position context for the current document URL.
- Group document context is the bridge between requisitions and candidate records when the user moves across the Hiring Workspace.

Process update validation:

- Users cannot update to a stage before the current stage.
- Update is unavailable if the selected application has a current failed stage. Another application starts independently.
- Update is unavailable if the candidate completed all active stages.
- Manual Process Update cannot open a future stage while the latest stage is still pending. No-activity candidates can create Phone Screen as Pending; active candidates must complete the current pending stage with a result before the next pending stage is opened.

Pipeline:

- The paired-status implementation record and compact cross-layer map live in `docs/CANDIDATE_PIPELINE_ADJUSTMENT_PLAN.md`; this section owns current product behavior.
- The six active stored stages, in order, are `Phone Screen`, `HR Interview`, `Line Interview`, `Test`, `Reference Check`, and `Offer`. `Resume Screening` is derived display/reporting state. `First Contact`, `Rejected`, and `Withdrawn` are not active board stages.
- One canonical `recruitment_logs` row owns one candidate/stage/round. `log_date` is system-derived and read-only: Phone Screen uses the required First Contact Date; every later Pending uses the preceding passed Outcome date. `interviewer`, `remark`, and nullable `estimated_action_date` remain Pending details. `result` plus `outcome_date`, `outcome_interviewer`, `outcome_remark`, and `outcome_recorded_at` are the optional Outcome.
- Superseded rows remain audit history but are excluded from current state, board lanes, primary Candidate Detail history, terminal guards, and funnel/report counts.
- Pipeline is group-based and resolves grouped doc IDs, sites, persons in charge, and group position.
- Candidate sourcing `Reference Name` remains the Referral-channel attribution field. Contactable employment references are a separate optional list: name, relationship, channel type/value, and Other label. Available references require one final Bangkok-dated conversation record with positive duration (minutes) and summary; unavailable or archived references require a reason and remain audit history.
- Every pipeline write requires a recruitment-writer role and candidate-management scope. System Admin and Admin Recruiter can manage all candidates. Site Recruiter writes require a linked requisition matching both the recruiter's assigned site and nickname/PIC. Viewer is read-only.
- Active stage panels use the current assigned-site accent as a tinted panel background; candidate cards remain neutral for scan speed.
- Active cards show candidate name, `{site}-{position} ({PIC})`, next-step icon, last updated date, and the optional estimated action date. Past unresolved estimates include an Overdue text label.
- Active cards are sorted by latest update ascending in each stage so the oldest update appears first.
- Stage headers show only the stage label and count. If any candidate in the stage has not been updated for more than 7 days, the stage label turns red.
- Aging candidate cards keep neutral card styling except the candidate action arrow turns red when that candidate has exceeded 7 days in the stage.
- Board filter and pipeline search live in a filter-icon popover at the right side of the board controls row, with the visible Group cards controls kept on the left. The popover supports Escape, outside-click dismissal, and active filter count.
- Do not show SLA/pass/fail/latest metric text under Pipeline stage names.
- Empty active Pipeline stage columns and empty Failed Candidates stage columns keep their body blank; only the all-empty Failed Candidates panel shows an empty message.
- A current Pending card menu orders `Pass stage`, `Fail stage`, repeatable-stage `Add another … round`, forward-jump targets beyond the immediate next stage, then `Edit pending details`. Line Interview and Test are repeatable: the action and same-column drag/drop Pass round N and atomically open round N+1; ordinary Pass exits to the immediate next stage. Pending date, estimate, interviewer, and remark are editable only on the current unresolved canonical record, guarded by `expected_updated_at`, and audited as `pipeline:pending-edit`. The optional estimate may be cleared and may be past, today, or future, but cannot precede the Pending opened date. System Admin and Admin Recruiter can use this edit for every manageable candidate; Site Recruiter remains limited to matching Site and PIC.
- Pass shows locked stage/round context, editable Pass Outcome, and the required derived Next Pending (except Offer); it submits the stored Current Pending values unchanged and permits an optional estimate for the next Pending stage. The Next Pending opened date is read-only, equals the selected Outcome date, and is derived server-side (legacy client date input is ignored). Fail shows stage context followed directly by the locked-result Fail Outcome; saved Current Pending values are carried invisibly and preserved. Outcome date defaults to Bangkok today, interviewer defaults from Pending, and Outcome remark starts blank. A non-Offer Pass requires the immediate next Pending in the same transaction; Fail creates none and is terminal. Offer Pass creates no next stage and returns candidate/group/eligible-requisition handoff context; only that RPC response opens the offer-creation prompt.
- Fail requires Who ended the process (`ผู้สมัครปฏิเสธ / ถอนตัว` or `บริษัทไม่พิจารณาต่อ`), Main reason, and Detailed reason before review/save; its remark is optional. Main and detailed choices cascade and reset on parent changes. The initial catalog is seeded from `Recruitment_Rejection_Reasons.xlsx` (two actors, ten main, 35 detailed reasons). Configuration allows System Admin and Admin Recruiter to add, rename, reorder, activate, or archive reasons in Thai and English; top-level actors and an existing reason's classification are fixed. Archived reasons leave new selections but remain readable in saved history. The server validates active parent relationships atomically with Fail. Failed logs retain structured IDs and bilingual labels captured at save time, so later catalog edits do not rewrite history. Candidate Detail, Pipeline failed register, and audited admin correction show the saved hierarchy; older failures without one remain unclassified. Rejection-letter content does not automatically include internal reasons.
- [Configuration](#configuration-page) shows icon-only Add main/Add detail and Edit controls with specific accessible names; a labeled Active switch activates or archives each reason. A reason mutation refreshes only the reason catalog, keeps the section open and scroll position stable, and shows an inline saving state. Successful saves close the editor; failures preserve the draft and last confirmed Active state. If the write succeeds but catalog refresh fails, retry the read without repeating the write. Editing a detail displays its parent even when that main reason is archived; an archived main cannot receive a new detail until reactivated.
- Reference Check Pass requires every currently Available candidate reference to have a saved final check; zero references, unavailable references, and archived references do not block. Reference Check Fail stays available. The same database trigger prevents a forward jump from bypassing this requirement.
- Forward jumps from drag/drop and card actions open the same confirmation without writing immediately. Every crossed stage has Pending plus Pass details, the target has required Pending details, crossed stages must be consecutive and Pass-only, and the entire jump commits or rolls back atomically.
- Date order is `previous Outcome <= current Pending <= current Outcome <= next Pending <= Asia/Bangkok business date`; same-day transitions are valid.
- `estimated_action_date` is not part of Outcome chronology: it must be null or on/after its own Pending opened date, and completion preserves it as historical/audit metadata even when the actual Outcome happens earlier or later.
- A System Admin may correct Outcome and Pending dates for every canonical stage, even when downstream stages are completed; completed downstream history is never shifted. A corrected Pending date must remain between the preceding Outcome and its own Outcome, and its estimate cannot precede the corrected Pending date. For an unresolved immediate next Pending stage, an Outcome correction re-derives that Pending date.
- Candidate Detail presents the current Pending details and, for an authorized recruiter, an Edit Pending Details action that opens the same Pipeline edit workflow; viewers and out-of-scope recruiters do not receive this control.
- Line Interview and Test are multi-round. `Pass stage` exits Line Interview to Test round 1 and Test to Reference Check. `Add another … round` passes round N and opens round N+1; rounds and dates must be sequential.
- Candidate Detail keeps Resume Screening in the derived journey, then shows an expanded Current Stage panel and Completed Stage History with Pending and Outcome/Awaiting details. Edited and Migrated indicators include text, migration notes remain visible, and each canonical stage links to its filtered Audit Log. Board cards remain compact.
- Outcome result is immutable. System Admin may correct only completed Outcome date/interviewer/remark; correction supersedes the old canonical row, inserts a replacement, and leaves downstream state unchanged.
- Database row locks, optimistic timestamps, superseded-aware guards, role/PIC checks, and canonical delete protection enforce the same rules when the UI is bypassed.
- Failed Candidates use the same stage-column layout as the active pipeline for the current last-7-days window.
- Failed candidates remain workflow state. They should stay visible in Pipeline failed-candidate sections, but a failed candidate in an active stage is not a Data Quality issue.
- Failed candidates may review/edit Thai or English rejection-letter content from Pipeline or Candidate Detail. Delivery effects, approval flow and shared-mailbox behavior are owned by the [rejection-letter contract](REJECTION_LETTER_POWER_AUTOMATE_CONTRACT.md); the current contract sends approved content. System Admin manages active templates.
- Passed Offer uses the same compact card arrangement in responsive multi-column layouts. Write roles see `Create offer` on passed-Offer cards only when no offer record exists for that candidate.

Command dispatcher:

- Workspace actions use a command dispatcher to route intent to the correct surface.
- Dispatcher targets include open detail, create record, update record, advance stage, add match, and start offer actions.
- The dispatcher should preserve current workspace context and open the corresponding embedded modal or drawer rather than sending users to a blank page.
- Offer-pass handoff is confirmed through the dispatcher. When a candidate passes Offer, the handoff into offer creation/update must preserve the candidate identity and requisition context until the user finishes or cancels the offer flow.
- Confirmation invariant: the pass confirmation and the resulting offer action must refer to the same candidate and resolved requisition context. Users should not confirm Offer pass for one candidate and land in another candidate or unrelated requisition Offer flow.
- Candidate Pipeline Journey connector segments color completed passed-to-passed history, and pending/failed current stages color only the incoming connector from the previous stage. The outgoing future segment remains neutral.

Offers:

- New Offer only shows candidates who passed Offer and have no offer record.
- After selecting a candidate, Doc ID options are limited to available requisitions in the candidate’s group.
- Available means not filled, not cancelled, open headcount greater than `0`, and no existing offer for that candidate/doc pair.
- Offer Type and Replaced fields were removed.
- Change Offer locks candidate and Doc ID and allows editing accepted date, first working date, and remark.
- New Hire Confirmation is due on the first working date for accepted offers. Recruiters confirm `started` or `did_not_start`; the latter requires a reason, preserves offer history, removes its operational headcount coverage, and may reopen the requisition. Only System Admin and Admin Recruiter may correct a saved confirmation. Database triggers refresh the affected requisition status after every offer insert, delete, accepted-date/start-confirmation change, or Doc ID reassignment; a reassignment refreshes both the old and new requisitions.
- The shared header notification center sits immediately before the priority bookmark. A recipient is eligible only when the complete trimmed PIC name matches exactly one recruiter profile nickname or full name, without case sensitivity; ambiguous or unmatched assignments receive no notification. It shows bilingual in-app reminders for the assigned recruiter, opens Candidate Detail when selected, and displays unread count plus retained history. Each row presents candidate name - event, timing, position/site/requisition, and a labeled reminder or first-working date. The bell uses a light-blue border; the panel close icon matches the detail drawer and the larger unread dot aligns with its right-hand column. New Hire Confirmation appears from the first working date until start is confirmed or recorded as `did_not_start`. After `started`, probation reminders use the offer's `first_working_date` as day 0 and fire 7 days before, 3 days before, and on days 45, 90, and 119. Bangkok dates determine reminder days. Each reminder is unique per offer/date/milestone/timing; users can mark their own notifications read. Changing or resolving the offer closes obsolete active reminders while preserving their history. If the same reminder becomes applicable again, it reopens with its prior read state. The daily database job runs at 09:00 Bangkok time; missed runs backfill reminders whose reminder date has passed.
- Candidate Detail keeps compact offer details above Working Confirm. Shared green-check Accept/red-X Reject icons open attendance review with started/did_not_start preselected; rejection requires a reason and saved corrections remain admin-only. Home New Hire Confirmation uses the same icons and review flow. Sourcing is a two-surface workflow: the default Weekly Work Board lists open groups needing the selected weekly applicant record; embedded Workspace Sourcing shows the selected group's Saturday–Friday slots and one inline editor, with Details opening the group drawer. The selected Saturday is the sourcing update date and covers the preceding Saturday through Friday (for example, 26/09/2026 covers 19/09/2026–25/09/2026); display that range beside the update date. Sourcing work-board cards use the display position as title and immutable `group_id` as the subtitle. Lifecycle History shows saved and expected-unrecorded group/week slots with search, sorting, and sidebar filters. The Weekly Work board retains the develop card layout and its 25/50/100 cursor paging. A group detail drawer owns display-name and channel configuration, never the ID. Responsible recruiters may change an open managed group; channel changes preserve `NULL`/unrecorded values rather than silently using zero.
- The Offer surface is compact by design: offer actions, reconciliation prompts, and linked record actions should fit the shared workspace without reintroducing recommendation panels or redundant pipeline summaries.

### Pipeline scoring and stage returns

- Each application has one shared integer rating from 1 to 5. Existing applications start unrated. Scoring searches, filters, sorts and pages the authorized application list. Existing application management permissions govern rating changes and stage returns.
- Move Back requires a reason and an earlier stage the application reached. Restore requires a reason and applies to a pipeline rejection, candidate withdrawal or declined offer. Restore defaults to the closed stage and also offers earlier reached stages. Returning to Offer creates a fresh pending decision. Resolve an accepted offer before returning an application. Confirmed starts use a separate correction process. A conflicting active application in the same candidate and group blocks restoration.
- Each return records its source, destination, actor, time and reason, and creates one new pending attempt. Recruiters can move back again while an earlier reached stage is available. Valid earlier passes and all original pending and outcome records are retained with reversal links and reasons where applicable. A prior rejection message or declined offer remains in history. The new attempt starts its wait clock on the actual Bangkok return date.
- Pipeline Overview, Rejections and Stage Bottlenecks apply corrections effective through the selected Bangkok period end, bounded by the present for future ranges. Details and exports use the same rule. A failure reversed by the cutoff leaves rejection totals, while a still-valid earlier pass keeps its original date. A March failure reversed in April still appears in March. A combined March–April report excludes that reversed failure, and a candidate still waiting at the returned stage appears in the applicable bottleneck queue.

## Data Model

Supabase tables:

- `profiles`
- `recruitment_notifications` (recipient-scoped history and per-user read state)
- `requisitions`
- `requisition_logs`
- `position_groups`
- `document_groups`
- `candidates`
- `candidate_applications`
- `candidate_application_assignments`
- `candidate_notes`
- `candidate_requisitions`
- `recruitment_logs`
- `offers`
- `sourcing_weekly_updates`
- `vacancy_weekly_snapshots`
- `change_logs`

The dashboard waterfall currently uses live requisitions and accepted offers. `vacancy_weekly_snapshots` remains available for future imported snapshot workflows, but it is no longer required for the dashboard chart.

Important newer fields:

- `requisitions.replacement_names`
- `candidates.candidate_folder_url`
- `recruitment_logs.stage_instance_id`, Outcome detail fields, Pending edit metadata, record origin/migration note, and supersession metadata.
- sourcing channel flags and applicant counts for LinkedIn, Walk-in, Referral, and Others.

Candidate profiles store `home_site`, `responsible_recruiter_id`, and `position_interests`. Applications own group membership; assignment intervals preserve transfer history. Recruitment logs, offers, reference assessments, and explicit requisition associations carry `application_id` plus a consistent candidate ID. Logs retain separate entry/outcome assignment references. Offer-backed `candidate_requisitions` remains an audited projection; saving a pool profile creates no requisition link or stage. See [Independent candidate profiles](#independent-candidate-profiles) for counting and access rules.

New group-scope migration:

- The current schema changes standardize Hiring Workspace behavior around group scope.
- Group-scoped lookups now drive the workspace journey, document URL context, candidate matching, and offer availability rules.
- Any future migration in this area should keep `document_groups`, `position_groups`, `candidates.group_id`, and optional `doc_group_id` aligned.

Protected RPC functions handle all recruitment writes:

- `app_upsert_requisition`
- `app_insert_requisition_log`
- `app_upsert_position_group`
- `app_create_group_match`
- `app_create_and_match_sourcing_group_v2`
- `app_unmatch_group_requisition`
- `app_delete_recruitment_record`
- `app_upsert_sourcing_weekly_update`
- `app_upsert_candidate`
- `app_start_pipeline_stage_v2`
- `app_update_pipeline_pending_v2`
- `app_complete_pipeline_stage_v2`
- `app_pass_pipeline_jump_v2`
- `app_correct_pipeline_outcome_v2`
- `app_upsert_offer`

## Security

Recruitment notifications are scoped to the assigned requisition recruiter. Row-level security restricts reads and read-state updates to the recipient; authenticated users can update only `read_at`. The scheduled generator is private and runs with database ownership so it can create recipient rows without exposing a generation endpoint.

- Anonymous users cannot read or write recruitment data.
- Authenticated users receive access by `profiles.role`.
- System admins can delete recruitment records through explicit destructive confirmation. User profiles are excluded from this delete policy.
- Delete/unmatch actions are RPC-authorized; unmatching preserves the group candidate pool and does not orphan candidate history.
- Roles: `system_admin`, `admin_recruiter`, `site_recruiter`, `viewer`.
- `system_admin`: full recruitment-data access and user administration.
- `admin_recruiter`: full recruitment-data editor, setup/group/match editor, but not user administrator.
- `admin_recruiter` can select and assign any eligible recruiter as `person_in_charge` when creating or changing a requisition. `site_recruiter` submissions are forced to the signed-in recruiter's assigned site and nickname.
- `site_recruiter`: recruitment writer for assigned scope, including group and match creation.
- `viewer`: limited read access to the workspace and related records.
- System admins can create app accounts and update nickname/site/role mappings through `/api/admin/users`.
- Audit triggers write `change_logs` for every important table mutation. Audit Log presents date/time, entity, record ID, action, actor, and a field-change disclosure in one bounded desktop table; its existing filters and mobile sheet remain.
- Recruitment-data RPCs should use recruitment-writer permission checks. User administration remains system-admin only.

## Visual System

The UI uses `docs/design.md` as the visual source of truth, adapted to the GFPT recruitment workspace as a restrained operational Swiss hierarchy:

- Deep Navy `#0B132B`: page titles, section titles, record names, Doc IDs, candidate names, and primary metric values.
- Slate/Cool neutrals: labels, metadata, helper copy, timestamps, inactive controls, borders, grids, and empty states.
- Assigned-site accent: active navigation, primary actions, selected filter/tab states, focus treatment, and allowed visualization fills use the signed-in user's `profile.site` color. `HQ` uses waterfall replacement teal `#0AA0C3`, `KT1` uses waterfall replacement blue `#146EFA`, `KT2` uses waterfall replacement purple `#411EDC`, and users with no/unknown site fall back to current blue `#0A3CDC`.
- Orange/amber and scarlet: warning/risk only. Pair color with text or icon cues.
- Electric blue, teal, and purple should not be used as general UI accents. Use only when a specific visualization requires extra series separation.

Shared UI behavior:

- Prompt font usage.
- Calm dense internal-operations direction with a playful modern Swiss tone: crisp grids, compact surfaces, strong typography, and low color noise.
- Shared tokens in `src/app/globals.css` define the ATS blue scale, neutral scale, 12-16px radius system, focus rings, shadows, `ats-card`, `ats-card-subtle`, `ats-input`, and the sticky table viewport.
- `Button`, `Panel`, `StatCard`, `EmptyState`, `StatusBanner`, `TableControls`, `Operations`, and route card surfaces should carry the visual system before adding route-specific classes.
- App shell uses a blue rail with white active-route surfaces; the selected icon/action color remains assigned-site accent through `--app-primary`.
- Home keeps Today’s Work as the dominant panel, with Recruitment Records as a single tabbed work surface. Tab selection, counts, and record card hover/focus states use the ATS shared primitives.
- Dashboard keeps Vacancy Waterfall first inside the combined Waterfall/active-requisitions panel; Pipeline Funnel remains a separate reveal panel around the unchanged report logic.
- Workspace selected-case context is a sticky command header; section tabs use compact selected surfaces and route to the existing embedded work surfaces.
- Prefer neutral-first cards, tables, panels, and menus. Use typography, weight, spacing, and borders before adding color.
- Summary cards and operational metrics use navy values by default; tone may affect a small border/accent or risk text only.
- Generic tags use bright semantic fills with white text; primary/success tags inherit a contrast-safe assigned-site accent mix. Candidate Detail soft tags and Home calendar event colors retain their component-specific treatments in [Candidate Detail design](design/candidate-detail.md) and [Home design](design/home.md), including green success/confirmed-start states.
- Vacancy Waterfall restores HQ (`#0AA0C3` replacement / `#90F5EC` new), KT1 (`#146EFA` / `#80BDFF`), and KT2 (`#411EDC` / `#C7BCF5`) colors in chart and legend; other sites use deterministic fallback colors. Preserve connectors, callouts, and print CSS.
- Pipeline Funnel uses one dominant assigned-site data fill with subdued neutral grid/table structure.
- Magnifying-glass icon buttons for record View actions.
- Requisitions, Candidates, and Offers tables/cards expose only the magnifying-glass View detail action. Workspace, related-record navigation, and write actions do not appear in table/card rows.
- Detail drawers keep neutral 3-dot secondary actions; write roles see `Change record`, viewers do not. Candidate Detail orders flat LampDesk, Pencil, and More actions; its four-node trend Journey Update opens the same eligible process commands in place. Flat Journey sections own spacing; StageRail owns state/a11y. Collapsible References and Activity retain policy callouts and the unboxed status timeline; Profile copies populated raw values. Requisition Detail uses the same identity header, soft status/readiness tags, flat utilities, and responsive profile grid. It retains its existing metrics, issues, fields, funnel, related records, actions, permissions, and disclosure behavior; only the presentation changes.
- Standalone Records pagination follows the [shared Records contract](design/controls.md#records-tables-and-fixed-pagination).
- Data tables use shared sortable/filterable headers with sort cycling, filled filter inputs, and filtered rows applied before pagination.
- Standalone Records tables use a shared horizontal viewport and an adaptive number of 48px desktop rows. Sourcing weekly work uses cards; Pipeline boards keep their stage headers. Mobile record cards remain non-sticky.
- Desktop sidebar can collapse to an icon-only `72px` rail with persisted `localStorage` preference; expanded width remains about `248px`.
- Accessible StageRail semantics.
- Keyboard-accessible pipeline stage update actions.
- Pipeline defaults to Board and its Table is a sortable record register with one row per canonical candidate stage/round. It persists view/search/filter/sort/page state in the URL and can reveal superseded correction history separately. System Admins and Admin Recruiters use an audited modal to correct pending/outcome detail and dates; stage/round stay fixed, chronology violations are rejected, and Site Recruiters/Viewers remain read-only.
- URL query params for shareable site, person in charge, language, and Dashboard date/detail state.
- Use the local `internal-ops-ui` skill for recruitment UI design and polish. Retired marketing design skills are not part of this workflow.

## Language System

- English and Thai UI text is controlled by `src/lib/i18n/dictionary.ts`; keep this as the single source for app labels, aria text, placeholders, empty states, table controls, modal labels, and shared domain labels. Every visible date entry/filter uses the shared calendar and displays Gregorian `DD/MM/YYYY`; its stored, URL, sort, and RPC value remains ISO `YYYY-MM-DD`.
- Language is `Language = "en" | "th"` and persists through `localStorage["recruitment_lang"]` plus the `lang` URL parameter in authenticated navigation.
- Login is outside `AppShell` but still reads and writes `recruitment_lang`; check `/login` after language, theme, Tailwind, Button, Field, or Tag changes.
- Translate UI/application text only. Do not translate stored HR data, names, emails, URLs, IDs, site codes (`HQ`, `KT1`, `KT2`), Doc IDs, Group IDs, or database free text.
- Thai mode covers every app-controlled UI string, including responsive controls and dynamically opened modals. Keep approved external brands and HR acronyms unchanged (for example `Pipeline`, `SLA`, `Group ID`, JobThai, JobsDB, JobBKK, LinkedIn, `HQ`, `KT1`, `KT2`). Dictionary parity is required: every English key must have a Thai value.
- Use helper labels for roles, request types, requisition statuses, process stages, results, and repeated timeline phrases. Keep Thai short, recruiter-friendly, and compact for tables/cards.
- `CommandSelector` is the shared selector system for AppShell filters, Vacancy Waterfall Metric view, Report Month, and create-form choices. Its triggers share icon, selected label, chevron, rounded border, hover/disabled/focus states, and selected-row checkmark. Compact density is header-only; Dashboard and create forms use regular density. Option-list selectors use listbox semantics; Report Month has the same shell and lifecycle with a year-navigable month grid. Enter, Space, or Arrow keys open; arrows move the active choice; Home/End jump; Enter/Space select; Escape closes and restores trigger focus; outside click dismisses. Create selectors preserve current form/RPC contracts through a hidden named input; a contextual Workspace Group ID can be locked read-only.

Login/theme check:

- `/login` is outside authenticated `AppShell`, so it must define the fallback site accent itself and must not depend on `profile.site`.
- After changes to `tailwind.config.ts`, `src/app/globals.css`, `src/lib/site-theme.ts`, `Button`, `Field`, or `Tag`, restart the local Next dev server and verify `/login`; Tailwind/theme config changes can leave the dev server serving stale page HTML with missing or outdated CSS.
- If `/login` renders in browser-default styles, check `/_next/static/css/app/layout.css`. A `404` usually means `pnpm build` or another Next process rewrote `.next` while `pnpm dev` was still serving. Stop the dev server, clear the generated `.next` output, restart `pnpm dev`, then reload `/login`.

## Verification Commands

Use these before pushing product changes:

```powershell
pnpm typecheck
pnpm build
```

If browser behavior changed, also run or manually verify the impacted flow at `http://localhost:3000`.

## Documentation Rule

Update this file when routes, workflows, database tables, RPCs, roles, or visual structure change.

## Independent candidate profiles

- `candidates.created_by` is immutable and independent of application PICs. `home_site` is nullable for administrator creation; a site recruiter must have a configured account site. Legacy creator backfill uses unambiguous creation audit actors and preserves timestamps/outcomes.
- Unmatched means no application has ever existed. Creator/admin can read the full unmatched profile; all signed-in roles can discover only ID, interests, creator label, and saved date through a server-redacted projection. Other identity/contact/CV/reference/note values never enter browser data. Only creator/admin can start its first application.
- Matched profiles retain scoped group/site reads plus creator/admin access. Shared-profile edits belong to creator/application PIC/admin. Creator status alone grants no foreign journey access. Closing all journeys does not restore global masked discovery.
- All PICs on requisitions linked to an application's current group can read its linked requisition/offer context and manage that journey, without receiving extra requisition write privileges; site membership alone is read-only. Stage, assessment, offer, meeting, letter, and transfer writes enforce PIC/admin authorization on the server. Creator/PIC/admin can add independent applications across sites. Source PIC/admin can transfer across sites, with existing accepted-offer and meeting blockers.
- One journey per candidate/group across current and historical assignments, including closed journeys. The original journey may transfer back; a different/new journey cannot use that group. Internal unique candidate/group claims enforce the rule for RPC, legacy, and direct writes (`APPLICATION_GROUP_ALREADY_USED`). Transfers preserve the ID, stage/round/results, and entry/outcome assignment attribution. Access follows destination scope; former PICs receive no special retention.
- Each candidate has one optional current profile note. Creator/admin edits or clears it with expected note ID/version; creator/application PIC/admin reads it. PICs cannot inject a note edit through profile writes. Unauthorized readers receive no note, snippet, author, or count. Protected audit records retain revisions.
- Contact duplicate review runs on Review changes and again on write. It lists only authorized full-profile matches, with candidate IDs and phone/email match categories. The popup supports Open existing profile, Back to form, and Continue as a separate candidate. There is no checkbox, merge, or automatic duplicate block. Normalized contacts and the reviewed match set must still match at write time.
- Registry counts distinct authorized people; masked unmatched summaries are separate from full profiles. Search masked entries only by permitted fields. Active counts/history reflect authorized journeys; never fabricate hidden application counts or classify an out-of-scope journey as unmatched.
- Edit application reviews changed fields for one application. Group and sourcing changes commit atomically with one version increment. Reassignment uses the existing eligibility, reason, history and access rules. A rejected reassignment leaves sourcing unchanged.
- Sourcing type belongs to the application. Passive means the candidate applied or approached first, including through a job site. Active means the recruiter reached out first. Every new application needs one choice. Older applications start with `NULL` and display Not recorded until classified. Administrators and current application PICs can classify or correct authorized active and closed applications. A saved classification cannot be cleared and follows the application on reassignment. The candidate profile's Source records the channel.
- Application tabs include active and closed authorized journeys, active first/newest first. Registry opening with multiple journeys requires selection; contextual `applicationId` links select exactly. Journey actions always use that application's ID. Shared profile information is shown once above tabs.
- Current group pipeline counts active assigned journeys; group historical totals and company profile totals count distinct people. Entry/outcome assignment determines event attribution; actual offer requisitions determine headcount. Reassigned in/out counts remain transfer-event counts, without fabricated assessments.
- Workspace Groups Table/Cards preference remains per-user, with Table default and one uncapped filtered/sorted result model.

Behavior owners: [Candidate detail](design/candidate-detail.md), [Workspace](design/workspace.md). Verification and migration: [profile redesign record](work-items/candidate-profile-redesign/implementation.md).

## Rejection analytics

Dashboard → Pipeline & Sources → Rejections is a read-only, authorized failure-event report. It inherits common Period/Site/Department/Level and header Site/PIC/Priority restrictions. Existing candidate/application RLS remains authoritative; visible profiles do not grant visibility into hidden applications. Dashboard retains its desktop requirement.

Count one canonical failed outcome (result 0) per stage instance, excluding superseded records. Separate reopened attempts and applications count separately, even if the person later progresses or succeeds. Normalize legacy attempts with the existing stage-history rules; pending rows never count. Canonical outcomes require outcome_date; legacy outcomes may use their recorded log_date. Interpret timestamps in Bangkok and include both period boundaries. Creation/edit timestamps never replace missing outcome dates.

Attribute events through outcome_assignment_id, validating that it belongs to the same application. Never fall back to the current group when assignment history or an explicit unresolved assignment exists. Where no assignment history exists, use the application's group or legacy candidate/document-group context. A shared group contributes one event if any linked requisition matches scope; retain all matching requisition context without multiplying events.

Saved bilingual reason snapshots remain display truth after catalog edits or archival. Group by actor and saved reason ID when present; otherwise use actor and saved bilingual labels. Missing actor and missing reasons are independent classifications. Do not infer reasons from remarks or letter content. Dated legacy failures remain visible as Unclassified as necessary. Undated failures with resolvable matching recruitment scope are disclosed across history, excluded from period totals, and explicitly cannot be assigned to a period. Unresolved recruitment context is disclosed separately for in-period or undated authorized events; it cannot be attributed to a selected Site/Department/PIC. Ordinary out-of-scope events are excluded without being called data defects.

Summary shows total events, company/candidate/unclassified actor counts, distinct people and distinct applications. Actor categories reconcile to total; shares divide by selected failure events, with no processed-candidate denominator. No previous-period comparison. All local filters affect selected-report summaries, bars, stage/trend charts and records. Treemap uses the explicitly labeled comparison population below. Actor, stage, main/detail reason and name/ID search persist in URL/session alongside sort/page; changing a parent reason clears its dependent selection. The first ten reasons retain shares of the full filtered total. Stage bars retain six active stages followed by any historical labels. Time buckets are daily through 31 days, Saturday–Friday weekly through 120 days, otherwise calendar months, zero-filled and clipped at boundaries.

Candidate drilldowns pass applicationId to existing authorized hydration. The first records page loads independently of the chart summary. Each section retries independently and shares the same effective scope. PNG and Excel freeze the selected report, export every matching event irrespective of pagination, and omit contact details/private notes. Excel retains two worksheets and typed dates/numeric shares. Presentation: [Rejection design](design/dashboard-rejections.md); implementation and checks: [Reporting](maps/system/reporting.md#rejection-analytics).

### Reason treemap and comparison population

Rejections alone defaults to Treemap, with a saved Treemap/Bars preference. Main-reason comparison applies period, authorized recruitment/header scope, actor, stage and search, ignoring Main/Detail selections. Selecting Main drills into its detailed comparison; that population additionally applies Main while ignoring Detail. Selecting Detail filters the selected report but retains sibling comparison values. Treemap percentages divide by its labeled comparison total. Bars retain selected-report counting. The breadcrumb clears Main/Detail; changing views preserves selection; clearing report filters preserves the view.

Weekly buckets start Saturday/end Friday in Bangkok, clip both boundary buckets to the selected date range, and remain zero-filled. Granularity thresholds remain daily ≤31 days, weekly 32–120, monthly >120. No other dashboard's weekly convention changes.

PNG captures the active view with full comparison labels and selected records. Excel retains selected-event source rows and adds separate comparison summary/source tables, including a selected-report contribution flag; exactly two worksheets remain. No schema or authorization change is required.

## Recruitment design adjustments

Pipeline boards preload complete authorized card projections and display five cards per stage/terminal section with independent page-number icon navigation. Standalone table/history follows [Records fixed-size pages](#records-fixed-size-pages). [Pipeline contract](design/pipeline.md).

Workspace Cards contain only name/top-right ID and readiness/site/owner tags, with one/two/three columns at below-768/768–1279/1280+ pixel widths. Table view retains detailed fields. Selected groups show filled/total with remaining demand beneath. Scoped sourcing history/editor and aggregate summary load independently; incomplete/missing is distinct from recorded zero. [Workspace](design/workspace.md#group-cards-ratios-and-scoped-sourcing).

Home record pagination sits outside the Sourcing Update, Data Quality and New Hire Confirm table viewport. Offers use compact dates and a pencil; Working Confirm Accept/Reject preselect attendance for review, preserving eligibility and correction rules. [Home](design/home.md#record-footer-placement-and-loading), [candidate detail](design/candidate-detail.md#compact-offers-and-working-confirm), [shared loading](design/controls.md#data-loading-and-retry-controls).

### Calendar start confirmation

Start-working events in the calendar month grid, phone agenda, expanded date list and Today’s Events open a New Hire Confirmation popup. It reuses the Records row’s candidate, requisition, site/owner, first-working date, state and green Accept/red Reject controls, with two-column desktop and stacked phone fields. The candidate name inside the popup still opens the selected application’s Candidate Detail.

Reload the exact offer ID from the calendar event identity and its requisition through existing RLS-protected reads. Verify candidate, application, acceptance, event date and ordinary classification. Missing/inaccessible, changed-date, no-show or newly secret records fail closed; transient read failures have Retry. Access/filter/refresh changes clear the popup and late responses cannot restore it.

Due/unconfirmed starts use the same permission gate and attendance actions as Records. Future, confirmed and viewer starts are read-only in this popup. Accept/Reject preselect the existing review; rejection requires a reason. No write occurs before Save review confirms, using the freshly loaded offer timestamp for concurrency. Attendance does not edit acceptance/first-working dates. Existing server checks, no-show capacity/SLA effects, post-save invalidation and Candidate Detail admin correction remain. No new SQL. [Design](design/home.md#calendar-start-confirmation).

### Home metric lists

Today’s Work has a floral card border. Each visible metric row has a ↗ action opening the exact records behind its existing count, within current header Site/PIC/priority filters and reader permissions. Definitions remain unchanged:

- Open requisition: non-filled/non-cancelled requisitions with remaining headcount.
- Urgent items: the complete risk-ranked Home work queue, paginating beyond the legacy top-ten preview.
- Aging candidates: active application journeys with a non-superseded pending action scheduled before Bangkok today. Its helper/popup explain overdue scheduled actions; the count is not changed to seven-day inactivity.
- Sourcing gaps: groups linked to eligible open requisitions without a saved update dated later than Bangkok today minus six days.

Authenticated invoker `app_home_metric_page_v1` returns 25 rows per page with stable priority/ID continuation and a current exact total. Canonical report populations exclude secret activity even for admins; shared candidates reveal only ordinary journeys. Candidate/offer rows open the selected application, requisitions open existing detail, and sourcing rows retain header context when opening the group. No popup rows load during Home startup. Filter, user/access-scope or refresh changes clear/close the popup; reopening reads fresh data. Retry preserves loaded pages. [UI contract](design/home.md#metric-list-popups), [owners/checks](maps/system/home.md).

### Independent Home data loading

Home may render same-tab aggregate snapshots for up to 30 seconds while refreshing. Snapshots are keyed by access identity/version and header filters, contain no urgent item rows, and are cleared on sign-out, permission denial, classification changes and relevant mutation invalidation. A first visit or expired snapshot requires a fresh read.

Home essential metrics use `app_home_core_summary_v1`, independently of calendar and selected record pages. Urgent items begin after core metrics and the selected records settle (success or failure), independently of banner and calendar. Welcome daily-message ratio uses the independent app_home_welcome_message_v1 RPC as soon as the authorized profile and popup are ready; it does not wait for candidate-stage counts. Full Welcome counts begin after core metrics and selected records settle; banner and calendar completion do not gate them. Message and count regions have independent loading/error/retry states, and Close/View Pipeline remain available while counts load. Welcome can reuse a same-tab, same-access summary for at most 30 seconds while refreshing; snapshots are also keyed by the Bangkok date. After a failed urgent refresh, the previous count is retained only for the same access and filter scope and is explicitly labeled stale; without a prior count or after access denial, the count is a dash. A manual retry requests a fresh result. Data Quality count and 25-row cursor pages load on opening its tab; an unloaded count is a dash, never zero. Scope/identity/refresh changes reset quality pagination and totals. Each section has independent error/retry handling. Welcome retains profile-responsibility/PIM rules and once-per-session dismissal; header filters affect Home/banner data without refetching Welcome. The combined legacy Home RPC remains compatible for old clients. Recent activity is not fetched when there is no visible consumer.

### Candidate Pipeline loading and committed saves

Operational boards load visible stages independently in cursor blocks of 25, display five cards before grouping, and defer exact totals. Offscreen stages load on scroll/focus; phone disclosure stages load when opened. Home keeps its existing bounded page/sort/cursor behavior and shows records before counts. Selected candidate workflows apply authorized successful receipts to visible rows and open detail, then combine affected refreshes for 100 ms. A stage change reveals its destination block without resetting other stages; excluded candidates retain the filters and receive a saved-result message. Pending saves do not speculate about completed stages. See the [Pipeline contract](design/pipeline.md).

### Record Sourcing loading

Record Sourcing uses the bounded `sourcing_records` projection; legacy sourcing interfaces remain compatible. Only the visible Board or History requests records/counts, and standalone Sourcing does not request embedded charts. The selected embedded week and preceding-week comparison load independently before the 25-week navigator and summary charts. Load more appends older weeks on demand; the date picker opens any lifecycle week without traversing earlier pages. Navigator/chart results do not reset the draft. Editor, navigator and chart failures have independent retry states; unknown counts remain a dash.

### Pipeline stage pagination

Pipeline board controls use `< current/total >`, with unknown totals shown as an ellipsis and no pager for empty results. Active stages and each Failed Candidates stage retain independent five-card pages, 25-record cursor blocks, eventual exact totals, loading/error states and retries. There is no section-wide Failed Candidates page. Standalone failures retain their recent period; embedded failures retain all-time group scope. Phone controls keep 44px touch targets. Standalone history-table pagination follows [Records fixed-size pages](#records-fixed-size-pages).


### Records fixed-size pages

Standalone Requisitions, Sourcing lifecycle history, Candidates, Pipeline table, Offers and Audit use filtered cursor pages sized to available desktop/tablet height (1–100 rows); phone cards use seven. Existing search scopes and permissions remain; candidate columns, filters and selection follow the registry contract below. Requisitions omits toolbar Status and selection Review actions; status data and existing authorized detail/editing flows remain. Existing URL sizes normalize to the measured size and paging resets when that size changes. Existing category checkbox selections combine as OR within a field and AND between fields; pages and counts share the same filtering, including bilingual aliases and displayed Offer values. Count failures are recoverable without erasing rows; empty continuation pages recover to a valid first page. Presentation and pager states are defined once in [Records controls](design/controls.md#records-tables-and-fixed-pagination). Pipeline boards remain five cards; Home/Workspace/Dashboard defaults remain unchanged.


## Candidate registry priority and visible date

The candidate_registry response requires non-null has_priority_requisition: boolean. True means a reader-authorized active application links through its group to a reader-authorized requisition with is_priority=true. Hidden relationships cannot affect it; masked/unmatched/closed-only qualifying profiles are false. The router computes this for returned page records only, with existing read helpers and RLS. No independent candidate priority flag/write action. Requisition receipts invalidate registry queries; application/group/offer mutation paths preserve authoritative refresh. Never infer from partial browser arrays.

Updated defaults to descending server updated_at keyset ordering, persisted as candDir=asc|desc. Direction changes reset paging and preserve other URL state. Masked rows display and sort by permitted created_at Saved date with privacy explanation. Hidden updates remain absent from payload, titles and ordering. No priority sorting/filter/editor. [Presentation](design/controls.md#records-tables-and-fixed-pagination), [SQL checks](../tests/db/candidate-registry-priority.sql).


## Candidate registry column filters and selection

Candidate scope (All/Talent pool/Active applications/History) remains above search independently of advanced filters. Columns are selection, Priority, Candidate, Contact, Site, Created by, Source, Interests, Active applications and Updated; split the former combined fields. Only existing Updated sorting is exposed. Records advanced filters use a left sidebar beside tables and a left slide-over on phones. Fields are drafts until Apply; closing discards drafts. Clear immediately removes advanced filters without changing search, scope or sorting. The Requisition Doc ID filter remains; its separate sidebar sort control is removed, while saved sort URLs remain compatible.

The candidate_registry p_filters allowlist adds candidateText/contactText/candidateSite/creatorText/sourceText/interestsText (literal case-insensitive substrings), activeMin/activeMax (optional whole bounds 0..2147483647), updatedFrom/updatedTo (inclusive valid UTC date bounds), and candidateIds (at most 100 nonempty string IDs). Different predicates combine with AND before count and cursor selection. Invalid ranges show local feedback without sending invalid requests. Every accepted criterion joins page/count identity; changes reset paging/selection. Existing RPC signatures, limit compatibility and priority projection remain intact.

Masked Candidate matches permitted ID only; Creator, Interests and Saved date remain filterable. Nonempty Contact/Site/Source/count fields exclude unavailable masked values. Existing header Site semantics remain distinct. Private timestamps never enter filtering/order/display/export. See [priority/date rules](#candidate-registry-priority-and-visible-date).

Selection persists across pages and clears on query/sort/access changes. Header selection captures all authorized matches using the [shared selection contract](#records-captured-selection). Candidate Export selected needs read access only and revalidates selected IDs in batches of 100 with current header restrictions and fresh authorized projections; no complete-list load. Export an Excel workbook with separate Candidates, Applications, Process history, Offers and Reference checks sheets. Include authorized application and stage history, corrections, rejection reasons, reference-check summaries, and offer/start outcomes; masked candidates have private fields blank and no history reads. Fully paginate and verify counts, omit inaccessible records and report the exported count. Cancel in-flight export on query/access change or unmount; failed export retains selection for retry. [UI](../tests/e2e/records-divider-filters.spec.ts), [SQL](../tests/db/candidate-registry-column-filters.sql), [unit](../tests/unit/candidate-registry-records.test.cjs).


## Records captured selection

Requisitions and Candidates header checkboxes capture all authorized records matching the current search, column/header filters and candidate scope across pages. Capture freezes criteria, resolves IDs through stable ID-sorted pages of at most 100 and leaves the table at its current adaptive page size. Fresh exact counts before/after traversal, unique IDs and advancing cursors verify completeness. Retry one clean traversal if counts change; fail with retry feedback if instability persists. This is bounded client-side capture, not a transactional database snapshot.

Selection is committed only after complete retrieval. Progress is localized and cancellable; prior selection survives cancel/failure. Search/filter/sort/access changes abort and clear it. Header capture is disabled while criteria are unsettled, rows load, counts are unknown/failed, or results are empty. Successful capture refreshes the displayed exact count. Later matches stay unselected; users may individually deselect captured IDs or clear all across pages. Newly selected visible rows alone receive feedback.

Candidate export revalidates candidateIds in batches and follows the [candidate workbook contract](#candidate-registry-column-filters-and-selection). Requisition export uses fresh docIds batches of at most 100, rechecking authorization and current header restrictions. Preserve existing CSV fields; omit unavailable records and report Exported N of M selected. No Review action or bulk write is added. The optional Requisition docIds JSON filter is an array of up to 100 nonempty string IDs and applies to normal list and optimized count paths. Existing callers, limits and RLS remain unchanged. [Capture/export owner](../src/lib/records-selection.ts), [SQL checks](../tests/db/requisition-selected-ids.sql), [unit checks](../tests/unit/records-selection.test.cjs).

## Candidate contact lookup

Authenticated users see a compact Candidate lookup search card by default on every recruitment page, without initial autofocus. Its illustration/heading header, full-width automatic search field and lower active-filter row follow the [lookup design contract](design/candidate-lookup.md). Close leaves a labeled launcher; dismissal and search state survive internal navigation. Search runs after a 300ms pause on valid input, or immediately on Enter, and accepts 4–10 consecutive normalized phone digits from any position or a full email; +66/leading-zero phones and trimmed case-normalized emails are equivalent. Results contain only otherwise-authorized profile/contact data and application summaries. An off-by-default Active only switch sits in a separate row below the search field. It requires at least one authorized application with state `active`, matching the registry, and shows only active application summaries while enabled. Changing it clears results and refreshes a valid search after the same debounce. Clearing/closing cancels pending automatic search; incomplete input and IME composition do not query. Request failures require Retry/Enter or an input/filter change rather than looping. Duplicate profiles and long application lists have independent cursor paging, with the active filter applied before both page limits. Unauthorized and nonexistent contacts share the same empty result. View profile/application opens the existing drawer. The panel stays in memory across internal navigation and clears on auth/scope changes or recruitment mutations; contacts never enter URLs, browser storage or diagnostics. [Design](design/candidate-lookup.md), [lookup SQL](../supabase/schemas/67_candidate_contact_lookup.sql), [browser checks](../tests/e2e/candidate-lookup.spec.ts).

## Confidential recruitment

Only System Admin and Admin Recruiter may create secret requisitions. Existing rows default to ordinary; an ordinary requisition cannot become secret. An explicit, concurrency-checked reveal makes a secret requisition ordinary permanently and includes its historical reporting footprint immediately. Operational admin lists/details/exports may include secret records, with a Secret badge; Home lists/calendar/counts, dashboards, filters, summaries, drilldowns and reporting exports exclude them for every role. Admin notification-bell reminders remain allowed only when the eligible recipient is an admin.

Secrecy is stored independently on groups. Mixed ordinary/secret requisition links are rejected atomically. An admin may adopt an unlinked ordinary group into a secret requisition after reviewing the access/history impact. Existing cross-group application history that would violate classification boundaries blocks adoption; use a separate group/application. Application transfers between classifications are rejected. Secret groups retain their classification after the last unlink. The admin Unlinked groups window in Sourcing supports linking and explicit reveal of an unlinked secret group. Revealing a linked requisition is blocked if another secret requisition would leave a mixed group; otherwise its eligible linked groups reveal in the same transaction.

Non-admins cannot read secret requisitions, groups, applications, offers or application-specific history through tables, RPCs, guessed IDs, search, lookups, action receipts, downloads, notifications or audit payloads. A shared candidate's otherwise-authorized ordinary journeys remain visible. Shared profile fields retain their existing permissions. Audit confidentiality metadata protects secret history, including unlink/delete records. Server authorization and report membership are separate: privileged operational access never adds secret rows to report populations. Classification/link changes clear local list/detail/report/lookup caches and refresh notifications.

Owners: [membership predicates/views](../supabase/schemas/29_confidentiality_primitives.sql), [transitions/APIs](../supabase/schemas/68_confidential_requisitions.sql), existing authorization helpers and named report nodes. [Verification and limits](work-items/confidential-recruitment/implementation.md).
