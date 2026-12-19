import { expect, test } from "@playwright/test";
import { expectWorkspaceReady, installMockSupabase } from "./support/mock-supabase";

async function openPatMenu(page: Parameters<typeof installMockSupabase>[0]) {
  await page.getByRole("button", { name: "Candidate actions for Pat Phone" }).click();
  return page.getByRole("menu", { name: "Candidate actions for Pat Phone" });
}

test("pending-stage menu is keyboard reachable and keeps paired-status actions before forward moves", async ({ page }) => {
  await installMockSupabase(page, { role: "admin_recruiter" });
  await page.goto("/pipeline");
  await expectWorkspaceReady(page);

  const actions = page.getByRole("button", { name: "Candidate actions for Pat Phone" });
  await actions.focus();
  await page.keyboard.press("Enter");
  const menu = page.getByRole("menu", { name: "Candidate actions for Pat Phone" });
  await expect(menu).toBeVisible();
  const firstActions = await menu.getByRole("menuitem").evaluateAll((items) => items.slice(0, 4).map((item) => item.textContent?.trim()));
  expect(firstActions).toEqual(["Pass stage", "Fail stage", "Line Interview", "Test"]);
  await expect(menu.getByRole("menuitem", { name: "Edit pending details" })).toBeVisible();
  await page.keyboard.press("Escape");
  await expect(actions).toBeFocused();
});

test("edit pending details preloads its exact values and calls the v2 pending RPC", async ({ page }) => {
  const mock = await installMockSupabase(page, { role: "admin_recruiter" });
  await page.goto("/pipeline");
  await expectWorkspaceReady(page);

  const menu = await openPatMenu(page);
  await menu.getByRole("menuitem", { name: "Edit pending details" }).click();
  const dialog = page.getByRole("dialog", { name: /Edit pending/i });
  await expect(dialog).toBeVisible();
  await expect(dialog.locator('input[name="opened_date"]')).toHaveValue("2026-07-09");
  await expect(dialog.locator('input[name="estimated_action_date"]')).toHaveValue("2026-07-25");
  await expect(dialog.locator('input[name="interviewer"]')).toHaveValue("QA Interviewer");
  await expect(dialog.locator('textarea[name="remark"]')).toHaveValue("QA Phone Screen");
  await dialog.getByRole("button", { name: "Estimated action date" }).click();
  await dialog.getByRole("button", { name: "Clear" }).click();
  await dialog.locator('textarea[name="remark"]').fill("Recruiter corrected pending note");
  await dialog.getByRole("button", { name: "Review changes" }).click();
  await page.getByRole("button", { name: "Save changes" }).click();

  await expect.poll(() => mock.rpcCalls.at(-1)?.endpoint).toBe("app_update_pipeline_pending_v2");
  expect(mock.rpcCalls.at(-1)?.payload).toMatchObject({
    candidate_id: "C-PHONE",
    stage_instance_id: "00000000-0000-4000-8000-000000000001",
    pending: { opened_date: "2026-07-09", estimated_action_date: null, interviewer: "QA Interviewer", remark: "Recruiter corrected pending note" }
  });
  expect(mock.data.recruitment_logs.find((row) => row.log_id === 1)?.estimated_action_date).toBeNull();
  expect(mock.data.recruitment_logs.find((row) => row.log_id === 1)?.result).toBeNull();
});

