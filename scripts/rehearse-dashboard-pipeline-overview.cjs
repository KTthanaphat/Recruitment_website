const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { createPeriodEndFixture, admin } = require("./rehearse-dashboard-period-end.cjs");

const root = path.resolve(__dirname, "..");
const recruiter = "22222222-2222-2222-2222-222222222222";
const pipelineArgs = "$1,$2,$3,$4::jsonb,$5";

function readMigration(name) {
  return fs.readFileSync(path.join(root, "supabase/migrations", name), "utf8");
}

function functionDefinition(sql, signature) {
  const start = sql.indexOf("create or replace function " + signature + "(");
  const end = sql.indexOf("$$;", start);
  assert.ok(start >= 0 && end > start, signature);
  return sql.slice(start, end + 3);
}

async function main() {
  const db = await createPeriodEndFixture();
  try {
    await db.exec("reset role");
    // The fixture loads the current declarative schema. Reinstall the previous Pipeline bodies
    // in the disposable database before collecting any baseline results.
    await db.exec(functionDefinition(readMigration("20261113151831_confidential_requisitions.sql"), "app_private.dashboard_pipeline_summary_data_v1"));
    await db.exec(functionDefinition(readMigration("20261101130623_dashboard_summaries.sql"), "public.app_dashboard_pipeline_summary_v1"));
    await db.exec("set session_replication_role=replica;"
      + "update public.candidates set channel=case when candidate_id='CAN-12' then 'Fixture Secret Channel' when candidate_id='CAN-9' then 'Partner' else ' Facebook ' end;"
      + "insert into public.candidate_application_assignments(assignment_id,application_id,group_id,started_at) values(md5('pipeline-fixture-assignment')::uuid,md5('application-1')::uuid,'GRP-PER-HQ-CARRY','2026-09-25');"
      + "insert into public.sourcing_weekly_updates(group_id,week_start,applicants_fb) values ('GRP-PER-HQ-CARRY','2026-10-03',11),('GRP-PER-SECRET','2026-10-03',91);"
      + "insert into public.recruitment_logs(candidate_id,application_id,recruitment_process,round,log_date,outcome_date,result,stage_instance_id,outcome_recorded_at,entry_assignment_id,outcome_assignment_id)"
      + " select 'CAN-1',md5('application-1')::uuid,'Phone Screen',n,date '2026-10-01'+(n%16),date '2026-10-01'+(n%16),1,"
      + " md5('pipeline-overview-'||n)::uuid,date '2026-10-01'+(n%16),md5('pipeline-fixture-assignment')::uuid,md5('pipeline-fixture-assignment')::uuid from generate_series(1,1001) n;"
      + "insert into public.candidate_application_assignments(assignment_id,application_id,group_id,started_at) values"
      + " (md5('pipeline-partner-assignment')::uuid,md5('application-9')::uuid,'GRP-PER-KT1-LAST','2026-10-31'),"
      + " (md5('pipeline-secret-assignment')::uuid,md5('application-12')::uuid,'GRP-PER-SECRET','2026-10-07');"
      + "insert into public.recruitment_logs(candidate_id,application_id,recruitment_process,round,log_date,outcome_date,result,stage_instance_id,outcome_recorded_at,entry_assignment_id,outcome_assignment_id) values"
      + " ('CAN-9',md5('application-9')::uuid,'HR Interview',1,'2026-10-30','2026-10-31',1,md5('pipeline-unknown')::uuid,'2026-10-31',md5('pipeline-partner-assignment')::uuid,md5('pipeline-partner-assignment')::uuid),"
      + " ('CAN-12',md5('application-12')::uuid,'Phone Screen',1,'2026-10-31','2026-10-31',1,md5('pipeline-secret')::uuid,'2026-10-31',md5('pipeline-secret-assignment')::uuid,md5('pipeline-secret-assignment')::uuid),"
      + " ('CAN-1',md5('application-1')::uuid,'Test',1,'2026-10-31','2026-11-01',1,md5('pipeline-outside')::uuid,'2026-11-01',md5('pipeline-fixture-assignment')::uuid,md5('pipeline-fixture-assignment')::uuid);"
      + "insert into public.recruitment_logs(candidate_id,application_id,recruitment_process,round,log_date,outcome_date,result,stage_instance_id,outcome_recorded_at,entry_assignment_id,outcome_assignment_id)"
      + " select 'CAN-1',md5('application-1')::uuid,(array['Phone Screen','HR Interview','Line Interview','Test','Reference Check','Offer'])[1+n%6],n+1001,"
      + " date '2025-11-01'+(n%330),date '2025-11-01'+(n%330),1,md5('pipeline-historical-'||n)::uuid,date '2025-11-01'+(n%330),"
      + " md5('pipeline-fixture-assignment')::uuid,md5('pipeline-fixture-assignment')::uuid from generate_series(1,1001) n;"
      + "insert into public.candidate_application_assignments(assignment_id,application_id,group_id,started_at)"
      + " values(md5('pipeline-pending-assignment')::uuid,md5('application-2')::uuid,'GRP-PER-HQ-CARRY','2025-11-01');"
      + "insert into public.recruitment_logs(candidate_id,application_id,recruitment_process,round,log_date,stage_instance_id,entry_assignment_id)"
      + " values('CAN-2',md5('application-2')::uuid,'Phone Screen',1,'2025-11-01',md5('pipeline-resume-only')::uuid,md5('pipeline-pending-assignment')::uuid);"
      + "insert into public.recruitment_logs(candidate_id,application_id,recruitment_process,round,log_date,outcome_date,result,stage_instance_id,outcome_recorded_at,entry_assignment_id,outcome_assignment_id)"
      + " select 'CAN-2',md5('application-2')::uuid,'Line Interview',n,date '2025-11-01'+(n%330),date '2025-11-01'+(n%330),0,"
      + " md5('pipeline-failed-'||n)::uuid,date '2025-11-01'+(n%330),md5('pipeline-pending-assignment')::uuid,md5('pipeline-pending-assignment')::uuid from generate_series(1,1001) n;"
      + " set session_replication_role=origin;");

    async function useProfile(profile) {
      await db.exec("reset role");
      await db.query("select set_config('request.jwt.claim.sub',$1,false)", [profile]);
      await db.exec("set role authenticated");
    }
    async function read(version, params) {
      const response = await db.query("select public.app_dashboard_pipeline_summary_" + version + "(" + pipelineArgs + ") report", params);
      return response.rows[0].report;
    }
    const monthly = ["2026-10-01", "2026-10-31", "mtd", "{}", "all"];
    const annual = ["2026-01-01", "2026-10-31", "ytd", "{}", "all"];
    const customYear = ["2025-11-01", "2026-10-31", "custom", "{}", "all"];
    const cases = [
      [admin, customYear], [recruiter, customYear], [admin, [...customYear.slice(0, 4), "Partner"]],
      [admin, monthly], [admin, annual], [recruiter, monthly], [recruiter, annual],
      [admin, ["2026-10-01", "2026-10-31", "pim", '{"sites":["HQ"],"levels":["4-6"]}', "Facebook"]],
      [recruiter, ["2026-10-01", "2026-10-31", "custom", '{"headerSite":"HQ","departments":["Operations"]}', "Facebook"]],
      [recruiter, ["2026-10-01", "2026-10-31", "custom", '{"sites":["KT1"]}', "all"]],
      [admin, ["2025-01-01", "2025-12-31", "custom", "{}", "all"]]
    ];
    const before = [];
    for (const [profile, params] of cases) {
      await useProfile(profile);
      before.push(await read("v1", params));
    }
    assert.equal(before[0].funnelRows.find(row => row.key === "applicants").count, 11, "confidential sourcing does not contribute to the baseline");
    assert.equal(before[0].funnelRows.find(row => row.key === "Phone Screen").count, 1, "repeated passed stages count once and confidential stages are excluded");
    assert.equal(before[0].funnelRows.find(row => row.key === "Resume Screening").count, 2, "period start and pending Phone Screen still count for Resume Screening");
    assert.equal(before[0].funnelRows.find(row => row.key === "HR Interview").segments.find(segment => segment.label === "Unknown").count, 1, "unrecognized channel groups under Unknown, including the end date");
    assert.equal(before[2].funnelRows.find(row => row.key === "HR Interview").count, 1, "unrecognized channel also works as an explicit filter");
    assert.equal(before[3].funnelRows.find(row => row.key === "Test").count, 0, "passed stages use the outcome date beyond the end date");
    assert.equal(before[0].channelOptions.includes("Fixture Secret Channel"), false);
    assert.equal(before.at(-1).funnelRows.every(row => row.count === 0), true, "empty report fixture");
    assert.ok(before[0].waterfallRows.length, "legacy waterfall fixture");

    async function benchmark() {
      await useProfile(admin);
      const measurements = {};
      for (const [label, params] of [["customYear", customYear], ["mtd", monthly]]) {
        const samples = [];
        let responseBytes;
        for (let i = 0; i < 11; i++) {
          const start = performance.now();
          const result = await read("v2", params);
          const elapsed = performance.now() - start;
          if (i > 0) samples.push(elapsed);
          responseBytes = Buffer.byteLength(JSON.stringify(result));
        }
        samples.sort((a, b) => a - b);
        measurements[label] = { medianMs: Math.round((samples[4] + samples[5]) / 2), responseBytes };
      }
      return measurements;
    }
    await db.exec("reset role");
    await db.exec(readMigration("20261216024102_dashboard_pipeline_overview.sql"));
    for (const [index, [profile, params]] of cases.entries()) {
      await useProfile(profile);
      const { waterfallRows, ...overview } = before[index];
      assert.ok(Array.isArray(waterfallRows));
      assert.deepEqual(await read("v2", params), overview, "Overview parity for case " + index);
      assert.deepEqual(await read("v1", params), before[index], "Legacy parity for case " + index);
    }
    const beforeTiming = await benchmark();
    await db.exec("reset role");
    const optimization = readMigration("20261216024121_dashboard_pipeline_range_aggregation.sql");
    const schema = fs.readFileSync(path.join(root, "supabase/schemas/61_dashboard_summaries.sql"), "utf8").replaceAll("\r\n", "\n");
    assert.equal(functionDefinition(schema, "app_private.dashboard_pipeline_summary_data_v1"), functionDefinition(readMigration("20261217045302_pipeline_timeout_links.sql").replaceAll("\r\n","\n"), "app_private.dashboard_pipeline_summary_data_v1"));
    await db.exec(optimization);
    for (const [index, [profile, params]] of cases.entries()) {
      await useProfile(profile);
      const { waterfallRows, ...overview } = before[index];
      assert.deepEqual(await read("v2", params), overview, "Range optimization parity for case " + index);
      assert.deepEqual(await read("v1", params), before[index], "Legacy parity after range optimization for case " + index);
    }
    await db.exec("reset role");
    await db.exec(readMigration("20261217045302_pipeline_timeout_links.sql"));
    for (const [index, [profile, params]] of cases.entries()) {
      await useProfile(profile);
      const { waterfallRows, ...overview } = before[index];
      assert.deepEqual(await read("v2", params), overview, "Timeout fix parity for case " + index);
      assert.deepEqual(await read("v1", params), before[index], "Legacy timeout fix parity for case " + index);
    }
    const afterTiming = await benchmark();
    await assert.rejects(read("v2", ["2026-10-31", "2026-10-01", "custom", "{}", "all"]), /REPORT_RANGE_INVALID/);
    await assert.rejects(read("v2", [...monthly.slice(0, 3), '{"unexpected":true}', "all"]), /PIPELINE_SCOPE_INVALID/);
    await db.exec("reset role; set role anon");
    await assert.rejects(read("v2", monthly), /permission denied/);
    console.log(JSON.stringify({ method: "Full-schema disposable PGlite, median of 10 warmed SQL calls on identical fixture data", before: beforeTiming, after: afterTiming }));
    console.log("Pipeline Overview: 11 full v2 and legacy v1 parity cases passed, including the year-long custom period, recruiter scope, confidential rows, repeated stages, and channel filters.");
  } finally {
    await db.close();
  }
}

main().catch(error => {
  console.error(error.message, error.detail ?? error.where ?? "");
  process.exitCode = 1;
});
