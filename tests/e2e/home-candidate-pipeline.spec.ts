import { expect, test } from "@playwright/test";
import { expectWorkspaceReady, installMockSupabase } from "./support/mock-supabase";

async function chooseCommandOption(page: import("@playwright/test").Page, label: string, option: string) {
  await page.getByLabel(label).click();
  await page.getByRole("listbox", { name: label }).getByRole("option", { name: option, exact: true }).click();
}

test("Home consumes scoped summary metrics and a bounded date-range calendar response", async ({ page }) => {
  const mock = await installMockSupabase(page, { role: "admin_recruiter" });
  await page.goto("/home");
  await expectWorkspaceReady(page);
  await expect(page.getByRole("heading", { name: "Recruitment Calendar" })).toBeVisible();
  await expect.poll(() => mock.rpcCalls.some(call => call.endpoint === "app_home_core_summary_v1")).toBe(true);
  await expect.poll(() => mock.rpcCalls.some(call => call.endpoint === "app_recruitment_list_v1" && call.payload.p_entity === "requisitions")).toBe(true);
  expect(mock.restReads.filter(read => ["requisitions","candidates","candidate_applications","recruitment_logs","offers","position_groups","document_groups"].includes(read.table))).toEqual([]);
  await expect.poll(() => mock.rpcCalls.some(call => call.endpoint === "app_recruitment_calendar_v1")).toBe(true);
  const summary = mock.rpcCalls.find(call => call.endpoint === "app_home_core_summary_v1")!;
  expect(summary.payload.p_scope).toEqual({ headerSite: "", headerPic: "", priorityOnly: false });
  const calendarCalls = mock.rpcCalls.filter(call => call.endpoint === "app_recruitment_calendar_v1");
  const calendar = calendarCalls.find(call => call.payload.p_start !== call.payload.p_end)!;
  const start = Date.parse(`${calendar.payload.p_start}T00:00:00Z`);
  const end = Date.parse(`${calendar.payload.p_end}T00:00:00Z`);
  expect(Number.isFinite(start) && Number.isFinite(end)).toBe(true);
  expect(end).toBeGreaterThanOrEqual(start);
  expect((end - start) / 86_400_000).toBeLessThanOrEqual(61);
  expect(calendar.payload.p_scope).toEqual({ headerSite: "", headerPic: "", priorityOnly: false });
  await expect(page.locator('[data-home-core-ready="true"]')).toBeVisible();
  expect(mock.rpcCalls.filter(call => call.endpoint === "app_recruitment_calendar_v1" && call.payload.p_start === call.payload.p_end)).toHaveLength(0);
});

test("Urgent count starts without waiting for the banner", async ({ page }) => {
  const mock = await installMockSupabase(page, { role: "admin_recruiter", homeBannerSummaryDelayMs: 8000 });
  let bannerFinished = false;
  page.on("response", response => { if (response.url().includes("app_home_banner_summary_v1")) bannerFinished = true; });
  await page.goto("/home");
  await expect.poll(() => mock.rpcCalls.some(call => call.endpoint === "app_home_work_queue_v1"), { timeout: 6000 }).toBe(true);
  expect(bannerFinished).toBe(false);
});

test("Today events recover independently when the month request fails", async ({ page }) => {
  const mock = await installMockSupabase(page, { role: "admin_recruiter" });
  await page.route("**/rest/v1/rpc/app_recruitment_calendar_v1", async route => {
    const body = route.request().postDataJSON();
    if (body.p_start !== body.p_end) await route.fulfill({ status: 500, contentType: "application/json", body: JSON.stringify({ message: "Month unavailable" }) });
    else await route.fallback();
  });
  await page.goto("/home");
  await expect.poll(() => mock.rpcCalls.some(call => call.endpoint === "app_recruitment_calendar_v1" && call.payload.p_start === call.payload.p_end)).toBe(true);
});

