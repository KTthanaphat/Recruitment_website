import { expect, test } from "@playwright/test";
import { expectWorkspaceReady, installMockSupabase } from "./support/mock-supabase";

async function setDateValue(page: Parameters<typeof installMockSupabase>[0], name: string, value: string) {
  await page.locator(`input[name="${name}"]`).evaluate((input, nextValue) => {
    (input as HTMLInputElement).value = String(nextValue);
  }, value);
}

async function selectCommandOption(page: Parameters<typeof installMockSupabase>[0], fieldName: string, option: string) {
  await page.locator(`select[name="${fieldName}"]`).locator("..").getByRole("button").first().click();
  await page.getByRole("option").filter({ hasText: option }).click();
}

test("candidate creation form enforces required fields before review", async ({ page }) => {
  await installMockSupabase(page, { role: "admin_recruiter" });
  await page.goto("/candidates");
  await expectWorkspaceReady(page);

  await page.getByRole("button", { name: "New Candidate", exact: true }).click();
  const dialog = page.getByRole("dialog", { name: "Create Candidate" });
  await expect(dialog).toBeVisible();
  await page.getByRole("button", { name: "Review changes" }).click();
  await expect(dialog).toBeVisible();
  await expect(page.getByRole("dialog", { name: "Confirm Save" })).toHaveCount(0);

  await dialog.getByRole("textbox", { name: "Name", exact: true }).fill("QA Candidate");
  await expect(dialog.getByLabel("Phone No.")).not.toHaveAttribute("required", "");
  await selectCommandOption(page, "group_id", "GRP-ENG");
  await selectCommandOption(page, "channel", "Facebook");
  await dialog.getByRole("button", { name: "First Contact Date", exact: true }).click();
  await page.getByRole("button", { name: "24/07/2026", exact: true }).click();

  await dialog.getByRole("button", { name: "Review changes" }).click();
  await expect(page.getByText("Choose Passive or Active for this application.", { exact: true })).toBeVisible();
  await page.getByRole("button", { name: "Review and edit", exact: true }).click();
  await page.getByRole("button", { name: "Sourcing type", exact: true }).click();
  await page.getByRole("option", { name: "Passive", exact: true }).click();
  await dialog.getByRole("button", { name: "Review changes" }).click();
  await expect(page.getByRole("dialog", { name: "Confirm Save" })).toBeVisible();
});

test("candidate identity fields guide Thai input and reject an invalid mobile number", async ({ page }) => {
  await installMockSupabase(page, { role: "admin_recruiter", language: "th" });
  await page.goto("/candidates");
  await expectWorkspaceReady(page);
  await page.getByRole("button", { name: /เพิ่มผู้สมัคร|New Candidate/ }).click();
  const dialog = page.getByRole("dialog");
  await expect(dialog.getByLabel("ชื่อ")).toHaveAttribute("placeholder", "โปรดใส่ชื่อจริง นามสกุล (เช่น จริงใจ กล้าหาญ)");
  await expect(dialog.getByLabel("เบอร์โทร")).toHaveAttribute("placeholder", "โปรดหมายเลขโทรศัพท์ 10 หลัก (เช่น 0941231234)");
  await expect(dialog.getByLabel("ชื่อเล่น")).toBeVisible();
  await dialog.getByLabel("ชื่อ").fill("จริงใจ กล้าหาญ");
  await dialog.getByLabel("ชื่อเล่น").fill("ใจดี");
  await dialog.getByLabel("เบอร์โทร").fill("812345678");
  await dialog.getByRole("button", { name: /ตรวจสอบ|Review/ }).click();
  await expect(page.getByText("เบอร์โทรต้องเป็นตัวเลข 10 หลักและขึ้นต้นด้วย 0")).toBeVisible();
});