test("Pass stage preserves Pending details and sends only editable Outcome plus next Pending data", async ({ page }) => {
  const mock = await installMockSupabase(page, { role: "admin_recruiter" });
  await page.goto("/pipeline");
  await expectWorkspaceReady(page);

  const menu = await openPatMenu(page);
  await menu.getByRole("menuitem").filter({ hasText: "Pass stage" }).click();
  const dialog = page.getByRole("dialog", { name: /Pass .*stage|Complete Stage/i });
  await expect(dialog).toBeVisible();
  await expect(dialog.locator('input[type="date"][name="pending_opened_date"]')).toHaveCount(0);
  await expect(dialog.locator('input[name="pending_interviewer"]:not([type="hidden"])')).toHaveCount(0);
  await expect(dialog.locator('textarea[name="pending_remark"]')).toHaveCount(0);
  await expect(dialog.locator('input[name="outcome_date"]')).toHaveValue("2026-07-24");
  await expect(dialog.locator('input[name="outcome_interviewer"]')).toHaveValue("QA Interviewer");
  await expect(dialog.locator('input[name="next_opened_date"]')).toHaveCount(0);
  await expect(dialog.getByText(/Next pending date: 2026-07-24/)).toBeVisible();
  await dialog.getByRole("button", { name: "Outcome date" }).click();
  await dialog.getByRole("button", { name: "23/07/2026" }).click();
  await expect(dialog.getByText(/Next pending date: 2026-07-23/)).toBeVisible();
  await dialog.getByRole("button", { name: "Estimated action date" }).click();
  await dialog.getByRole("button", { name: "26/07/2026" }).click();
  await dialog.locator('textarea[name="outcome_remark"]').fill("Strong phone screen");
  await dialog.getByRole("button", { name: "Review changes" }).click();
  await page.getByRole("button", { name: "Save changes" }).click();

  await expect.poll(() => mock.rpcCalls.some((call) => call.endpoint === "app_complete_pipeline_stage_v2" && Object.keys(call.payload).length > 0)).toBe(true);
  await expect(page.getByRole("dialog", { name: "Offer stage passed" })).toHaveCount(0);
  const completion = mock.rpcCalls.findLast((call) => call.endpoint === "app_complete_pipeline_stage_v2" && Object.keys(call.payload).length > 0);
  expect(completion?.payload).toMatchObject({
    candidate_id: "C-PHONE",
    stage_instance_id: "00000000-0000-4000-8000-000000000001",
    pending: { opened_date: "2026-07-09", estimated_action_date: "2026-07-25", interviewer: "QA Interviewer", remark: "QA Phone Screen" },
    outcome: { result: "pass", date: "2026-07-23", interviewer: "QA Interviewer", remark: "Strong phone screen" },
    next_pending: { stage: "HR Interview", round: 1, estimated_action_date: "2026-07-26" }
  });
  expect(completion?.payload.next_pending).not.toHaveProperty("opened_date");
  const stages = mock.data.recruitment_logs.filter((row) => row.candidate_id === "C-PHONE" && row.superseded_at === null);
  expect(stages.find((row) => row.log_id === 1)?.result).toBe(1);
  expect(stages.filter((row) => row.result === null)).toHaveLength(1);
  expect(stages.find((row) => row.result === null)?.log_date).toBe("2026-07-23");
});

test("system admin can edit Pending details outside Site and PIC scope", async ({ page }) => {
  const mock = await installMockSupabase(page, { role: "system_admin" });
  await page.goto("/pipeline");
  await expectWorkspaceReady(page);

  const menu = await openPatMenu(page);
  await menu.getByRole("menuitem", { name: "Edit pending details" }).click();
  const dialog = page.getByRole("dialog", { name: /Edit pending/i });
  await dialog.locator('textarea[name="remark"]').fill("System Admin correction");
  await dialog.getByRole("button", { name: "Review changes" }).click();
  await page.getByRole("button", { name: "Save changes" }).click();

  await expect.poll(() => mock.rpcCalls.at(-1)?.endpoint).toBe("app_update_pipeline_pending_v2");
  expect(mock.rpcCalls.at(-1)?.payload).toMatchObject({
    candidate_id: "C-PHONE",
    pending: { remark: "System Admin correction" }
  });
});

