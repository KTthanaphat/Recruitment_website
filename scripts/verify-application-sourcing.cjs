const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { randomUUID } = require("node:crypto");

const admin = "11111111-1111-1111-1111-111111111111";
const viewer = "88888888-8888-8888-8888-888888888888";
const pic = "e024ae66-0400-4f15-a01b-e857679e4fa2";
const other = "e024ae66-0400-4f15-a01b-e857679e4fa3";

async function asUser(db, id) {
  await db.exec("reset role");
  await db.query("select set_config('request.jwt.claim.sub',$1,false)", [id]);
  await db.exec("set role authenticated");
}

async function insertFixtureGroups(db) {
  await db.exec(`reset role;
    insert into auth.users(id,email,raw_user_meta_data) values
      ('${pic}','source-pic@example.test','{"nickname":"Sourcing PIC"}'),
      ('${other}','source-reader@example.test','{"nickname":"Sourcing Reader"}');
    update public.profiles set role='site_recruiter',site='TEST' where id in ('${pic}','${other}');
    insert into public.requisitions(doc_id,site,position,department,head_count,status,person_in_charge) values
      ('SRC-R1','TEST','Sourcing demonstration · Engineering','Test',3,'ongoing','Sourcing PIC'),
      ('SRC-R2','TEST','Sourcing demonstration · Operations','Test',3,'ongoing','Sourcing PIC'),
      ('SRC-R3','OTHER','Sourcing demonstration · Quality','Test',3,'ongoing','Migration');
    insert into public.position_groups(group_id,group_position) values
      ('SRC-G1','Sourcing demonstration · Engineering'),
      ('SRC-G2','Sourcing demonstration · Operations'),
      ('SRC-G3','Sourcing demonstration · Quality');
    insert into public.document_groups(doc_group_id,doc_id,group_id,group_position) values
      ('SRC-D1','SRC-R1','SRC-G1','Engineering'),('SRC-D2','SRC-R2','SRC-G2','Operations'),
      ('SRC-D3','SRC-R3','SRC-G3','Quality');`);
  await asUser(db, admin);
}

async function action(db, operation, payload) {
  const { rows } = await db.query("select public.app_candidate_action_v1($1,$2::jsonb,$3) result", [operation, payload, randomUUID()]);
  return rows[0].result;
}

async function createExample(db) {
  const first = await action(db, "app_upsert_candidate_profile_v2", {
    mode: "new", name: "Sourcing Demo Candidate", phone_no: "0827150091", channel: "LinkedIn",
    group_id: "SRC-G1", sourcing_type: "passive"
  });
  const second = await action(db, "app_create_candidate_application_v1", {
    candidate_id: first.candidate_id, group_id: "SRC-G2", sourcing_type: "active"
  });
  return { first, second };
}

async function seedPreview(db, root) {
  const schema = file => fs.readFileSync(path.join(root, "supabase", "schemas", file), "utf8");
  // The historical profile rehearsal predates adaptive record page sizes.
  const lists = schema("60_recruitment_list.sql");
  const dispatcherStart = lists.indexOf("create or replace function public.app_recruitment_list_v1(");
  const dispatcherEnd = lists.indexOf("$$;", lists.indexOf("as $$", dispatcherStart) + 5);
  assert.ok(dispatcherStart >= 0 && dispatcherEnd > dispatcherStart);
  await db.exec(lists.slice(dispatcherStart, dispatcherEnd + 3));
  const { rows: pageFunctions } = await db.query(`
    select pg_get_functiondef(p.oid) as definition
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname in (
      'app_recruitment_applications_page_v1', 'app_recruitment_requisitions_page_v1', 'app_recruitment_offers_page_v1'
    )
  `);
  for (const { definition } of pageFunctions) {
    const adaptivePage = definition.replace(/\bp_limit\s+not\s+in\s*\(\s*\d+(?:\s*,\s*\d+)*\s*\)/gi, "(p_limit < 1 or p_limit > 100)");
    if (adaptivePage !== definition) await db.exec(adaptivePage);
  }
  // The older rehearsal also predates the confidential group's reportOnly filter.
  // Every preview group is ordinary. Use the current group-page query for Home.
  await db.exec("alter table public.position_groups add column if not exists is_secret boolean not null default false");
  const groupsStart = lists.indexOf("create or replace function public.app_recruitment_groups_page_v1(");
  const groupsEnd = lists.indexOf("$$;", lists.indexOf("as $$", groupsStart) + 5);
  assert.ok(groupsStart >= 0 && groupsEnd > groupsStart);
  await db.exec(lists.slice(groupsStart, groupsEnd + 3));
  // The preview has an empty notification inbox. Only its table and read policy are needed.
  const notifications = schema("66_recruitment_notifications.sql").split("create or replace function app_private.notification_assigned_recruiter_v1(")[0];
  await db.exec(notifications.replace(/create extension if not exists pg_cron[^;]*;/i, ""));
  await insertFixtureGroups(db);
  await createExample(db);
  const hire = await action(db, "app_upsert_candidate_profile_v2", {
    mode: "new", name: "Preview New Hire", group_id: "SRC-G2", sourcing_type: "passive"
  });
  await db.exec("reset role");
  await db.query("select set_config('app.application_id',$1,false)", [hire.application_id]);
  await db.query("insert into public.offers(candidate_id,doc_id,application_id,accepted_date,first_working_date) values($1,'SRC-R2',$2,current_date-3,current_date-1)", [hire.candidate_id, hire.application_id]);
  await db.exec("select set_config('app.application_id','',false)");
  await db.exec("insert into public.sourcing_weekly_updates(group_id,week_start,channel_linkedin,applicants_linkedin) values('SRC-G1',current_date-((extract(dow from current_date)::int+1)%7),true,3)");
  await asUser(db, admin);
}

