create or replace function app_private.transfer_candidate_application(payload jsonb,p_sourcing_type text) returns jsonb language plpgsql security definer set search_path=public,app_private as $$
declare v_id uuid:=app_private.resolve_application(payload); v_group text:=nullif(payload->>'group_id',''); v_reason text:=nullif(btrim(payload->>'reason'),''); v_row public.candidate_applications%rowtype; v_source_site text; v_destination_site text;
begin
  select * into v_row from public.candidate_applications where application_id=v_id for update;
  if not found or not app_private.can_manage_application(v_id) then raise exception 'APPLICATION_NOT_AUTHORIZED'; end if;
  if v_row.state<>'active' then raise exception 'APPLICATION_CLOSED'; end if;
  if nullif(payload->>'expected_version','')::integer is distinct from v_row.version then raise exception 'APPLICATION_STALE_WRITE: Refresh before reassigning.'; end if;
  if v_reason is null or v_group is null or v_group=v_row.group_id then raise exception 'APPLICATION_TRANSFER_INVALID: Choose another group and enter a reason.'; end if;
  perform 1 from public.candidates where candidate_id=v_row.candidate_id for update;
  perform app_private.assert_application_destination(v_row.candidate_id,v_group);
  select min(r.site) into v_source_site from public.document_groups dg join public.requisitions r on r.doc_id=dg.doc_id where dg.group_id=v_row.group_id;
  select min(r.site) into v_destination_site from public.document_groups dg join public.requisitions r on r.doc_id=dg.doc_id where dg.group_id=v_group;
  if exists(select 1 from app_private.candidate_group_journey_claims where candidate_id=v_row.candidate_id and group_id=v_group and application_id<>v_id) then raise exception 'APPLICATION_GROUP_ALREADY_USED'; end if;
  if exists(select 1 from public.offers where candidate_id=v_row.candidate_id and accepted_date is not null and start_confirmation is distinct from 'did_not_start') then raise exception 'APPLICATION_ACCEPTED_OFFER_BLOCKS_TRANSFER'; end if;
  if exists(select 1 from public.interview_meetings m join public.recruitment_logs l on l.stage_instance_id=m.stage_instance_id where l.application_id=v_id and m.status in ('creating','scheduled','rescheduling','cancelling')) then raise exception 'APPLICATION_MEETING_REQUIRES_RESOLUTION: Resolve the scheduled Teams meeting before reassignment.'; end if;
  perform set_config('app.action','application:reassign',true);
  update public.candidate_application_assignments set ended_at=now() where application_id=v_id and ended_at is null;
  insert into public.candidate_application_assignments(application_id,group_id,from_group_id,actor_id,reason) values(v_id,v_group,v_row.group_id,auth.uid(),v_reason);
  update public.candidate_applications set group_id=v_group,sourcing_type=coalesce(p_sourcing_type,v_row.sourcing_type),version=version+1,updated_at=now() where application_id=v_id;
  update public.candidates set group_id=case when (select count(*) from public.candidate_applications where candidate_id=v_row.candidate_id)=1 then v_group else null end,doc_group_id=null,updated_at=now() where candidate_id=v_row.candidate_id;
  return jsonb_build_object('ok',true,'id',v_row.candidate_id,'application_id',v_id,'version',v_row.version+1);
end $$;

create or replace function public.app_transfer_candidate_application_v1(payload jsonb) returns jsonb
language sql security definer set search_path='' as $$
  select app_private.transfer_candidate_application(payload,null)
$$;

create or replace function app_private.edit_candidate_application(payload jsonb) returns jsonb
language plpgsql security definer set search_path='' as $$
begin
  if nullif(payload->>'candidate_id','') is null or nullif(payload->>'application_id','') is null then
    raise exception 'APPLICATION_SELECTION_REQUIRED';
  end if;
  if payload ? 'sourcing_type' and not coalesce(payload->>'sourcing_type' in ('passive','active'),false) then
    raise exception 'APPLICATION_SOURCING_TYPE_REQUIRED';
  end if;
  if payload ? 'group_id' then
    return app_private.transfer_candidate_application(payload,payload->>'sourcing_type');
  end if;
  return app_private.set_application_sourcing_v1(payload);