test("Fail stage is atomic and never sends or creates next pending data", async ({ page }) => {
  const mock = await installMockSupabase(page, { role: "admin_recruiter" });
  await page.goto("/pipeline");
  await expectWorkspaceReady(page);

  const menu = await openPatMenu(page);
  await menu.getByRole("menuitem").filter({ hasText: "Fail stage" }).click();
  const dialog = page.getByRole("dialog", { name: /Fail .*stage|Complete Stage/i });
  await expect(dialog).toBeVisible();
  await expect(dialog.getByText("Pending details", { exact: true })).toHaveCount(0);
  await expect(dialog.locator('input[name="pending_opened_date"]')).toHaveAttribute("type", "hidden");
  await expect(dialog.locator('input[name="pending_estimated_action_date"]')).toHaveValue("2026-07-25");
  await expect(dialog.locator('input[name="pending_interviewer"]')).toHaveAttribute("type", "hidden");
  await expect(dialog.locator('textarea[name="pending_remark"]')).toHaveCount(0);
  await expect(dialog.locator('input[name="next_opened_date"]')).toHaveCount(0);
  await dialog.getByRole("button", { name: /Who ended the process/ }).click();
  await dialog.getByRole("option", { name: "Company declined to proceed", exact: true }).click();
  await dialog.getByRole("button", { name: /^Main reason/ }).click();
  await dialog.getByRole("option", { name: "Skills and assessment results", exact: true }).click();
  await dialog.getByRole("button", { name: /^Detailed reason/ }).click();
  await dialog.getByRole("option", { name: "Interview result did not meet criteria", exact: true }).click();
  await dialog.getByRole("button", { name: "Review changes" }).click();
  await expect(page.getByRole("dialog", { name: "Confirm Save" })).toContainText("Interview result did not meet criteria");
  await page.getByRole("button", { name: "Save changes" }).click();

  await expect.poll(() => mock.rpcCalls.at(-1)?.endpoint).toBe("app_complete_pipeline_stage_v2");
  expect(mock.rpcCalls.at(-1)?.payload).toMatchObject({
    candidate_id: "C-PHONE",
    pending: { opened_date: "2026-07-09", estimated_action_date: "2026-07-25", interviewer: "QA Interviewer", remark: "QA Phone Screen" },
    outcome: { result: "fail", failure_actor: "company", failure_main_reason_id: "10000000-0000-4000-8000-000000000003", failure_detail_reason_id: "10000000-0000-4000-8000-000000000004" }
  });
  expect(mock.rpcCalls.at(-1)?.payload.next_pending).toBeNull();
  expect(mock.data.recruitment_logs.filter((row) => row.candidate_id === "C-PHONE")).toHaveLength(1);
  expect(mock.data.recruitment_logs.find((row) => row.candidate_id === "C-PHONE")?.failure_reason_snapshot?.detail_en).toBe("Interview result did not meet criteria");
});

test("Fail reason choices cascade and clear stale selections", async ({ page }) => {
  await installMockSupabase(page, { role: "admin_recruiter" });
  await page.goto("/pipeline");
  await expectWorkspaceReady(page);
  const menu = await openPatMenu(page);
  await menu.getByRole("menuitem").filter({ hasText: "Fail stage" }).click();
  const dialog = page.getByRole("dialog", { name: /Fail .*stage|Complete Stage/i });
  const actor = dialog.locator('select[name="failure_actor"]');
  const main = dialog.locator('select[name="failure_main_reason_id"]');
  const detail = dialog.locator('select[name="failure_detail_reason_id"]');
  await expect(main).toBeDisabled();
  await dialog.getByRole("button", { name: /Who ended the process/ }).click();
  await dialog.getByRole("option", { name: "Candidate declined / withdrew", exact: true }).click();
  await expect(main).toContainText("Compensation and benefits");
  await dialog.getByRole("button", { name: /^Main reason/ }).click();
  await dialog.getByRole("option", { name: "Compensation and benefits", exact: true }).click();
  await dialog.getByRole("button", { name: /^Detailed reason/ }).click();
  await dialog.getByRole("option", { name: "Salary below expectations", exact: true }).click();
  await dialog.getByRole("button", { name: /Who ended the process/ }).click();
  await dialog.getByRole("option", { name: "Company declined to proceed", exact: true }).click();
  await expect(main).toHaveValue("");
  await expect(detail).toHaveValue("");
  await expect(main).toContainText("Skills and assessment results");
  await expect(detail).toBeDisabled();
});

test("Test has a separate next-round action while Pass stage exits to Reference Check", async ({ page }) => {
  const mock = await installMockSupabase(page, { role: "admin_recruiter" });
  await page.goto("/pipeline");
  await expectWorkspaceReady(page);

  await page.locator('[data-pipeline-stage="Test"]').scrollIntoViewIfNeeded();
  const actions = page.getByRole("button", { name: "Candidate actions for Tina Test" });
  await actions.click();
  const menu = page.getByRole("menu", { name: "Candidate actions for Tina Test" });
  await expect(menu.getByRole("menuitem").filter({ hasText: "Pass stage" })).toBeVisible();
  await expect(menu.getByRole("menuitem", { name: /Add another Test round/ })).toBeVisible();
  await menu.getByRole("menuitem", { name: /Add another Test round/ }).click();
  await page.getByRole("button", { name: "Review changes" }).click();
  await page.getByRole("button", { name: "Save changes" }).click();

  await expect.poll(() => mock.rpcCalls.at(-1)?.endpoint).toBe("app_complete_pipeline_stage_v2");
  expect(mock.rpcCalls.at(-1)?.payload).toMatchObject({
    candidate_id: "C-TEST",
    outcome: { result: "pass" },
    next_pending: { stage: "Test", round: 2 }
  });
});