test("Home sourcing and quality use the requested Thai copy", async ({ page }) => {
  const mock = await installMockSupabase(page, { role: "admin_recruiter" });
  const recorded = mock.data.sourcing_weekly_updates.find((row) => row.group_id === "GRP-ENG" && row.week_start === "2026-07-06");
  if (!recorded) throw new Error("Missing recorded sourcing fixture");
  recorded.week_start = "2026-07-04";
  await page.goto("/home?lang=th&sourcingWeek=2026-07-06");
  await expect(page.getByRole("tab").first()).toBeVisible();
  const welcome = page.getByRole("dialog", { name: "ยินดีต้อนรับกลับ" });
  await expect(welcome).toBeVisible();
  await welcome.getByRole("button", { name: "ปิด" }).click();
  await page.getByRole("tab").nth(2).click();
  await expect(page.getByRole("tabpanel")).toContainText("ต้องอัปเดตข้อมูล");
  await expect(page.getByRole("tabpanel")).toContainText("บันทึกข้อมูลแล้ว");
  await page.route("**/rest/v1/rpc/app_home_quality_page_v1", route => route.fulfill({ json: {
    totalCount: 1, hasMore: false, nextCursor: null,
    items: [{ id: "O-123", cursorId: "start-123", entity: "offer", entityId: "123", severity: "warning", title: "New hire confirmation due", detail: "Confirm whether the candidate started work on the first working date.", workspaceCode: "startConfirmationDue", workspaceParams: { candidateId: "C-123" } }]
  } }));
  await page.getByRole("tab").nth(3).click();
  const quality = page.getByRole("tabpanel").locator("[data-home-quality-row]").first();
  await expect(quality).toBeVisible();
  await expect(quality.getByText("ต้องยืนยันการเริ่มงานของข้อเสนอ 123", { exact: true })).toBeVisible();
  await expect(quality.getByText("ถึงวันเริ่มงานของ C-123 แล้ว แต่ยังไม่มีการยืนยันว่าเริ่มงาน", { exact: true })).toBeVisible();
});

test("New Hire Confirmation uses compact accessible phone attendance icons", async ({ page }) => {
  await installMockSupabase(page, { role: "admin_recruiter" });
  await page.setViewportSize({ width: 360, height: 800 });
  await page.goto("/home");
  await expectWorkspaceReady(page);
  const welcome = page.getByRole("dialog", { name: "Welcome back" });
  if (await welcome.isVisible()) await welcome.getByRole("button", { name: "Close" }).last().click();
  await page.getByRole("button", { name: "Close lookup" }).click();
  await page.getByRole("tab", { name: "New Hire Confirmation" }).click();
  const confirm = page.getByRole("tabpanel").getByRole("button", { name: "Accept: Started work" });
  await expect(confirm).toBeVisible();
  expect((await confirm.boundingBox())?.height ?? 0).toBeGreaterThanOrEqual(44);
  await confirm.evaluate(button => button.scrollIntoView({ block: "center" }));
  await confirm.click();
  await expect(page.getByRole("dialog", { name: "New Hire Confirmation" })).toBeVisible();
});

