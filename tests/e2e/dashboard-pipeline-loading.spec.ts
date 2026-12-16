import { readFile } from "node:fs/promises";
import { expect, test, type Page } from "@playwright/test";
import { installMockSupabase } from "./support/mock-supabase";
import { installPerformanceFixture } from "./support/performance-fixture";

const endpoint = "**/rest/v1/rpc/app_dashboard_pipeline_summary_v2";
const pipelineUrl = "/dashboard?lang=en&dashboardTab=pipeline&dashboardPeriod=pim&dashboardMonth=2026-06";
const layout = (page: Page) => page.getByRole("tabpanel", { name: "Pipeline & Sources", exact: true }).getByTestId("pipeline-source-layout");

async function expectCharts(page: Page) {
  await expect(layout(page).locator(".pipeline-funnel").getByText("Phone Screening", { exact: true })).toBeVisible();
  await expect(layout(page).getByTestId("source-effectiveness")).toBeVisible();
  await expect(page.getByRole("button", { name: "Export Pipeline & Sources", exact: true })).toBeEnabled();
}

test("Overview loads while shared filter options are pending and reuses a fresh result", async ({ page }) => {
  const { data, rpcCalls } = await installMockSupabase(page);
  installPerformanceFixture(data);
  let optionsRequests = 0;
  let releaseOptions!: () => void;
  const held = new Promise<void>(resolve => { releaseOptions = resolve; });
  await page.route("**/rest/v1/rpc/app_dashboard_filter_options_v1", async route => {
    optionsRequests++;
    await held;
    await route.fallback();
  });
  try {
    await page.goto(pipelineUrl);
    await expect.poll(() => optionsRequests).toBe(1);
    await expectCharts(page);
    expect(optionsRequests).toBe(1);
  } finally {
    releaseOptions();
  }
  const overviewCalls = () => rpcCalls.filter(call => call.endpoint === "app_dashboard_pipeline_summary_v2");
  expect(overviewCalls()).toHaveLength(1);
  await page.getByRole("tab", { name: "Recruitment Performance", exact: true }).click();
  await page.getByRole("tab", { name: "Pipeline & Sources", exact: true }).click();
  await expectCharts(page);
  expect(overviewCalls()).toHaveLength(1);
  expect(optionsRequests).toBe(1);
});

test("Overview retries and cancels superseded channel reads", async ({ page }) => {
  const { data } = await installMockSupabase(page);
  installPerformanceFixture(data);
  let failFirst = true;
  let releaseFacebook!: () => void;
  const held = new Promise<void>(resolve => { releaseFacebook = resolve; });
  await page.route(endpoint, async route => {
    if (failFirst) {
      failFirst = false;
      await route.fulfill({ status: 500, json: { message: "Synthetic Pipeline failure" } });
      return;
    }
    const scope = route.request().postDataJSON();
    if (scope.p_channel === "Facebook" && scope.p_period === "pim") await held;
    await route.fallback();
  });
  try {
    await page.goto(pipelineUrl);
    await expect(page.getByText("Could not load the pipeline summary.", { exact: true })).toBeVisible();
    await page.getByRole("button", { name: "Retry", exact: true }).click();
    await expectCharts(page);
    const obsolete = page.waitForEvent("requestfailed", request => request.url().endsWith("app_dashboard_pipeline_summary_v2") && request.postDataJSON().p_channel === "Facebook");
    const sent = page.waitForRequest(request => request.url().endsWith("app_dashboard_pipeline_summary_v2") && request.postDataJSON().p_channel === "Facebook");
    const channel = page.getByRole("tabpanel", { name: "Pipeline & Sources", exact: true }).getByRole("button", { name: "Channel", exact: true });
    await channel.click();
    await page.getByRole("option", { name: "Facebook", exact: true }).click();
    await sent;
    await page.getByRole("button", { name: "Period", exact: true }).click();
    await page.getByRole("option", { name: "YTD", exact: true }).click();
    await expectCharts(page);
    await obsolete;
  } finally {
    releaseFacebook();
  }
});