test("passing Line Interview starts Test at round 1", async ({ page }) => {
  const mock = await installMockSupabase(page, { role: "admin_recruiter" });
  const lineInterview = mock.data.recruitment_logs.find((row) => row.candidate_id === "C-PHONE" && row.recruitment_process === "Phone Screen");
  if (!lineInterview) throw new Error("Pipeline fixture is missing the current stage.");
  lineInterview.recruitment_process = "Line Interview";
  await page.goto("/pipeline");
  await expectWorkspaceReady(page);

  const menu = await openPatMenu(page);
  await menu.getByRole("menuitem").filter({ hasText: "Pass stage" }).click();
  await page.getByRole("button", { name: "Review changes" }).click();
  await page.getByRole("button", { name: "Save changes" }).click();

  await expect.poll(() => mock.rpcCalls.at(-1)?.endpoint).toBe("app_complete_pipeline_stage_v2");
  expect(mock.rpcCalls.at(-1)?.payload.next_pending).toMatchObject({ stage: "Test", round: 1 });
});

test("forward menu jump opens confirmation without a write and submits paired pass records plus target pending", async ({ page }) => {
  const pageErrors: string[] = [];
  page.on("pageerror", (error) => pageErrors.push(error.message));
  const mock = await installMockSupabase(page, { role: "admin_recruiter" });
  await page.goto("/pipeline");
  await expectWorkspaceReady(page);

  const menu = await openPatMenu(page);
  const lineInterviewAction = menu.getByRole("menuitem", { name: /Line Interview/ });
  await lineInterviewAction.focus();
  await lineInterviewAction.press("Enter");
  expect(pageErrors).toEqual([]);
  const dialog = page.getByRole("dialog", { name: /Confirm Passed Stages|Move to Line Interview/i });
  await expect(dialog).toBeVisible();
  expect(mock.rpcCalls.filter((call) => call.endpoint === "app_pass_pipeline_jump_v2")).toHaveLength(0);
  await expect(dialog.getByText(/Phone Screening/).first()).toBeVisible();
  await expect(dialog.getByText(/HR Interview/).first()).toBeVisible();
  await dialog.getByRole("button", { name: "Review changes" }).click();
  await page.getByRole("button", { name: "Save changes" }).click();

  await expect.poll(() => mock.rpcCalls.at(-1)?.endpoint).toBe("app_pass_pipeline_jump_v2");
  expect(mock.rpcCalls.at(-1)?.payload).toMatchObject({
    candidate_id: "C-PHONE",
    current_stage_instance_id: "00000000-0000-4000-8000-000000000001",
    passed_stages: [
      { stage: "Phone Screen", round: 1, outcome: { result: "pass" } },
      { stage: "HR Interview", round: 1, outcome: { result: "pass" } }
    ],
    target_pending: { stage: "Line Interview", round: 1 }
  });
});

test("candidate detail separates current pending details from outcome history and stays read-only for viewers", async ({ page }) => {
  await installMockSupabase(page, { role: "viewer" });
  await page.goto("/pipeline");
  await expectWorkspaceReady(page);

  await page.getByRole("button", { name: /^Pat Phone/ }).click();
  const dialog = page.getByRole("dialog", { name: /C-PHONE/ });
  await expect(dialog.getByText("Current stage")).toBeVisible();
  await expect(dialog.getByText("Pending details")).toBeVisible();
  await expect(dialog.getByText("Estimated: 25/07/2026")).toBeVisible();
  await expect(dialog.getByText("Awaiting outcome")).toHaveCount(0);
  await expect(dialog.getByText("Resume Screening")).toBeVisible();
  await expect(page.getByRole("button", { name: "Candidate actions for Pat Phone" })).toHaveCount(0);
});