test("Candidate Pipeline count, sorting, and six-column layout work across widths and languages", async ({ page }) => {
  const mock = await installMockSupabase(page, { role: "admin_recruiter" });
  const lineOutcome = mock.data.recruitment_logs.find((log) => log.candidate_id === "C-LINE" && log.result === 1);
  if (!lineOutcome) throw new Error("Expected line interview history fixture.");
  lineOutcome.outcome_date = "2026-07-23";
  await page.goto("/home");
  await expectWorkspaceReady(page);
  const welcome = page.getByRole("dialog", { name: "Welcome back" });
  if (await welcome.isVisible()) await welcome.getByRole("button", { name: "Close" }).last().click();
  await page.getByRole("tab", { name: "Candidate Pipeline" }).click();
  const panel = page.getByRole("tabpanel");
  const rows = panel.locator("[data-home-candidate-row]");
  await expect(rows.first()).toBeVisible();
  await expect(panel.locator("[data-home-candidate-count]")).toHaveText("9 active candidates");
  await expect(panel.getByRole("navigation", { name: "Record pagination" })).toHaveAttribute("aria-busy", "false");
  const header = panel.locator("[data-home-record-header]");
  for (const label of ["Candidate", "Stage", "Site / owner", "Last Touch", "Pending remark", "Progress"]) await expect(header).toContainText(label);
  const sort = panel.getByLabel("Sort candidate pipeline");
  await expect(sort).toContainText("Oldest touch first");
  await expect(rows.first()).toContainText("Avery Aging");
  const idsInOrder = () => rows.evaluateAll((items) => items.map((item) => item.getAttribute("data-candidate-id")));
  let orderedIds = await idsInOrder();
  expect(orderedIds.indexOf("C-HR")).toBeGreaterThan(orderedIds.indexOf("C-PHONE"), "null touch dates stay after recorded dates");
  await chooseCommandOption(page, "Sort candidate pipeline", "Newest touch first");
  await expect(rows.first()).toContainText("Liam Line");
  orderedIds = await idsInOrder();
  expect(orderedIds.indexOf("C-HR")).toBeGreaterThan(orderedIds.indexOf("C-PHONE"), "null touch dates stay last regardless of sort direction");
  await chooseCommandOption(page, "Sort candidate pipeline", "Candidate A–Z");
  await expect(rows.first()).toContainText("Avery Aging");
  await expect(rows.first()).not.toContainText("current");
  await chooseCommandOption(page, "Sort candidate pipeline", "Progression: furthest first");
  await expect(sort).toContainText("Progression: furthest first");
  const progressIcons = rows.first().locator("[data-stage-icon]");
  await expect(progressIcons.first()).toBeVisible();
  await expect(progressIcons.first()).not.toHaveClass(/rounded-full|bg-primary|ring-2/);
  await expect(rows.first().locator("[data-stage-connector]")).toHaveCount(0);
  for (const width of [360, 390, 768, 1024, 1440]) {
    await page.setViewportSize({ width, height: 900 });
    expect(await page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth)).toBe(true);
    const viewport = panel.locator("[data-home-candidate-scroll]");
    const rowList = panel.locator("[data-home-record-list]");
    if (width >= 768) {
      await expect(header).toBeVisible();
      await expect(header).toHaveCSS("position", "sticky");
      expect(await viewport.evaluate((element) => getComputedStyle(element).overflowY)).toBe("auto");
      expect(await rowList.evaluate((element) => getComputedStyle(element).overflowY)).toBe("visible");
      if (width <= 1024) expect(await viewport.evaluate((element) => element.scrollWidth > element.clientWidth)).toBe(true);
      if (width === 768) {
        await viewport.evaluate((element) => { element.scrollLeft = 120; });
        expect(await viewport.evaluate((element) => element.scrollLeft)).toBeGreaterThan(0);
        await expect(header).toBeVisible();
      }
    } else {
      await expect(header).toBeHidden();
      expect(await viewport.evaluate((element) => getComputedStyle(element).overflowY)).toBe("visible");
      expect((await rows.first().getByRole("button", { name: /Open candidate:/ }).boundingBox())?.height ?? 0).toBeGreaterThanOrEqual(44);
    }
  }
  await page.goto("/home?lang=th");
  await expect(page.getByRole("button", { name: "รีเฟรช" })).toBeVisible();
  const thaiWelcome = page.getByRole("dialog", { name: /Welcome back|ยินดีต้อนรับ/ });
  if (await thaiWelcome.isVisible()) await thaiWelcome.getByRole("button", { name: /Close|ปิด/ }).last().click();
  await page.getByRole("tab", { name: /Pipeline ผู้สมัคร/ }).click();
  await expect(page.getByRole("tabpanel").locator("[data-home-candidate-count]")).toContainText("ผู้สมัครที่กำลังดำเนินการ");
  await expect(page.getByRole("tabpanel").locator("[data-home-record-header]")).toContainText("หมายเหตุที่รอดำเนินการ");
  for (const width of [360, 390, 768, 1024, 1440]) {
    await page.setViewportSize({ width, height: 900 });
    expect(await page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth)).toBe(true);
  }
});