end $$;
revoke all on function app_private.transfer_candidate_application(jsonb,text),app_private.edit_candidate_application(jsonb) from public,anon,authenticated;
grant execute on function app_private.edit_candidate_application(jsonb) to authenticated;

create or replace function public.app_candidate_action_v1(p_operation text,p_payload jsonb,p_request_id uuid) returns jsonb
language plpgsql security invoker set search_path='' as $$
declare
 v_result jsonb; v_candidate text:=nullif(p_payload->>'candidate_id','');
 v_ids uuid[]; v_before_ids uuid[]; v_source_groups text[]; v_source_stages text[]; v_source_docs text[]; v_removed uuid[];
 v_projection jsonb; v_cards jsonb; v_apps jsonb; v_logs jsonb; v_assignments jsonb; v_notes jsonb; v_references jsonb;
 v_effects text[];
begin
 if auth.uid() is null or not app_private.is_recruitment_reader() then raise exception 'RECRUITMENT_READ_NOT_AUTHORIZED'; end if;
 if p_request_id is null or p_payload is null or jsonb_typeof(p_payload)<>'object' then raise exception 'CANDIDATE_ACTION_INVALID'; end if;
 if p_operation not in ('app_start_pipeline_stage_v2','app_update_pipeline_pending_v2','app_complete_pipeline_stage_v2','app_pass_pipeline_jump_v2','app_correct_pipeline_stage_record_v3','app_upsert_candidate_profile_v2','app_upsert_candidate_note_v2','app_create_candidate_application_v1','app_transfer_candidate_application_v1','app_set_application_sourcing_v1','app_edit_candidate_application_v1') then raise exception 'CANDIDATE_ACTION_OPERATION_INVALID'; end if;
 if v_candidate is null and nullif(p_payload->>'application_id','') is not null then
  select candidate_id into v_candidate from public.candidate_applications where application_id=(p_payload->>'application_id')::uuid;
 end if;
 select coalesce(array_agg(application_id),'{}'),coalesce(array_agg(distinct group_id),'{}') into v_before_ids,v_source_groups
 from public.candidate_applications where candidate_id=v_candidate and (nullif(p_payload->>'application_id','') is null or application_id=(p_payload->>'application_id')::uuid)
 and app_private.can_read_application(application_id);
 select coalesce(array_agg(distinct d.doc_id),'{}') into v_source_docs from public.document_groups d where d.group_id=any(v_source_groups);
 select coalesce(array_agg(distinct coalesce(lat.recruitment_process,'No activity')),'{}') into v_source_stages
 from unnest(v_before_ids) id left join lateral (
 select recruitment_process from public.recruitment_logs l where l.application_id=id and l.superseded_at is null and l.superseded_by_stage_instance_id is null
 order by case l.recruitment_process when 'Phone Screen' then 1 when 'HR Interview' then 2 when 'Line Interview' then 3 when 'Test' then 4 when 'Reference Check' then 5 when 'Offer' then 6 else 0 end desc,l.round desc,l.log_id desc limit 1
 ) lat on true;
 case p_operation
 when 'app_start_pipeline_stage_v2' then v_result:=public.app_start_pipeline_stage_v2(p_payload);
 when 'app_update_pipeline_pending_v2' then v_result:=public.app_update_pipeline_pending_v2(p_payload);
 when 'app_complete_pipeline_stage_v2' then v_result:=public.app_complete_pipeline_stage_v2(p_payload);
 when 'app_pass_pipeline_jump_v2' then v_result:=public.app_pass_pipeline_jump_v2(p_payload);
 when 'app_correct_pipeline_stage_record_v3' then v_result:=public.app_correct_pipeline_stage_record_v3(p_payload);
 when 'app_upsert_candidate_profile_v2' then v_result:=public.app_upsert_candidate_profile_v2(p_payload);
 when 'app_upsert_candidate_note_v2' then v_result:=public.app_upsert_candidate_note_v2(p_payload);
 when 'app_create_candidate_application_v1' then v_result:=public.app_create_candidate_application_v1(p_payload);
 when 'app_transfer_candidate_application_v1' then v_result:=public.app_transfer_candidate_application_v1(p_payload);
 when 'app_set_application_sourcing_v1' then v_result:=app_private.set_application_sourcing_v1(p_payload);
 when 'app_edit_candidate_application_v1' then v_result:=app_private.edit_candidate_application(p_payload);
 else raise exception 'CANDIDATE_ACTION_OPERATION_INVALID'; end case;
 if coalesce((v_result->>'ok')::boolean,false) is not true or v_result ? 'error' then return v_result; end if;
 v_candidate:=coalesce(v_result->>'candidate_id',v_candidate,v_result->>'id');
 select coalesce(array_agg(distinct id),'{}') into v_ids from (
  select unnest(v_before_ids) id union select nullif(v_result->>'application_id','')::uuid
  union select application_id from public.candidate_applications where candidate_id=v_candidate and p_operation in ('app_upsert_candidate_profile_v2','app_upsert_candidate_note_v2') and app_private.can_read_application(application_id)
 ) ids where id is not null;
 select coalesce(array_agg(id),'{}') into v_removed from unnest(v_ids) id where not app_private.can_read_application(id);
 v_projection:=public.app_candidate_profile_detail_v1(v_candidate);
 v_cards:=app_private.candidate_action_cards_v1(v_ids);
 select coalesce(jsonb_agg(to_jsonb(a)),'[]') into v_apps from public.candidate_applications a where application_id=any(v_ids) and app_private.can_read_application(application_id);
 select coalesce(jsonb_agg(to_jsonb(l)),'[]') into v_logs from public.recruitment_logs l where application_id=any(v_ids) and app_private.can_read_application(application_id);
 select coalesce(jsonb_agg(to_jsonb(a)),'[]') into v_assignments from public.candidate_application_assignments a where application_id=any(v_ids) and app_private.can_read_application(application_id);
 select coalesce(jsonb_agg(to_jsonb(n)),'[]') into v_notes from public.candidate_notes n where candidate_id=v_candidate and app_private.can_read_candidate(v_candidate);
 select coalesce(jsonb_agg(to_jsonb(r)),'[]') into v_references from public.candidate_references r where candidate_id=v_candidate and app_private.can_read_candidate(v_candidate);
 v_effects:=case
 when p_operation='app_upsert_candidate_note_v2' then array['detail','audit']
 when p_operation='app_set_application_sourcing_v1' or (p_operation='app_edit_candidate_application_v1' and not p_payload ? 'group_id') then array['records','detail','audit']
 when p_operation='app_upsert_candidate_profile_v2' and nullif(v_result->>'application_id','') is null then array['registry','records','detail','audit']
 when p_operation='app_update_pipeline_pending_v2' then array['records','detail','calendar','metrics','audit']
 else array['records','detail','counts','summary','calendar','reports','audit'] end;
 return v_result||jsonb_build_object('action_result',jsonb_build_object('version',1,'request_id',p_request_id,'operation',p_operation,'candidate_id',v_candidate,
  'application_ids',v_ids,'context',jsonb_build_object(
 'groups',(select coalesce(jsonb_agg(to_jsonb(g)),'[]') from public.position_groups g where exists(select 1 from jsonb_array_elements(v_apps) a where a->>'group_id'=g.group_id)),
 'links',(select coalesce(jsonb_agg(to_jsonb(d)),'[]') from public.document_groups d where exists(select 1 from jsonb_array_elements(v_apps) a where a->>'group_id'=d.group_id)),
 'requisitions',(select coalesce(jsonb_agg(to_jsonb(r)),'[]') from public.requisitions r where exists(select 1 from public.document_groups d where d.doc_id=r.doc_id and exists(select 1 from jsonb_array_elements(v_apps) a where a->>'group_id'=d.group_id)))),
 'profile',v_projection,'cards',v_cards,'applications',v_apps,'history',v_logs,'assignments',v_assignments,'notes',v_notes,'references',v_references,
  'removed_applications',v_removed,'source_docs',v_source_docs,'source_stages',v_source_stages,'source_groups',v_source_groups,'groups',(select coalesce(jsonb_agg(distinct a->>'group_id'),'[]') from jsonb_array_elements(v_apps) a),'effects',v_effects));
end; $$;
revoke all on function public.app_candidate_action_v1(text,jsonb,uuid) from public,anon;
grant execute on function public.app_candidate_action_v1(text,jsonb,uuid) to authenticated;