test("candidate email is optional, shown in detail, and validated when supplied", async ({ page }) => {
  const mock = await installMockSupabase(page, { role: "admin_recruiter" });
  const candidate = mock.data.candidates.find((row) => row.candidate_id === "C-PHONE");
  if (!candidate) throw new Error("Expected candidate fixture.");
  candidate.email = "pat.phone@example.com";

  await page.goto("/candidates?detailType=candidate&detailId=C-PHONE");
  await expectWorkspaceReady(page);
  await expect(page.getByRole("dialog", { name: /C-PHONE/ })).toContainText("Email");
  await expect(page.getByRole("dialog", { name: /C-PHONE/ })).toContainText("pat.phone@example.com");

  await page.getByRole("button", { name: "New Candidate", exact: true }).click();
  const dialog = page.getByRole("dialog", { name: "Create Candidate" });
  await expect(dialog.getByLabel("Email")).not.toHaveAttribute("required", "");
  await dialog.getByRole("textbox", { name: "Name", exact: true }).fill("Email Validation");
  await dialog.getByLabel("Email").fill("not-an-email");
  await selectCommandOption(page, "group_id", "GRP-ENG");
  await page.getByRole("button", { name: /^(Sourcing type|รูปแบบการสรรหา)$/ }).click();
  await page.getByRole("option", { name: /^Passive/ }).click();
  await selectCommandOption(page, "channel", "Facebook");
  await setDateValue(page, "first_contact_date", "2026-05-31");
  await dialog.getByRole("button", { name: "Review changes" }).click();
  await expect(page.getByText("Enter a valid email address.")).toBeVisible();
});

test("candidate detail omits pre-offer requisition association controls", async ({ page }) => {
  await installMockSupabase(page, { role: "admin_recruiter" });
  await page.goto("/candidates?detailType=candidate&detailId=C-HR");
  await expectWorkspaceReady(page);
  const dialog = page.getByRole("dialog", { name: /C-HR/ });
  await expect(dialog.getByText("Associated requisitions", { exact: true })).toHaveCount(0);
  await expect(dialog.getByRole("button", { name: "Add", exact: true })).toHaveCount(0);
  await expect(dialog.getByRole("button", { name: "Remove", exact: true })).toHaveCount(0);
});

test("candidate detail omits pre-offer requisition association controls in Thai", async ({ page }) => {
  await installMockSupabase(page, { role: "admin_recruiter", language: "th" });
  await page.goto("/candidates?detailType=candidate&detailId=C-HR");
  const dialog = page.getByRole("dialog", { name: /C-HR/ });
  await expect(dialog).toBeVisible();
  await expect(dialog.getByText("ใบขอที่เชื่อมโยง", { exact: true })).toHaveCount(0);
  await expect(dialog.getByRole("button", { name: "เพิ่ม", exact: true })).toHaveCount(0);
});

test("candidate reference name is required only for Referral channel", async ({ page }) => {
  await installMockSupabase(page, { role: "admin_recruiter" });
  await page.goto("/candidates");
  await expectWorkspaceReady(page);

  await page.getByRole("button", { name: "New Candidate", exact: true }).click();
  const dialog = page.getByRole("dialog", { name: "Create Candidate" });
  await expect(dialog).toBeVisible();
  await expect(dialog.getByLabel("Reference Name")).toHaveCount(0);

  await dialog.getByRole("textbox", { name: "Name", exact: true }).fill("Referral Candidate");
  await dialog.getByLabel("Phone No.").fill("0899999999");
  await selectCommandOption(page, "group_id", "GRP-ENG");
  await page.getByRole("button", { name: /^(Sourcing type|รูปแบบการสรรหา)$/ }).click();
  await page.getByRole("option", { name: /^Passive/ }).click();
  await setDateValue(page, "first_contact_date", "2026-06-02");
  await selectCommandOption(page, "channel", "Referral");
  await expect(dialog.getByLabel("Reference Name")).toBeVisible();

  await dialog.getByRole("button", { name: "Review changes" }).click();
  await expect(page.getByRole("dialog", { name: "Confirm Save" })).toHaveCount(0);

  await dialog.getByLabel("Reference Name").fill("Khun Ref");
  await dialog.getByRole("button", { name: "Review changes" }).click();
  await expect(page.getByRole("dialog", { name: "Confirm Save" })).toBeVisible();
});