test("Candidate Pipeline paginates a crowded list with Candidate Lookup open", async ({ page }) => {
  const mock = await installMockSupabase(page, { role: "admin_recruiter" });
  const seed = mock.data.candidates.find((candidate) => candidate.candidate_id === "C-LINE");
  const seedLogs = mock.data.recruitment_logs.filter((log) => log.candidate_id === "C-LINE");
  if (!seed || seedLogs.length === 0) throw new Error("Missing Candidate Pipeline fixtures");
  for (let index = 0; index < 20; index += 1) {
    const candidateId = `C-MORE-${index}`;
    mock.data.candidates.push({ ...seed, candidate_id: candidateId, name: `More Candidate ${index}`, phone_no: `089${String(index).padStart(7, "0")}` });
    const app = mock.data.candidate_applications!.find(row => row.candidate_id === seed.candidate_id)!;
    const applicationId = "more-app-" + index;
    mock.data.candidate_applications!.push({ ...app, candidate_id: candidateId, application_id: applicationId });
    seedLogs.forEach((log, logIndex) => mock.data.recruitment_logs.push({ ...log, candidate_id: candidateId, application_id: applicationId, log_id: 1000 + index * 10 + logIndex, stage_instance_id: `00000000-0000-4000-8000-${String(1000 + index * 10 + logIndex).padStart(12, "0")}` }));
  }
  await page.setViewportSize({ width: 768, height: 800 });
  await page.goto("/home");
  await expectWorkspaceReady(page);
  const welcome = page.getByRole("dialog", { name: "Welcome back" });
  if (await welcome.isVisible()) await welcome.getByRole("button", { name: "Close" }).last().click();
  await page.getByRole("tab", { name: "Candidate Pipeline" }).click();
  const panel = page.getByRole("tabpanel");
  const viewport = panel.locator("[data-home-candidate-scroll]");
  const rows = panel.locator("[data-home-record-list]");
  const pager = panel.getByRole("navigation", { name: "Record pagination" });
  const lookup = page.getByRole("dialog", { name: "Candidate lookup" });
  await expect(pager).not.toHaveAttribute("data-record-page-size", "7");
  await expect(pager).toHaveAttribute("aria-busy", "false");
  await expect(pager).toContainText(/1\/[2-9]/);
  expect(await viewport.evaluate(element => element.scrollWidth > element.clientWidth)).toBe(true);
  expect(await rows.evaluate(element => getComputedStyle(element).overflowY)).toBe("visible");
  await viewport.evaluate(element => { element.scrollLeft = 120; });
  expect(await viewport.evaluate(element => element.scrollLeft)).toBeGreaterThan(0);
  await expect(panel.locator("[data-home-record-header]")).toBeVisible();
  await expect(lookup).toBeVisible();
  await page.evaluate(() => window.scrollTo(0, document.documentElement.scrollHeight));
  await pager.getByRole("button", { name: "Next page" }).click();
  await expect(pager).toContainText(/2\/[2-9]/);
  await page.setViewportSize({ width: 390, height: 844 });
  await expect(pager).toHaveAttribute("data-record-page-size", "7");
  await expect(pager).toContainText(/1\/[2-9]/);
  await expect(rows.locator("[data-home-candidate-row]")).toHaveCount(7);
  await expect(lookup).toBeVisible();
  await page.evaluate(() => window.scrollTo(0, document.documentElement.scrollHeight));
  await pager.getByRole("button", { name: "Next page" }).click();
  await expect(pager).toContainText(/2\/[2-9]/);
  await pager.getByRole("button", { name: "Previous page" }).press("Enter");
  await expect(pager).toContainText(/1\/[2-9]/);
});