test("Overview downloads its PNG report", async ({ page }) => {
  await installMockSupabase(page);
  await page.goto(pipelineUrl);
  await expectCharts(page);
  await page.getByRole("button", { name: "Export Pipeline & Sources", exact: true }).click();
  const chooser = page.getByRole("dialog", { name: "Export Pipeline & Sources", exact: true });
  const pending = page.waitForEvent("download");
  await chooser.getByRole("button", { name: "Export Recruitment Pipeline Health PNG", exact: true }).click();
  const file = await pending;
  expect(file.suggestedFilename()).toBe("pipeline-funnel-2026-06-01-to-2026-06-30.png");
  const contents = await readFile(await file.path());
  expect(contents.subarray(0, 8).toString("hex")).toBe("89504e470d0a1a0a");
  expect(contents.length).toBeGreaterThan(1000);
  await expect(chooser).toHaveCount(0);
});

test("Overview loads both charts for a custom period that crosses calendar years", async ({ page }) => {
  const { data, rpcCalls } = await installMockSupabase(page);
  installPerformanceFixture(data);
  await page.goto("/dashboard?lang=en&dashboardTab=pipeline&dashboardPeriod=custom&dashboardStart=2025-11-01&dashboardEnd=2026-10-31");
  await expectCharts(page);
  const requests = rpcCalls.filter(call => call.endpoint === "app_dashboard_pipeline_summary_v2");
  expect(requests).toHaveLength(1);
  expect(requests[0].payload).toMatchObject({ p_start: "2025-11-01", p_end: "2026-10-31", p_period: "custom" });
});

for (const period of ["mtd", "ytd"]) {
  test("Pipeline timing sample " + period, async ({ page }) => {
    test.skip(process.env.RECRUITMENT_PIPELINE_BENCHMARK !== "1", "Opt-in synthetic timing sample");
    const { data, rpcCalls } = await installMockSupabase(page);
    installPerformanceFixture(data);
    await page.addInitScript(() => {
      Object.assign(window, { __recruitmentMeasureReads: true, pipelineReadTimings: [] });
      window.addEventListener("recruitment:read-timing", event => {
        (window as unknown as { pipelineReadTimings: unknown[] }).pipelineReadTimings.push((event as CustomEvent).detail);
      });
    });
    await page.route("**/rest/v1/rpc/app_dashboard_filter_options_v1", async route => {
      await new Promise(resolve => setTimeout(resolve, 750));
      await route.fallback();
    });
    await page.route(/\/rest\/v1\/rpc\/app_dashboard_pipeline_summary_v[12]$/, async route => {
      await new Promise(resolve => setTimeout(resolve, 250));
      await route.fallback();
    });
    const requests = () => rpcCalls.filter(call => /^app_dashboard_pipeline_summary_v[12]$/.test(call.endpoint));
    const started = performance.now();
    await page.goto(pipelineUrl.replace("dashboardPeriod=pim", "dashboardPeriod=" + period));
    await expectCharts(page);
    const chartsMs = Math.round(performance.now() - started);
    const jobs = await page.evaluate(() => (window as unknown as { pipelineReadTimings: {queueMs: number; requestMs: number}[] }).pipelineReadTimings);
    // The deliberately delayed Overview response is distinct from the filter lookups.
    const pipelineTiming = jobs.find(job => job.requestMs >= 250 && job.requestMs < 700);
    expect(pipelineTiming).toBeDefined();
    expect(requests()).toHaveLength(1);
    await page.getByRole("tab", { name: "Recruitment Performance", exact: true }).click();
    const warmStarted = performance.now();
    await page.getByRole("tab", { name: "Pipeline & Sources", exact: true }).click();
    await expectCharts(page);
    const repeatChartsMs = Math.round(performance.now() - warmStarted);
    await page.waitForLoadState("networkidle");
    expect(requests()).toHaveLength(1);
    console.log(JSON.stringify({ period, endpoint: requests()[0].endpoint, queueMs: Math.round(pipelineTiming!.queueMs), requestMs: Math.round(pipelineTiming!.requestMs), chartsMs, repeatChartsMs, repeatRequests: 0 }));
  });
}
