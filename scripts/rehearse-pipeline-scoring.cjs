const assert = require("node:assert/strict");
const { randomUUID } = require("node:crypto");
const { createPeriodEndFixture, admin } = require("./rehearse-dashboard-period-end.cjs");

const recruiter = "22222222-2222-2222-2222-222222222222";
const cases = [
  ["CAN-11001", "Demo Maya", "Line Interview", 0, "company"],
  ["CAN-11002", "Demo Prem", "Line Interview", null, null],
  ["CAN-11003", "Demo Mali", "Offer", 0, "candidate"],
  ["CAN-11004", "Demo Ta", "Line Interview", 0, "candidate"],
  ["CAN-11005", "Demo Noon", "Offer", 1, null],
];

async function asUser(db, id) {
  await db.exec("reset role");
  await db.query("select set_config('request.jwt.claim.sub',$1,false)", [id]);
  await db.exec("set role authenticated");
}

async function createPipelineFixture(createBase = createPeriodEndFixture) {
  const db = await createBase();
  await db.exec("reset role; set session_replication_role=replica");
  for (const [id, name, stage, result, actor] of cases) {
    await db.query(`insert into public.candidates(candidate_id,name,home_site,channel,created_at,updated_at,created_by)
      values($1,$2,'HQ','Referral','2026-03-01','2026-03-01',$3)`, [id, name, admin]);
    await db.query(`insert into public.candidate_applications(application_id,candidate_id,group_id,created_at,updated_at,state,closed_at,closure_reason)
      values(md5($1)::uuid,$1,'GRP-PER-HQ-CARRY','2026-03-01','2026-03-01',case when $2=0 or $1='CAN-11005' then 'closed' else 'active' end,
        case when $2=0 or $1='CAN-11005' then '2026-10-08'::timestamptz end,case when $2=0 then 'failed_stage' when $1='CAN-11005' then 'accepted_offer' end)`, [id, result]);
    await db.query(`insert into public.candidate_application_assignments(assignment_id,application_id,group_id,started_at)
      values(md5($1||'-assignment')::uuid,md5($1)::uuid,'GRP-PER-HQ-CARRY','2026-03-01')`, [id]);
    await db.query(`insert into public.recruitment_logs(application_id,candidate_id,recruitment_process,log_date,result,outcome_date,outcome_recorded_at,entry_assignment_id,outcome_assignment_id,created_at,updated_at)
      values(md5($1)::uuid,$1,'HR Interview','2026-10-01',1,'2026-10-03','2026-10-03',md5($1||'-assignment')::uuid,md5($1||'-assignment')::uuid,'2026-10-01','2026-10-03')`, [id]);
    await db.query(`insert into public.recruitment_logs(stage_instance_id,application_id,candidate_id,recruitment_process,log_date,result,outcome_date,outcome_recorded_at,failure_actor,entry_assignment_id,outcome_assignment_id,created_at,updated_at)
      values(md5($1||'-latest')::uuid,md5($1)::uuid,$1,$2,'2026-10-03',$3::smallint,case when $3::smallint is not null then '2026-10-08'::date end,
        case when $3::smallint is not null then '2026-10-08'::timestamptz end,$4,md5($1||'-assignment')::uuid,md5($1||'-assignment')::uuid,'2026-10-03','2026-10-08')`, [id, stage, result, actor]);
  }
  await db.exec(`insert into public.recruitment_logs(application_id,candidate_id,recruitment_process,log_date,result,outcome_date,outcome_recorded_at,entry_assignment_id,outcome_assignment_id,created_at,updated_at)
    values(md5('CAN-11002')::uuid,'CAN-11002','Phone Screen','2026-09-28',1,'2026-09-30','2026-09-30',
      md5('CAN-11002-assignment')::uuid,md5('CAN-11002-assignment')::uuid,'2026-09-28','2026-09-30');`);
  await db.exec(`insert into public.offers(offer_id,candidate_id,doc_id,application_id,accepted_date,first_working_date)
    values(100,'CAN-11005','PER-HQ-CARRY',md5('CAN-11005')::uuid,'2026-10-08','2026-12-31');
    set session_replication_role=origin;`);
  await asUser(db, admin);
  return db;
}

async function action(db, id, operation, payload, request = randomUUID()) {
  const { rows } = await db.query(`select public.app_candidate_action_v1($1,jsonb_build_object(
    'application_id',md5($3::text)::uuid,'candidate_id',$3::text,'expected_stage_instance_id',md5($3||'-latest')::uuid,
    'expected_updated_at','2026-10-08'::timestamptz)||$2::jsonb,$4) result`, [operation,payload,id,request]);
  return rows[0].result.action_result;
}

async function preparePastCorrection(db, id, correctionAt) {
  await db.exec("reset role; set session_replication_role=replica");
  await db.query(`update public.recruitment_logs set superseded_at=$2 where application_id=md5($1)::uuid and pipeline_reversed`, [id,correctionAt]);
  await db.query(`update public.recruitment_logs set pipeline_returned_at=$2,log_date=($2::timestamptz at time zone 'Asia/Bangkok')::date
    where application_id=md5($1)::uuid and pipeline_returned_at is not null`, [id,correctionAt]);
  await db.exec("set session_replication_role=origin");
  await asUser(db, admin);
}

