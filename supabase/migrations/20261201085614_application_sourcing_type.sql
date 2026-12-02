-- Add application sourcing without rewriting existing records.
alter table public.candidate_applications
  add column sourcing_type text
  constraint candidate_applications_sourcing_type_check check (sourcing_type in ('passive','active'));

create or replace function public.app_create_candidate_application_v1(payload jsonb) returns jsonb language plpgsql security definer set search_path=public,app_private as $$
declare v_candidate text:=nullif(payload->>'candidate_id',''); v_group text:=nullif(payload->>'group_id',''); v_id uuid; v_date date:=coalesce(nullif(payload->>'opened_date','')::date,(now() at time zone 'Asia/Bangkok')::date);
begin
  perform app_private.assert_recruitment_writer();
  if not app_private.can_match_candidate(v_candidate) then raise exception 'APPLICATION_NOT_AUTHORIZED'; end if;
  perform 1 from public.candidates where candidate_id=v_candidate for update;
  perform app_private.assert_application_destination(v_candidate,v_group);
  if not coalesce(payload->>'sourcing_type' in ('passive','active'),false) then
    raise exception 'APPLICATION_SOURCING_TYPE_REQUIRED';
  end if;
  if v_date>(now() at time zone 'Asia/Bangkok')::date then raise exception 'PIPELINE_DATE_ORDER'; end if;
  if exists(select 1 from app_private.candidate_group_journey_claims where candidate_id=v_candidate and group_id=v_group) then raise exception 'APPLICATION_GROUP_ALREADY_USED'; end if;
  perform set_config('app.action','application:create',true);
  insert into public.candidate_applications(candidate_id,group_id,created_by,sourcing_type)
    values(v_candidate,v_group,auth.uid(),payload->>'sourcing_type') returning application_id into v_id;
  insert into public.candidate_application_assignments(application_id,group_id,actor_id) values(v_id,v_group,auth.uid());
  perform set_config('app.application_id',v_id::text,true);
  insert into public.recruitment_logs(application_id,candidate_id,log_date,recruitment_process,round,result,remark,record_origin)
    values(v_id,v_candidate,v_date,'Phone Screen',1,null,'Initial pending phone screening','auto');
  -- Legacy anchors remain usable only while exactly one journey exists.
  update public.candidates set group_id=case when (select count(*) from public.candidate_applications where candidate_id=v_candidate)=1 then v_group else null end,doc_group_id=null,updated_at=now() where candidate_id=v_candidate;
  return jsonb_build_object('ok',true,'id',v_candidate,'candidate_id',v_candidate,'application_id',v_id);
end $$;

create or replace function app_private.set_application_sourcing_v1(payload jsonb) returns jsonb
language plpgsql security definer set search_path='' as $$
declare
  v_id uuid := nullif(payload->>'application_id','')::uuid;
  v_type text := payload->>'sourcing_type';
  v_row public.candidate_applications%rowtype;
begin
  perform app_private.assert_recruitment_writer();
  if v_id is null or not app_private.can_manage_application(v_id) then
    raise exception 'APPLICATION_NOT_AUTHORIZED';
  end if;

  select * into v_row from public.candidate_applications where application_id=v_id for update;
  if not found or not app_private.can_manage_application(v_id) then
    raise exception 'APPLICATION_NOT_AUTHORIZED';
  end if;
  if nullif(payload->>'candidate_id','') is distinct from v_row.candidate_id then
    raise exception 'APPLICATION_CANDIDATE_MISMATCH';
  end if;
  if nullif(payload->>'expected_version','')::integer is distinct from v_row.version then
    raise exception 'APPLICATION_STALE_WRITE';
  end if;
  if not coalesce(v_type in ('passive','active'),false) then
    raise exception 'APPLICATION_SOURCING_TYPE_REQUIRED';
  end if;

  if v_row.sourcing_type is distinct from v_type then
    perform set_config('app.action','application:sourcing',true);
    update public.candidate_applications
      set sourcing_type=v_type,version=version+1,updated_at=now()
      where application_id=v_id returning * into v_row;
  end if;
  return jsonb_build_object('ok',true,'id',v_row.candidate_id,'candidate_id',v_row.candidate_id,
    'application_id',v_id,'version',v_row.version);