test("Line Interview has the same next-round action as Test", async ({ page }) => {
  const mock = await installMockSupabase(page, { role: "admin_recruiter" });
  const current = mock.data.recruitment_logs.find((row) => row.candidate_id === "C-PHONE" && row.recruitment_process === "Phone Screen");
  if (!current) throw new Error("Pipeline fixture is missing the current stage.");
  current.recruitment_process = "Line Interview";
  await page.goto("/pipeline");
  await expectWorkspaceReady(page);

  const menu = await openPatMenu(page);
  await menu.getByRole("menuitem", { name: /Add another Line Interview round/ }).click();
  await page.getByRole("button", { name: "Review changes" }).click();
  await page.getByRole("button", { name: "Save changes" }).click();
  await expect.poll(() => mock.rpcCalls.at(-1)?.endpoint).toBe("app_complete_pipeline_stage_v2");
  expect(mock.rpcCalls.at(-1)?.payload.next_pending).toMatchObject({ stage: "Line Interview", round: 2 });
});

test("candidate detail shows a completed stage's outcome remark, including legacy remark values", async ({ page }) => {
  const mock = await installMockSupabase(page, { role: "viewer" });
  const phoneScreen = mock.data.recruitment_logs.find((log) => log.log_id === 1);
  if (!phoneScreen) throw new Error("Expected the Phone Screen fixture.");
  phoneScreen.result = 0;
  phoneScreen.outcome_date = "2026-07-24";
  phoneScreen.outcome_remark = null;
  phoneScreen.remark = "Legacy phone-screen outcome detail";

  await page.goto("/pipeline");
  await expectWorkspaceReady(page);

  await page.getByRole("button", { name: /^Pat Phone/ }).click();
  const dialog = page.getByRole("dialog", { name: /C-PHONE/ });
  await expect(dialog.getByText("Completed stage history")).toBeVisible();
  await expect(dialog.getByText("Remark: Legacy phone-screen outcome detail")).toBeVisible();
});

test("candidate detail Edit opens the current stage editor for an authorized recruiter", async ({ page }) => {
  await installMockSupabase(page, { role: "admin_recruiter" });
  await page.goto("/pipeline");
  await expectWorkspaceReady(page);

  await page.getByRole("button", { name: /^Pat Phone/ }).click();
  const detail = page.getByRole("dialog", { name: /C-PHONE/ });
  await detail.getByRole("button", { name: "Edit", exact: true }).click();
  const stageDialog = page.getByRole("dialog", { name: "Edit current stage" });
  await expect(stageDialog).toBeVisible();
  await expect(stageDialog.getByText("25/07/2026", { exact: true })).toBeVisible();
});

test("an absent-bootstrap HR interview loads its authorized invitation template on editor open",async({page})=>{
  const mock=await installMockSupabase(page,{role:"admin_recruiter"});
  await page.goto("/pipeline");await expectWorkspaceReady(page);
  await page.getByRole("button",{name:/^Hana HR/}).click();
  const detail=page.getByRole("dialog",{name:/C-HR/});
  await detail.getByRole("button",{name:"Edit",exact:true}).click();
  const editor=page.getByRole("dialog",{name:"Edit current stage"});
  await editor.getByRole("button",{name:"Teams meeting"}).click();
  await expect.poll(()=>mock.restReads.some(read=>read.table==="interview_invitation_templates")).toBe(true);
  await editor.getByRole("button",{name:"Invitation template"}).click();
  await expect(page.getByRole("option",{name:/English Teams interview/})).toBeVisible();
  expect(mock.restReads.some(read=>read.table==="interview_invitation_templates")).toBe(true);
});