async function verify(db) {
  const rate = "app_set_application_rating_v1";
  const stageReturn = "app_return_pipeline_application_v1";
  const maya = "CAN-11001", prem = "CAN-11002";
  const request = randomUUID();
  const restore = { kind: "restore", stage: "HR Interview", reason: "Candidate is available again" };
  const result = await action(db,maya,rate,{rating:5,expected_rating:null});
  assert.equal(result.applications[0].rating,5);
  assert.equal(result.cards[0].rating,5);
  const listed = (await db.query("select public.app_recruitment_applications_page_v1('Demo Maya','{}','name','asc',25,null,null,false) data")).rows[0].data;
  assert.equal(listed.items[0].rating,5);
  await assert.rejects(action(db,maya,rate,{rating:4,expected_rating:null}),/APPLICATION_RATING_STALE/);
  await assert.rejects(action(db,maya,rate,{rating:6,expected_rating:5}),/APPLICATION_RATING_INVALID/);
  const scores = (await db.query("select public.app_pipeline_scoring_page_v1('Demo','{}',5) data")).rows[0].data;
  assert.equal(scores.total,1);
  assert.equal(scores.rows[0].candidate_id,maya);
  assert.equal((await db.query("select public.app_pipeline_scoring_page_v1('Demo','{}',0) data")).rows[0].data.total,4);

  await assert.rejects(action(db,"CAN-11005",stageReturn,{kind:"move_back",stage:"HR Interview",reason:"return"}),/PIPELINE_RESOLVE_OFFER_FIRST/);
  await assert.rejects(action(db,prem,stageReturn,{kind:"move_back",stage:"Test",reason:"return"}),/PIPELINE_RETURN_STAGE_INVALID/);
  await assert.rejects(action(db,maya,stageReturn,{...restore,reason:"  \n\t"}),/PIPELINE_RETURN_INVALID/);
  const receipt = await action(db,maya,stageReturn,restore,request);
  assert.equal(receipt.applications[0].state,"active");
  assert.equal(receipt.applications[0].rating,5);
  assert.equal(receipt.history.find(log=>log.result===0).pipeline_reversed,true);
  assert.equal(receipt.history.find(log=>log.result===0).superseded_reason,restore.reason);
  assert.equal(receipt.history.find(log=>log.recruitment_process==="HR Interview"&&log.result===1).superseded_at,null);
  const pending = receipt.history.find(log=>log.result===null && !log.superseded_at);
  assert.equal(pending.stage_instance_id,request);
  assert.equal(pending.recruitment_process,"HR Interview");
  assert.equal(pending.pipeline_returned_by,admin);
  assert.equal((await action(db,maya,stageReturn,restore,request)).history.length,3);
  await assert.rejects(action(db,maya,stageReturn,restore),/PIPELINE_RETURN_STALE/);
  const moved = await action(db,prem,stageReturn,{kind:"move_back",stage:"HR Interview",reason:"Reassess"});
  assert.equal(moved.history.filter(log=>log.result===null && !log.superseded_at).length,1);
  assert.equal(moved.history.find(log=>log.pipeline_return_kind).pipeline_return_kind,"move_back");
  const firstReturn = moved.history.find(log=>log.pipeline_return_kind);
  const movedAgain = await action(db,prem,stageReturn,{kind:"move_back",stage:"Phone Screen",reason:"Repeat the phone screen",
    expected_stage_instance_id:firstReturn.stage_instance_id,expected_updated_at:firstReturn.updated_at});
  const waiting = movedAgain.history.filter(log=>log.result===null && !log.superseded_at);
  assert.equal(waiting.length,1);
  assert.equal(waiting[0].recruitment_process,"Phone Screen");
  assert.equal(movedAgain.history.find(log=>log.stage_instance_id===firstReturn.stage_instance_id).superseded_reason,"Repeat the phone screen");
  assert.ok(movedAgain.history.some(log=>log.superseded_reason==="Reassess"));
  const declined = await action(db,"CAN-11003",stageReturn,{...restore,stage:"Offer"});
  assert.equal(declined.history.find(log=>log.pipeline_return_kind).recruitment_process,"Offer");
  assert.equal(declined.history.find(log=>log.pipeline_return_kind).result,null);

  await asUser(db,recruiter);
  await assert.rejects(action(db,maya,rate,{rating:3,expected_rating:5}),/APPLICATION_WRITE_NOT_AUTHORIZED/);
  const privateRatings = (await db.query("select public.app_pipeline_scoring_page_v1('Sample candidate 12') data")).rows[0].data;
  assert.equal(privateRatings.total,0);
  await preparePastCorrection(db,maya,"2026-10-31T17:00:00Z");
  const months = [["2026-10-31",true],["2026-11-01",false]];
  for (const [end, originalFailure] of months) {
    const {rows:[row]} = await db.query(`select
      public.app_dashboard_rejection_page_v1('2026-10-01',$1,'{}','{"search":"Demo Maya"}') rejections,
      public.app_dashboard_bottleneck_summary_v1('2026-10-01',$1,null,null) bottlenecks,
      public.app_dashboard_bottleneck_queue_v1($1,'{}','all',null,'unscheduled',null,'Demo Maya') queue,
      public.app_dashboard_pipeline_summary_v1('2026-10-01',$1,'custom','{}','all') pipeline`,[end]);
    assert.equal(JSON.stringify(row.rejections).includes("Demo Maya"),originalFailure);
    assert.equal(JSON.stringify(row.queue).includes("Demo Maya"),!originalFailure);
    assert.ok(row.bottlenecks.metrics || row.bottlenecks.current);
    assert.ok(row.pipeline);
  }
  console.log("Scoring, permissions, stage return, retries, audit, offer guards and Bangkok cutoff checks passed.");
}

if (require.main === module) (async () => {
  const db = await createPipelineFixture();
  try { await verify(db); } finally { await db.close(); }
})().catch(error=>{console.error(error);process.exitCode=1;});

module.exports = { createPipelineFixture };