async function applyMigration(db, root) {
  await db.exec("reset role");
  const folder = path.join(root, "supabase", "migrations");
  const before = await db.query("select to_jsonb(a) row from public.candidate_applications a order by application_id");
  const migration = fs.readdirSync(folder).find(name => name.endsWith("_application_sourcing_type.sql"));
  assert.ok(migration, "Sourcing migration exists");
  await db.exec(fs.readFileSync(path.join(folder, migration), "utf8"));
  const after = await db.query("select to_jsonb(a)-'sourcing_type' row,sourcing_type from public.candidate_applications a order by application_id");
  assert.deepEqual(after.rows.map(({row}) => ({row})), before.rows, "Legacy fields and timestamps are preserved");
  assert.ok(after.rows.length && after.rows.every(row => row.sourcing_type === null), "Legacy application sourcing starts NULL");
  await db.exec(fs.readFileSync(path.join(folder, "20261201093721_edit_candidate_application.sql"), "utf8"));
}

async function verify(db) {
  await insertFixtureGroups(db);
  const before = (await db.query("select count(*)::int n from public.candidates")).rows[0].n;
  await assert.rejects(action(db, "app_upsert_candidate_profile_v2", { mode: "new", name: "Rollback example", group_id: "SRC-G1" }), /APPLICATION_SOURCING_TYPE_REQUIRED/);
  assert.equal((await db.query("select count(*)::int n from public.candidates")).rows[0].n, before, "Invalid combined creation must roll back the profile");
  const pool = await action(db, "app_upsert_candidate_profile_v2", { mode: "new", name: "Example talent pool" });
  assert.equal(pool.action_result.applications.length, 0);
  for (const invalid of [undefined, null, "other"]) {
    await assert.rejects(action(db, "app_create_candidate_application_v1", {
      candidate_id: pool.candidate_id, group_id: "SRC-G1", sourcing_type: invalid
    }), /APPLICATION_SOURCING_TYPE_REQUIRED/);
  }
  const { first, second } = await createExample(db);
  assert.equal(first.action_result.applications[0].sourcing_type, "passive");
  const secondApplication = second.action_result.applications.find(row => row.application_id === second.application_id);
  assert.equal(secondApplication.sourcing_type, "active");
  assert.equal(second.action_result.history.find(row => row.application_id === second.application_id).recruitment_process, "Phone Screen");

  const correction = { candidate_id: first.candidate_id, application_id: first.application_id, expected_version: first.action_result.applications[0].version, sourcing_type: "active" };
  for (const user of [viewer, other]) {
    await asUser(db, user);
    await assert.rejects(action(db, "app_edit_candidate_application_v1", correction), /APPLICATION_NOT_AUTHORIZED|Recruitment write role/i);
  }
  await asUser(db, pic);
  const corrected = await action(db, "app_edit_candidate_application_v1", correction);
  assert.deepEqual(corrected.action_result.effects.sort(), ["audit", "detail", "records"]);
  assert.equal(corrected.action_result.applications[0].sourcing_type, "active");
  await assert.rejects(action(db, "app_edit_candidate_application_v1", correction), /APPLICATION_STALE_WRITE/);
  await assert.rejects(action(db, "app_set_application_sourcing_v1", { ...correction, expected_version: corrected.version, sourcing_type: null }), /APPLICATION_SOURCING_TYPE_REQUIRED/);

  await asUser(db, admin);
  const audit = await db.query(`select old_data->>'sourcing_type' old_type,new_data->>'sourcing_type' new_type,changed_by
    from public.change_logs where action='application:sourcing' and new_data->>'application_id'=$1`, [first.application_id]);
  assert.deepEqual(audit.rows, [{old_type: "passive", new_type: "active", changed_by: pic}]);

  await asUser(db, pic);
  const transfer = {
    candidate_id: first.candidate_id, application_id: first.application_id, expected_version: corrected.version,
    group_id: "SRC-G3", reason: "Sourcing rehearsal", sourcing_type: "passive"
  };
  await assert.rejects(action(db, "app_edit_candidate_application_v1", { ...transfer, group_id: "SRC-G2" }), /APPLICATION_GROUP_ALREADY_USED/);
  const unchanged = (await db.query("select sourcing_type,group_id,version from public.candidate_applications where application_id=$1", [first.application_id])).rows[0];
  assert.deepEqual(unchanged, { sourcing_type: "active", group_id: "SRC-G1", version: corrected.version });
  const transferred = await action(db, "app_edit_candidate_application_v1", transfer);
  assert.equal(transferred.application_id, first.application_id);
  assert.equal(transferred.version, corrected.version + 1);
  assert.deepEqual(transferred.action_result.removed_applications, [first.application_id], "PIC loses access after transfer to another site");
  await asUser(db, admin);
  const moved = (await db.query("select sourcing_type,group_id from public.candidate_applications where application_id=$1", [first.application_id])).rows[0];
  assert.deepEqual(moved, { sourcing_type: "passive", group_id: "SRC-G3" });
  const combinedAudit = (await db.query("select old_data,new_data from public.change_logs where entity='candidate_applications' and action='application:reassign' and new_data->>'application_id'=$1 and new_data->>'group_id'='SRC-G3'",[first.application_id])).rows;
  assert.equal(combinedAudit.length, 1);
  assert.equal(combinedAudit[0].old_data.sourcing_type, "active");
  assert.equal(combinedAudit[0].new_data.sourcing_type, "passive");
  const history = await db.query(`select public.app_recruitment_list_v1(
    p_entity=>'pipeline_history',p_search=>'',p_filters=>jsonb_build_object('candidateId',$1::text),
    p_sort=>'log_date',p_direction=>'desc',p_limit=>25) page`, [first.candidate_id]);
  const items = history.rows[0].page.items;
  assert.ok(items.some(row => row.candidate.application_id === first.application_id && row.candidate.sourcing_type === "passive"));
  assert.ok(items.some(row => row.candidate.application_id === second.application_id && row.candidate.sourcing_type === "active"));

  await db.exec("reset role");
  await db.query("update public.candidate_applications set state='closed',closure_reason='sourcing_test',closed_at=now() where application_id=$1", [second.application_id]);
  await assert.rejects(db.query("update public.candidate_applications set sourcing_type='other' where application_id=$1", [second.application_id]), /candidate_applications_sourcing_type_check/);
  await asUser(db, pic);
  const closed = await action(db, "app_edit_candidate_application_v1", {
    candidate_id: second.candidate_id, application_id: second.application_id, expected_version: secondApplication.version,
    sourcing_type: "passive"
  });
  assert.equal(closed.action_result.applications[0].state, "closed");
  assert.equal(closed.action_result.applications[0].sourcing_type, "passive");
  await asUser(db, admin);
  const { rows: [legacy] } = await db.query("select candidate_id,application_id,version from public.candidate_applications where candidate_id='TEST-C1' and sourcing_type is null order by created_at limit 1");
  const groupOnly = await action(db, "app_edit_candidate_application_v1", {
    candidate_id: legacy.candidate_id, application_id: legacy.application_id, expected_version: legacy.version,
    group_id: "SRC-G1", reason: "Move the legacy application"
  });
  assert.equal(groupOnly.action_result.applications[0].sourcing_type, null);
  const classified = await action(db, "app_edit_candidate_application_v1", {
    candidate_id: legacy.candidate_id, application_id: legacy.application_id, expected_version: groupOnly.version, sourcing_type: "passive"
  });
  assert.equal(classified.action_result.applications[0].sourcing_type, "passive");
  await db.exec("reset role; set role anon");
  await assert.rejects(action(db, "app_edit_candidate_application_v1", correction), /permission denied/);
  await db.exec("reset role");
  console.log("Application sourcing migration, creation, correction, audit, authorization, and transfer assertions passed.");
}

module.exports = { admin, applyMigration, seedPreview, verify };
