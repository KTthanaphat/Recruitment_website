import { expect, test, type Page } from "@playwright/test";
import { expectWorkspaceReady, installMockSupabase } from "./support/mock-supabase";

const pipeline = "/pipeline?pipelineView=table";
const sourcingRequired = "Choose Passive or Active for this application.";

async function confirm(page: Page, choice: "Active" | "Passive") {
  const review = page.getByRole("dialog", { name: "Confirm Save" });
  await expect(review.getByText("Sourcing type", { exact: true })).toBeVisible();
  await expect(review.getByText(choice, { exact: true })).toBeVisible();
  await review.getByRole("button", { name: "Save changes" }).click();
  await expect(review).toBeHidden();
}

test("adding from application details requires a choice and submits the selected value", async ({ page }) => {
  const mock = await installMockSupabase(page);
  await page.goto("/candidates?detailType=candidate&detailId=C-HR");
  await expectWorkspaceReady(page);
  await page.getByRole("button", { name: "Add application", exact: true }).click();
  await page.getByLabel("Destination group", { exact: true }).selectOption("GRP-TECH");
  const review = page.getByRole("button", { name: "Review application", exact: true });
  await review.click();
  await expect(page.getByRole("alert").filter({ hasText: sourcingRequired })).toBeVisible();
  const selector = page.getByRole("button", { name: "Sourcing type", exact: true });
  await selector.press("Enter");
  await selector.press("End");
  await selector.press("Enter");
  await expect(selector).toHaveText("Active");
  await review.click();
  await confirm(page, "Active");
  expect(mock.rpcCalls.findLast(call => call.endpoint === "app_create_candidate_application_v1")?.payload).toMatchObject({
    candidate_id: "C-HR", group_id: "GRP-TECH", sourcing_type: "active"
  });
});

test.describe("writable loopback preview", () => {
  test.skip(process.env.RECRUITMENT_SOURCING_PREVIEW !== "1", "Requires the application sourcing preview backend");
  test("Pipeline and application tabs stay scoped, and a correction persists in the browser", async ({ page, baseURL }) => {
    test.setTimeout(90000);
    expect(new URL(baseURL!).hostname).toBe("127.0.0.1");
    await page.setViewportSize({ width: 1440, height: 900 });
    await page.addInitScript(() => {
      if (!localStorage.getItem("recruitment_lang")) localStorage.setItem("recruitment_lang", "en");
    });
    await page.goto("/login");
    await page.getByLabel("Email", { exact: true }).fill("recruitment-preview@example.test");
    await page.getByLabel("Password", { exact: true }).fill("local-preview-only");
    await page.getByRole("button", { name: "Sign In", exact: true }).click();
    await page.waitForURL("**/home");
    await page.goto(pipeline);

    const headers = page.getByRole("columnheader");
    await expect(headers.nth(1).getByText("Group", { exact: true })).toBeVisible();
    await expect(headers.nth(2)).toHaveText("Sourcing type");
    const engineering = page.getByRole("row").filter({ hasText: "Sourcing demonstration · Engineering" });
    const operations = page.getByRole("row").filter({ hasText: "Sourcing demonstration · Operations" });
    await expect(engineering.getByRole("cell", { name: "Passive", exact: true })).toBeVisible();
    await expect(operations.getByRole("cell", { name: "Active", exact: true })).toBeVisible();
    await expect(page.getByRole("row").filter({ hasText: "Legacy person" }).first().getByRole("cell", { name: "Not recorded", exact: true })).toBeVisible();

    await engineering.getByRole("button", { name: "View candidate detail for Sourcing Demo Candidate", exact: true }).click();
    const panel = page.getByRole("tabpanel");
    const engineeringTab = page.getByRole("tab", { name: /Engineering/ });
    const operationsTab = page.getByRole("tab", { name: /Operations/ });
    await expect(panel.getByText("Passive", { exact: true })).toBeVisible();
    await operationsTab.click();
    await expect(panel.getByText("Active", { exact: true })).toBeVisible();
    await engineeringTab.click();
    await expect(panel.getByText("Passive", { exact: true })).toBeVisible();

    await panel.getByRole("button", { name: "Edit application" }).click();
    const editor = page.getByRole("dialog", { name: "Edit application", exact: true });
    const selector = editor.getByRole("button", { name: "Sourcing type", exact: true });
    await selector.press("Enter");
    await selector.press("End");
    await selector.press("Enter");
    await editor.getByRole("button", { name: "Review changes" }).click();
    await expect(editor.getByText("Passive → Active")).toBeVisible();
    await editor.getByRole("button", { name: "Save changes" }).click();
    await expect(editor).toBeHidden();
    await expect(panel.getByText("Active", { exact: true })).toBeVisible();
    await expect(page.locator("tbody tr").filter({ hasText: "Sourcing demonstration · Engineering" }).locator("td").nth(2)).toHaveText("Active");
    await page.reload();
    await expect(panel.getByText("Active", { exact: true })).toBeVisible();

    // Restore the seed so another visitor can compare the two applications.
    await panel.getByRole("button", { name: "Edit application" }).click();
    await selector.press("Enter");
    await selector.press("Home");
    await selector.press("Enter");
    await editor.getByRole("button", { name: "Review changes" }).click();
    await expect(editor.getByText("Active → Passive")).toBeVisible();
    await editor.getByRole("button", { name: "Save changes" }).click();
    await expect(editor).toBeHidden();
    await expect(panel.getByText("Passive", { exact: true })).toBeVisible();

    const pencil = panel.getByRole("button", { name: "Edit application", exact: true });
    await pencil.click();
    await selector.press("Enter");
    await selector.press("Escape");
    await expect(editor).toBeVisible();
    await editor.press("Escape");
    await expect(editor).toBeHidden();
    await expect(pencil).toBeFocused();

    await page.setViewportSize({ width: 390, height: 844 });
    await page.goto(pipeline + "&lang=th");
    const card = page.locator("article").filter({ hasText: "Sourcing Demo Candidate" }).filter({ hasText: "Passive" });
    await expect(card.getByText(/รูปแบบการสรรหา.*Passive/)).toBeVisible();
    expect(await page.evaluate(() => document.documentElement.scrollWidth)).toBeLessThanOrEqual(391);
    await card.getByText("Sourcing Demo Candidate", { exact: true }).click();
    await expect(page.getByRole("tabpanel").getByText("Passive — ผู้สมัครเริ่มติดต่อ", { exact: true })).toBeVisible();
  });
});