end $$;
revoke all on function app_private.set_application_sourcing_v1(jsonb) from public,anon,authenticated;
grant execute on function app_private.set_application_sourcing_v1(jsonb) to authenticated;

create or replace function public.app_upsert_candidate_profile_v2(payload jsonb) returns jsonb language plpgsql security definer set search_path=public,app_private as $$
declare v_id text:=nullif(payload->>'candidate_id',''); v_mode text:=coalesce(payload->>'mode','new'); v_previous public.candidates%rowtype;
 v_home text; v_creator uuid:=auth.uid(); v_owner uuid:=auth.uid(); v_phone text:=nullif(btrim(payload->>'phone_no'),''); v_email text:=nullif(btrim(payload->>'email'),''); v_matches jsonb; v_result jsonb; v_ref jsonb; v_note public.candidate_notes%rowtype;
begin
 perform app_private.assert_recruitment_writer();
 if v_mode not in ('new','change') then raise exception 'PROFILE_MODE_INVALID'; end if;
 if v_mode='change' then
  if not app_private.can_manage_candidate(v_id) then raise exception 'PROFILE_NOT_AUTHORIZED'; end if;
  select * into v_previous from public.candidates where candidate_id=v_id for update;
  v_home:=v_previous.home_site;v_creator:=v_previous.created_by;v_owner:=v_previous.responsible_recruiter_id;
 else
  v_id:=app_private.next_app_id('candidates','CAN');
  if app_private.current_app_role()='site_recruiter' then
   v_home:=nullif(btrim(app_private.current_profile_site()),'');
   if v_home is null then raise exception 'PROFILE_ACCOUNT_SITE_REQUIRED: Ask an administrator to configure your account site.'; end if;
  end if;
 end if;
 if nullif(btrim(payload->>'name'),'') is null then raise exception 'PROFILE_REQUIRED: Candidate name is required.'; end if;
 if (v_mode='change' and v_phone is null) or (v_phone is not null and v_phone !~ '^0[0-9]{9}$') then raise exception 'CANDIDATE_PHONE_INVALID'; end if;
 if v_email is not null and v_email !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$' then raise exception 'CANDIDATE_EMAIL_INVALID'; end if;
 if nullif(payload->>'first_contact_date','')::date>(now() at time zone 'Asia/Bangkok')::date then raise exception 'PIPELINE_DATE_ORDER'; end if;
 v_matches:=public.app_candidate_duplicate_matches_v1(payload||jsonb_build_object('candidate_id',case when v_mode='change' then v_id end));
 if jsonb_array_length(v_matches)>0 and not(coalesce(payload->'duplicate_review'->'matches','null'::jsonb)=v_matches and coalesce(payload->'duplicate_review'->>'phone','')=coalesce(v_phone,'') and coalesce(payload->'duplicate_review'->>'email','')=coalesce(lower(v_email),'')) then
  raise exception 'PROFILE_DUPLICATE_REVIEW_REQUIRED' using detail=jsonb_build_object('code','PROFILE_DUPLICATE_REVIEW_REQUIRED','matches',v_matches)::text;
 end if;
 perform set_config('app.action','candidate-profile:'||v_mode,true);
 insert into public.candidates(candidate_id,created_by,name,nickname,phone_no,email,home_site,responsible_recruiter_id,position_interests,channel,ref_name,first_contact_date,candidate_folder_url)
 values(v_id,v_creator,btrim(payload->>'name'),nullif(btrim(payload->>'nickname'),''),v_phone,v_email,v_home,v_owner,nullif(btrim(payload->>'position_interests'),''),nullif(payload->>'channel',''),nullif(payload->>'ref_name',''),nullif(payload->>'first_contact_date','')::date,nullif(payload->>'candidate_folder_url',''))
 on conflict(candidate_id) do update set name=excluded.name,nickname=excluded.nickname,phone_no=excluded.phone_no,email=excluded.email,position_interests=excluded.position_interests,channel=excluded.channel,ref_name=excluded.ref_name,first_contact_date=excluded.first_contact_date,candidate_folder_url=excluded.candidate_folder_url;
 if payload ? 'note' then
  select * into v_note from public.candidate_notes where candidate_id=v_id;
  if nullif(btrim(payload->>'note'),'') is distinct from v_note.body then
   perform public.app_upsert_candidate_note_v2(jsonb_build_object('candidate_id',v_id,'body',payload->>'note','expected_note_id',payload->>'expected_note_id','expected_version',payload->>'expected_note_version'));
  end if;
 end if;
 for v_ref in select value from jsonb_array_elements(coalesce(payload->'references','[]'::jsonb)) loop
  perform public.app_upsert_candidate_reference_v1(v_ref||jsonb_build_object('candidate_id',v_id));
 end loop;
 v_result:=jsonb_build_object('ok',true,'id',v_id,'candidate_id',v_id);
 if v_mode='new' and nullif(payload->>'group_id','') is not null then
  v_result:=public.app_create_candidate_application_v1(jsonb_build_object('candidate_id',v_id,'group_id',payload->>'group_id','opened_date',payload->>'first_contact_date','sourcing_type',payload->'sourcing_type'));
 end if;
 return v_result;