test("selected-journey rejection drafts load from the scoped history relation",async({page})=>{
  const mock=await installMockSupabase(page,{role:"admin_recruiter"});
  const failed=mock.data.recruitment_logs.find(log=>log.candidate_id==="C-FAILED"&&log.result===0)!;
  mock.data.rejection_letter_drafts.push({draft_id:"draft-scoped",candidate_id:"C-FAILED",failed_stage_instance_id:failed.stage_instance_id??"",template_id:"template-en",template_version:1,language:"en",recipient_email:"candidate@example.com",subject:"Result",body:"Dear candidate",status:"draft_created",shared_mailbox:null,outlook_draft_id:null,flow_run_id:null,response_metadata:null,failure_summary:null,retry_of_draft_id:null,created_by:mock.data.profile?.id??null,created_at:"2026-07-20T00:00:00.000Z",finalized_at:null});
  await page.goto("/candidates");await expectWorkspaceReady(page);
  await page.getByRole("searchbox").fill("C-FAILED");
  const row=page.getByRole("row").filter({hasText:"C-FAILED"});await expect(row).toBeVisible();
  await row.getByRole("button",{name:/Finn Failed/}).click();
  const detail=page.getByRole("dialog",{name:/C-FAILED/});
  await expect(detail.getByText("1 recorded",{exact:true})).toBeVisible();
  await detail.getByText("Rejection letters",{exact:true}).click();
  await expect(detail.getByText("candidate@example.com")).toBeVisible();
  expect(mock.restReads.some(read=>read.table==="rejection_letter_drafts"&&read.scopedCandidate==="C-FAILED")).toBe(true);
});