test("Candidate Pipeline shows recorded touch, fallback, and current pending remark", async ({ page }) => {
  const mock = await installMockSupabase(page, { role: "admin_recruiter" });
  const phone = mock.data.recruitment_logs.find((log) => log.candidate_id === "C-PHONE" && log.result === null);
  const lineOutcome = mock.data.recruitment_logs.find((log) => log.candidate_id === "C-LINE" && log.result === 1);
  const testCandidate = mock.data.candidates.find((candidate) => candidate.candidate_id === "C-TEST");
  const testPending = mock.data.recruitment_logs.find((log) => log.candidate_id === "C-TEST" && log.result === null);
  const hrCandidate = mock.data.candidates.find((candidate) => candidate.candidate_id === "C-HR");
  if (!phone || !lineOutcome || !testCandidate || !testPending || !hrCandidate) throw new Error("Expected pipeline fixtures.");
  phone.remark = "A long pending note about contacting the candidate after the next interview appointment";
  phone.estimated_action_date = "2026-08-20";
  lineOutcome.outcome_date = "2026-07-23";
  mock.data.recruitment_logs = mock.data.recruitment_logs.filter((log) => log.candidate_id !== "C-TEST" || log.result === null);
  testPending.log_date = "2026-08-01";
  testCandidate.first_contact_date = "2026-06-23";
  mock.data.recruitment_logs = mock.data.recruitment_logs.filter((log) => log.candidate_id !== "C-HR" || log.result === null);
  const hrPending = mock.data.recruitment_logs.find((log) => log.candidate_id === "C-HR");
  if (!hrPending) throw new Error("Expected HR pending fixture.");
  hrPending.log_date = "2026-11-15";
  hrCandidate.first_contact_date = null;
  await page.setViewportSize({ width: 768, height: 900 });
  await page.goto("/home");
  await expectWorkspaceReady(page);
  const welcome = page.getByRole("dialog", { name: "Welcome back" });
  if (await welcome.isVisible()) await welcome.getByRole("button", { name: "Close" }).last().click();
  await page.getByRole("tab", { name: "Candidate Pipeline" }).click();
  const panel = page.getByRole("tabpanel");
  const row = (id: string) => panel.locator(`[data-home-candidate-row][data-candidate-id="${id}"]`);
  await expect(row("C-PHONE")).toContainText("09/07/2026");
  await expect(row("C-LINE")).toContainText("23/07/2026");
  await expect(row("C-LINE")).toContainText("1d ago");
  await expect(row("C-TEST")).toContainText("23/06/2026");
  await expect(row("C-HR")).toContainText("—");
  await chooseCommandOption(page, "Sort candidate pipeline", "Newest touch first");
  await expect(panel.locator("[data-home-candidate-row]").last()).toHaveAttribute("data-candidate-id", "C-HR");
  await chooseCommandOption(page, "Sort candidate pipeline", "Oldest touch first");
  await expect(panel.locator("[data-home-candidate-row]").last()).toHaveAttribute("data-candidate-id", "C-HR");
  const remark = row("C-PHONE").getByText(phone.remark, { exact: true });
  await expect(remark).toHaveAttribute("title", phone.remark);
  await expect(remark).toHaveCSS("text-overflow", "ellipsis");
  await remark.focus();
  await expect(remark).toBeFocused();
  await expect(remark).toHaveAttribute("aria-label", phone.remark);
  await expect(row("C-PHONE-PASS")).toContainText("—");
  await expect(row("C-PHONE-PASS")).not.toContainText("QA Phone Screen");
});

test("Candidate Pipeline keeps its count, sort, and empty state when no candidate is active", async ({ page }) => {
  const mock = await installMockSupabase(page, { role: "admin_recruiter" });
  mock.data.recruitment_logs = [];
  await page.goto("/home");
  await expectWorkspaceReady(page);
  const welcome = page.getByRole("dialog", { name: "Welcome back" });
  if (await welcome.isVisible()) await welcome.getByRole("button", { name: "Close" }).last().click();
  await page.getByRole("tab", { name: "Candidate Pipeline" }).click();
  const panel = page.getByRole("tabpanel");
  await expect(panel.locator("[data-home-candidate-count]")).toHaveText("0 active candidates");
  await expect(panel.getByText("No active candidates in pipeline.")).toBeVisible();
  await chooseCommandOption(page, "Sort candidate pipeline", "Candidate A–Z");
  await expect(panel.locator("[data-home-candidate-row]")).toHaveCount(0);
  await page.setViewportSize({ width: 360, height: 800 });
  expect(await page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth)).toBe(true);
});