end $$;

create or replace function public.app_recruitment_history_page_v1(
  p_search text, p_filters jsonb, p_sort text, p_direction text, p_limit integer,
  p_cursor_value jsonb, p_cursor_id text, p_before boolean, p_count_only boolean default false
) returns jsonb
language plpgsql stable security invoker set search_path = '' as $$
declare
  v_search text := lower(case when btrim(coalesce(p_search,'')) ~* '^(CAN|GRP)-[0-9]+$' then upper(split_part(btrim(p_search),'-',1))||'-'||lpad(split_part(btrim(p_search),'-',2),greatest(5,length(split_part(btrim(p_search),'-',2))),'0') else btrim(coalesce(p_search,'')) end);
  v_sort text := coalesce(nullif(p_sort,''),'log_date');
  v_direction text := lower(coalesce(p_direction,'desc'));
  v_show_audit boolean := coalesce((p_filters->>'showAudit')::boolean,false);
  v_cursor text := p_cursor_value #>> '{}';
  v_result jsonb;
begin
  if auth.uid() is null or not app_private.is_recruitment_reader() then raise exception 'RECRUITMENT_READ_NOT_AUTHORIZED'; end if;
  if p_limit is null or p_count_only is null or p_before is null or (p_count_only and p_limit<>0) or (not p_count_only and (p_limit < 1 or p_limit > 100)) then raise exception 'RECRUITMENT_LIST_LIMIT_INVALID'; end if;
  if v_sort not in ('candidate','requisition','site','owner','stage','pending','outcome','date','log_date','log_id') then raise exception 'RECRUITMENT_LIST_SORT_INVALID'; end if;
  if v_direction not in ('asc','desc') then raise exception 'RECRUITMENT_LIST_DIRECTION_INVALID'; end if;
  if jsonb_typeof(coalesce(p_filters,'{}'::jsonb))<>'object' or exists(select 1 from jsonb_object_keys(coalesce(p_filters,'{}'::jsonb)) k where k not in ('showAudit','candidate','candidateId','applicationId','requisition','site','owner','stage','pending','outcome','date','headerSite','headerPic','priorityOnly')) then raise exception 'RECRUITMENT_LIST_FILTER_INVALID'; end if;
  if p_cursor_value is not null and (jsonb_typeof(p_cursor_value)<>'string' or p_cursor_id !~ '^[0-9]+$') then raise exception 'RECRUITMENT_LIST_CURSOR_INVALID'; end if;
  if (p_cursor_value is null) <> (p_cursor_id is null) or (p_before and p_cursor_value is null) then raise exception 'RECRUITMENT_LIST_CURSOR_INVALID'; end if;
  with log_rows as not materialized (
    select l.log_id,l.application_id,l.candidate_id,l.log_date,l.recruitment_process,l.round,l.interviewer,l.result,l.remark,
      l.estimated_action_date,l.created_at,l.updated_at,l.stage_instance_id,l.outcome_date,l.outcome_interviewer,l.outcome_remark,
      l.failure_actor,l.failure_main_reason_id,l.failure_detail_reason_id,l.failure_reason_snapshot,l.outcome_recorded_at,
      l.pending_edited_at,l.pending_edited_by,l.record_origin,l.migration_note,l.superseded_at,l.superseded_by_stage_instance_id,l.superseded_reason,
      a.state as application_state,a.group_id,c.name,c.nickname,c.phone_no,c.email,c.first_contact_date,c.channel,c.updated_at as candidate_updated_at,c.home_site,c.created_by,c.responsible_recruiter_id,c.doc_group_id,c.ref_name,c.candidate_folder_url,
      pg.group_position,coalesce(ctx.doc_ids,'{}'::text[]) doc_ids,coalesce(ctx.sites,'{}'::text[]) sites,coalesce(ctx.owners,'{}'::text[]) owners,
      coalesce(to_char(coalesce(l.outcome_date,l.log_date),'YYYY-MM-DD'),'') as event_date,
      case v_sort
        when 'candidate' then case when c.candidate_id ~* '^CAN-[0-9]+$' then
          lower(split_part(c.candidate_id,'-',1))||'-'||lpad(length(coalesce(nullif(ltrim(split_part(c.candidate_id,'-',2),'0'),''),'0'))::text,20,'0')||'-'||
          coalesce(nullif(ltrim(split_part(c.candidate_id,'-',2),'0'),''),'0')||'-'||lower(c.candidate_id)
          else lower(c.candidate_id) end||'|'||lower(concat_ws(' ',c.name,c.nickname))
        when 'requisition' then lower(concat_ws(' ',pg.group_position,array_to_string(ctx.doc_ids,' ')))
        when 'site' then lower(array_to_string(ctx.sites,' '))
        when 'owner' then lower(array_to_string(ctx.owners,' '))
        when 'stage' then lower(concat_ws(' ',l.recruitment_process,l.round::text))
        when 'pending' then lower(concat_ws(' ',l.log_date,l.estimated_action_date,l.interviewer,l.remark))
        when 'outcome' then lower(concat_ws(' ',case l.result when 1 then 'pass ผ่าน' when 0 then 'fail ไม่ผ่าน' else 'pending รอดำเนินการ' end,l.outcome_date,l.outcome_interviewer,l.failure_reason_snapshot::text,l.outcome_remark))
        when 'log_id' then lpad(l.log_id::text,20,'0')
        else coalesce(to_char(coalesce(l.outcome_date,l.log_date),'YYYY-MM-DD'),'') end as sort_value,
      jsonb_build_object('candidate',jsonb_build_object('candidate_id',c.candidate_id,'name',c.name,'nickname',c.nickname,'phone_no',c.phone_no,'email',c.email,'home_site',c.home_site,
        'created_by',c.created_by,'responsible_recruiter_id',c.responsible_recruiter_id,'doc_group_id',c.doc_group_id,'ref_name',c.ref_name,'candidate_folder_url',c.candidate_folder_url,
        'first_contact_date',c.first_contact_date,'channel',c.channel,'updated_at',c.updated_at,'created_at',a.created_at,
        'application_id',a.application_id,'application_state',a.state,'sourcing_type',a.sourcing_type,'group_id',a.group_id,'doc_ids',coalesce(ctx.doc_ids,'{}'::text[]),
        'doc_id',array_to_string(ctx.doc_ids,', '),'group_position',pg.group_position,'sites',coalesce(ctx.sites,'{}'::text[]),
        'person_in_charges',coalesce(ctx.owners,'{}'::text[]),'site',array_to_string(ctx.sites,', '),'person_in_charge',array_to_string(ctx.owners,', '),
        'latest_process',coalesce(lat.recruitment_process,'No activity'),'latest_result',lat.result,'latest_log_date',lat.log_date,'accepted_date',off.accepted_date),
        'log',jsonb_build_object('application_id',l.application_id,'log_id',l.log_id,'candidate_id',l.candidate_id,'log_date',l.log_date,
        'recruitment_process',l.recruitment_process,'round',l.round,'interviewer',l.interviewer,'result',l.result,'remark',l.remark,
        'estimated_action_date',l.estimated_action_date,'created_at',l.created_at,'updated_at',l.updated_at,'stage_instance_id',l.stage_instance_id,
        'outcome_date',l.outcome_date,'outcome_interviewer',l.outcome_interviewer,'outcome_remark',l.outcome_remark,'failure_actor',l.failure_actor,
        'failure_main_reason_id',l.failure_main_reason_id,'failure_detail_reason_id',l.failure_detail_reason_id,'failure_reason_snapshot',l.failure_reason_snapshot,
        'outcome_recorded_at',l.outcome_recorded_at,'pending_edited_at',l.pending_edited_at,'pending_edited_by',l.pending_edited_by,
        'record_origin',l.record_origin,'migration_note',l.migration_note,'superseded_at',l.superseded_at,
        'superseded_by_stage_instance_id',l.superseded_by_stage_instance_id,'superseded_reason',l.superseded_reason),
        'audit',(l.superseded_at is not null or l.superseded_by_stage_instance_id is not null)) as item
    from public.recruitment_logs l
    join public.candidate_applications a on a.application_id=l.application_id
    join public.candidates c on c.candidate_id=l.candidate_id
    left join public.position_groups pg on pg.group_id=a.group_id
    left join lateral(select array_agg(distinct d.doc_id order by d.doc_id) doc_ids,array_agg(distinct r.site order by r.site) sites,
      array_agg(distinct r.person_in_charge order by r.person_in_charge) filter(where nullif(btrim(r.person_in_charge),'') is not null) owners
      from public.document_groups d join public.requisitions r on r.doc_id=d.doc_id where d.group_id=a.group_id) ctx on true
    left join lateral(select distinct on(ll.application_id) ll.recruitment_process,ll.result,ll.log_date from public.recruitment_logs ll where ll.application_id=a.application_id and ll.superseded_at is null and ll.superseded_by_stage_instance_id is null
      order by ll.application_id,case ll.recruitment_process when 'Phone Screen' then 1 when 'HR Interview' then 2 when 'Line Interview' then 3 when 'Test' then 4 when 'Reference Check' then 5 when 'Offer' then 6 else 0 end desc,ll.round desc,ll.log_id desc) lat on true
    left join lateral(select min(o.accepted_date) accepted_date from public.offers o where o.application_id=a.application_id and o.accepted_date is not null and o.start_confirmation is distinct from 'did_not_start') off on true
    where app_private.can_read_application(a.application_id) and app_private.can_read_candidate(c.candidate_id)
      and (coalesce(p_filters->>'candidateId','')='' or c.candidate_id=p_filters->>'candidateId')
      and (coalesce(p_filters->>'applicationId','')='' or a.application_id::text=p_filters->>'applicationId')
      and (v_show_audit or (l.superseded_at is null and l.superseded_by_stage_instance_id is null))
      and (coalesce(p_filters->>'headerSite','')='' or exists(select 1 from public.document_groups d join public.requisitions r using(doc_id) where d.group_id=a.group_id and r.site=p_filters->>'headerSite'))
      and (coalesce(p_filters->>'headerPic','')='' or exists(select 1 from public.document_groups d join public.requisitions r using(doc_id) where d.group_id=a.group_id and lower(btrim(r.person_in_charge))=lower(btrim(p_filters->>'headerPic'))))
      and (not coalesce((p_filters->>'priorityOnly')::boolean,false) or exists(select 1 from public.document_groups d join public.requisitions r using(doc_id) where d.group_id=a.group_id and r.is_priority))
      and (coalesce(p_filters->>'candidate','')='' or concat_ws(' ',c.candidate_id,
        case when c.candidate_id ~* '^CAN-[0-9]+$' and length(split_part(c.candidate_id,'-',2))<5 then 'CAN-'||lpad(split_part(c.candidate_id,'-',2),5,'0') else upper(c.candidate_id) end,
        c.name,c.nickname) ilike ('%'||(case when btrim(p_filters->>'candidate') ~* '^CAN-[0-9]+$' then 'CAN-'||lpad(split_part(btrim(p_filters->>'candidate'),'-',2),greatest(5,length(split_part(btrim(p_filters->>'candidate'),'-',2))),'0') else p_filters->>'candidate' end)||'%'))
      and (coalesce(p_filters->>'requisition','')='' or concat_ws(' ',pg.group_position,array_to_string(ctx.doc_ids,' '),a.group_id,
        case when a.group_id ~* '^GRP-[0-9]+$' then 'GRP-'||lpad(split_part(a.group_id,'-',2),greatest(5,length(split_part(a.group_id,'-',2))),'0') else a.group_id end) ilike ('%'||(case when btrim(p_filters->>'requisition') ~* '^GRP-[0-9]+$' then 'GRP-'||lpad(split_part(btrim(p_filters->>'requisition'),'-',2),greatest(5,length(split_part(btrim(p_filters->>'requisition'),'-',2))),'0') else p_filters->>'requisition' end)||'%'))
      and (coalesce(p_filters->>'site','')='' or array_to_string(ctx.sites,' ') ilike ('%'||(p_filters->>'site')||'%'))
      and (coalesce(p_filters->>'owner','')='' or array_to_string(ctx.owners,' ') ilike ('%'||(p_filters->>'owner')||'%'))
      and (coalesce(p_filters->>'stage','')='' or concat_ws(' ',l.recruitment_process,l.round::text) ilike ('%'||(p_filters->>'stage')||'%'))
      and (coalesce(p_filters->>'pending','')='' or concat_ws(' ',l.log_date,l.estimated_action_date,l.interviewer,l.remark) ilike ('%'||(p_filters->>'pending')||'%'))
      and (coalesce(p_filters->>'outcome','')='' or (
        case lower(btrim(p_filters->>'outcome'))
          when 'pass' then l.result=1 when 'ผ่าน' then l.result=1
          when 'fail' then l.result=0 when 'ไม่ผ่าน' then l.result=0
          when 'pending' then l.result is null when 'รอดำเนินการ' then l.result is null
          else concat_ws(' ',case l.result when 1 then 'Pass ผ่าน' when 0 then 'Fail ไม่ผ่าน' else 'Pending รอดำเนินการ' end,l.outcome_date,l.outcome_interviewer,l.outcome_remark,l.failure_reason_snapshot::text) ilike ('%'||(p_filters->>'outcome')||'%')
        end))
      and (coalesce(p_filters->>'date','')='' or concat_ws(' ',coalesce(l.outcome_date,l.log_date)::text,to_char(coalesce(l.outcome_date,l.log_date),'DD/MM/YYYY')) ilike ('%'||(p_filters->>'date')||'%'))
      and (v_search='' or concat_ws(' ',c.candidate_id,
        case when c.candidate_id ~* '^CAN-[0-9]+$' and length(split_part(c.candidate_id,'-',2))<5 then 'CAN-'||lpad(split_part(c.candidate_id,'-',2),5,'0') else upper(c.candidate_id) end,
        c.name,c.nickname,l.recruitment_process,l.round,l.log_date,l.estimated_action_date,l.interviewer,l.remark,
        case l.result when 1 then 'Pass ผ่าน' when 0 then 'Fail ไม่ผ่าน' else 'Pending รอดำเนินการ' end,l.outcome_date,l.outcome_interviewer,l.outcome_remark,l.failure_reason_snapshot::text,
        a.group_id,case when a.group_id ~* '^GRP-[0-9]+$' then 'GRP-'||lpad(split_part(a.group_id,'-',2),greatest(5,length(split_part(a.group_id,'-',2))),'0') else a.group_id end,
        pg.group_position,ctx.doc_ids::text,ctx.sites::text,ctx.owners::text) ilike '%'||v_search||'%')
  ), filtered as (
    select * from log_rows r where p_cursor_value is null or
      (not p_before and ((v_direction='desc' and (r.sort_value<v_cursor or (r.sort_value=v_cursor and r.log_id>p_cursor_id::bigint))) or (v_direction='asc' and (r.sort_value>v_cursor or (r.sort_value=v_cursor and r.log_id>p_cursor_id::bigint)))) or
      (p_before and ((v_direction='desc' and (r.sort_value>v_cursor or (r.sort_value=v_cursor and r.log_id<p_cursor_id::bigint))) or (v_direction='asc' and (r.sort_value<v_cursor or (r.sort_value=v_cursor and r.log_id<p_cursor_id::bigint))))))
  ), counted as(select count(*)::integer total_count from log_rows where p_limit=0), page_raw as (
    select * from filtered order by case when not p_before and v_direction='desc' then sort_value end desc,case when not p_before and v_direction='asc' then sort_value end asc,
      case when p_before and v_direction='desc' then sort_value end asc,case when p_before and v_direction='asc' then sort_value end desc,
      case when p_before then log_id end desc,case when not p_before then log_id end asc limit p_limit+1
  ), page_rows as(select * from page_raw order by case when not p_before and v_direction='desc' then sort_value end desc,case when not p_before and v_direction='asc' then sort_value end asc,case when p_before and v_direction='desc' then sort_value end asc,case when p_before and v_direction='asc' then sort_value end desc,case when p_before then log_id end desc,case when not p_before then log_id end asc limit p_limit), edges as(
    select (array_agg(sort_value order by case when v_direction='desc' then sort_value end desc,case when v_direction='asc' then sort_value end asc,log_id asc))[1] first_sort,
      (array_agg(log_id order by case when v_direction='desc' then sort_value end desc,case when v_direction='asc' then sort_value end asc,log_id asc))[1] first_id,
      (array_agg(sort_value order by case when v_direction='desc' then sort_value end asc,case when v_direction='asc' then sort_value end desc,log_id desc))[1] last_sort,
      (array_agg(log_id order by case when v_direction='desc' then sort_value end asc,case when v_direction='asc' then sort_value end desc,log_id desc))[1] last_id from page_rows
  ), page_info as(select count(*)>p_limit has_extra from page_raw
  ) select jsonb_build_object('items',coalesce((select jsonb_agg(item order by case when v_direction='desc' then sort_value end desc,case when v_direction='asc' then sort_value end asc,log_id asc) from page_rows),'[]'::jsonb),
      'total_count',case when p_limit=0 then (select total_count from counted) else null end,
      'has_more',case when p_before then exists(select 1 from page_rows) else page_info.has_extra end,
      'has_more_before',case when p_before then page_info.has_extra else p_cursor_value is not null and exists(select 1 from page_rows) end,
      'next_cursor',case when (case when p_before then exists(select 1 from page_rows) else page_info.has_extra end) then jsonb_build_object('value',to_jsonb(edges.last_sort),'id',edges.last_id::text) else null end,
      'previous_cursor',case when (case when p_before then page_info.has_extra else p_cursor_value is not null and exists(select 1 from page_rows) end) then jsonb_build_object('value',to_jsonb(edges.first_sort),'id',edges.first_id::text) else null end)
    into v_result from edges cross join page_info;
  return v_result;
end; $$;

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
 if p_operation not in ('app_start_pipeline_stage_v2','app_update_pipeline_pending_v2','app_complete_pipeline_stage_v2','app_pass_pipeline_jump_v2','app_correct_pipeline_stage_record_v3','app_upsert_candidate_profile_v2','app_upsert_candidate_note_v2','app_create_candidate_application_v1','app_transfer_candidate_application_v1','app_set_application_sourcing_v1') then raise exception 'CANDIDATE_ACTION_OPERATION_INVALID'; end if;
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
 when p_operation='app_set_application_sourcing_v1' then array['records','detail','audit']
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