test("candidate detail Journey Update opens the in-place Pipeline action popup", async ({ page }) => {
  await installMockSupabase(page, { role: "admin_recruiter" });
  await page.goto("/pipeline");
  await expectWorkspaceReady(page);

  await page.getByRole("button", { name: /^Pat Phone/ }).click();
  const detail = page.getByRole("dialog", { name: /C-PHONE/ });
  const journey = detail.locator("section.candidate-detail-section").filter({ has: page.getByRole("heading", { name: "Candidate Pipeline Journey" }) });
  await expect(journey.getByRole("button")).toHaveCount(1);
  await journey.getByRole("button", { name: "Update stage", exact: true }).click();
  const actions = page.getByRole("dialog", { name: "Next action" });
  await expect(actions).toBeVisible();
  await expect(actions.getByRole("heading", { name: "Next action" })).toHaveCSS("font-family", /^(?:"?__)?Prompt/i);
  await expect(actions.getByRole("button", { name: "Pass stage" })).toHaveCSS("font-family", /^(?:"?__)?Prompt/i);
  expect((await actions.boundingBox())!.width).toBeLessThanOrEqual(512);
  const stagePicker = actions.getByRole("region", { name: "Jump to other stage" });
  const currentIcon = stagePicker.getByRole("img", { name: "Current stage · Phone Screen" });
  const laterIcon = stagePicker.getByRole("button", { name: "HR Interview" });
  await expect(currentIcon.locator("span").first()).toHaveCSS("background-color", "rgb(255, 212, 59)");
  await expect(laterIcon.locator(".bg-primary svg")).toBeVisible();
  await expect(stagePicker.getByRole("listitem")).toHaveCount(6);
  await expect(currentIcon).toContainText("Phone Screening");
  await expect(stagePicker.getByText("Current", { exact: true })).toHaveCount(0);
  await expect(stagePicker.getByRole("button", { name: "HR Interview" })).toHaveText("HR Interview");
  await expect(actions.getByRole("region", { name: "Record outcome" }).getByRole("button", { name: "Pass stage" })).toBeVisible();
  const currentStage = actions.getByRole("region", { name: "Current stage" });
  await expect(currentStage.getByText("Pending", { exact: true })).toHaveCSS("background-color", "rgb(255, 212, 59)");
  await currentStage.getByRole("button", { name: "Edit pending details" }).click();
  const pendingDialog = page.getByRole("dialog", { name: "Edit Pending Details" });
  await expect(pendingDialog).toBeVisible();
  await pendingDialog.getByRole("button", { name: "Close" }).click();
  await expect(detail).toBeVisible();
  await page.goto("/candidates?lang=en");
  const tableHeader = page.getByRole("columnheader").first();
  await expect(tableHeader).toHaveCSS("font-family", /^(?:\"?__)?Prompt/i);
});

test("Candidate Detail places the application rating by Edit profile and stacks Test rounds in Next action", async ({ page }) => {
  await page.setViewportSize({ width: 390, height: 844 });
  const { data } = await installMockSupabase(page, { role: "admin_recruiter" });
  const application = data.candidate_applications!.find(row => row.candidate_id === "C-TEST")!;
  const pending = data.recruitment_logs.find(row => row.application_id === application.application_id && row.result === null)!;
  application.rating = 4;
  data.recruitment_logs.push({ ...pending, log_id: 9001, stage_instance_id: "10000000-0000-4000-8000-000000009001",
    result: 1, outcome_date: pending.log_date, outcome_recorded_at: pending.created_at });
  pending.round = 2;

  await page.goto(`/candidates?lang=en&detailType=candidate&detailId=C-TEST&applicationId=${application.application_id}`);
  await expectWorkspaceReady(page);
  const drawer = page.getByRole("dialog", { name: /C-TEST/ });
  const profile = drawer.getByRole("region", { name: "Candidate profile" });
  const flowers = profile.getByRole("group", { name: "Rating 4/5" });
  const profileEdit = profile.getByRole("button", { name: "Edit profile" });
  await expect(flowers).toBeVisible();
  const [scoreBox, editBox] = await Promise.all([flowers.boundingBox(), profileEdit.boundingBox()]);
  expect(scoreBox!.x + scoreBox!.width).toBeLessThanOrEqual(editBox!.x);
  expect((await flowers.getByRole("button", { name: "Rate 4 out of 5" }).boundingBox())!.height).toBe(editBox!.height);
  await expect(flowers.getByRole("button", { name: "Rate 4 out of 5" }).locator("svg")).toHaveAttribute("width", "36");

  await drawer.getByRole("button", { name: "Update stage" }).click();
  const popup = page.getByRole("dialog", { name: "Next action" });
  await expect(popup.getByRole("region", { name: "Jump to other stage" }).getByRole("listitem")).toHaveCount(6);
  expect(await popup.evaluate(dialog => dialog.scrollWidth <= dialog.clientWidth)).toBe(true);
  await expect(popup.getByRole("region", { name: "Current stage" }).getByRole("heading", { name: "Test" })).toBeVisible();
  const rounds = popup.getByRole("region", { name: "Stage rounds" });
  await expect(rounds).toHaveClass(/border-t/);
  const records = rounds.getByRole("listitem");
  await expect(records).toHaveCount(2);
  await expect(records.first()).toContainText("Round 1");
  await expect(records.last()).toContainText("Round 2");
  await expect(records.last().getByText("Pending", { exact: true })).toHaveCSS("background-color", "rgb(255, 212, 59)");
  await expect(records.last().getByRole("button", { name: "Edit pending details" })).toBeVisible();
  await rounds.getByRole("button", { name: "Add another Test round" }).click();
  await expect(page.getByRole("dialog").getByRole("button", { name: "Review changes" })).toBeVisible();
});

test("Reference Check requires available references to be checked before Pass", async ({ page }) => {
  const mock = await installMockSupabase(page, { role: "admin_recruiter" });
  await page.goto("/pipeline");
  await expectWorkspaceReady(page);

  await page.locator('[data-pipeline-stage="Reference Check"]').scrollIntoViewIfNeeded();
  await page.getByRole("button", { name: "Candidate actions for Rae Reference" }).click();
  const menu = page.getByRole("menu", { name: "Candidate actions for Rae Reference" });
  await expect(menu.getByRole("menuitem").filter({ hasText: "Pass stage" })).toBeDisabled();
  await menu.getByRole("menuitem", { name: "Manage reference checks" }).click();

  const detail = page.getByRole("dialog", { name: /C-REF/ });
  await expect(detail.getByText("Contact references", { exact: true })).toBeVisible();
  await detail.getByRole("button", { name: "Record check" }).click();
  const checkDialog = page.getByRole("dialog", { name: /Reference check/i });
  await checkDialog.getByLabel("Conversation duration (minutes)").fill("18");
  await checkDialog.getByLabel("Conversation summary").fill("Confirmed role scope and collaboration.");
  await checkDialog.getByRole("button", { name: "Review changes" }).click();
  await page.getByRole("button", { name: "Save changes" }).click();
  await expect.poll(() => mock.rpcCalls.some(call => call.endpoint === "app_save_candidate_reference_check_v1")).toBe(true);
  await detail.getByRole("button", { name: "Close" }).click();

  await page.getByRole("button", { name: "Candidate actions for Rae Reference" }).click();
  const readyMenu = page.getByRole("menu", { name: "Candidate actions for Rae Reference" });
  await expect(readyMenu.getByRole("menuitem").filter({ hasText: "Pass stage" })).toBeEnabled();
});
