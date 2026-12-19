-- Shared application ratings and reasoned Pipeline stage returns.

alter table public.candidate_applications add column rating smallint constraint candidate_applications_rating_check check (rating between 1 and 5);
alter table public.recruitment_logs
  add column pipeline_reversed boolean not null default false,
  add column pipeline_returned_at timestamptz,
  add column pipeline_returned_by uuid references auth.users(id) on delete set null,
  add column pipeline_return_from text,
  add column pipeline_return_kind text check (pipeline_return_kind in ('move_back','restore'));

create or replace view app_private.report_candidate_applications with (security_invoker=true) as
  select a.* from public.candidate_applications a join public.position_groups g using(group_id) where not g.is_secret;
create or replace view app_private.report_recruitment_logs with (security_invoker=true) as
  select l.* from public.recruitment_logs l where app_private.report_application(l.application_id);

create or replace function app_private.derive_pipeline_pending_date() returns trigger language plpgsql security definer set search_path = public, app_private as $$
declare v_first date; v_previous date; v_has_previous boolean;
begin
  if new.superseded_at is not null then return new; end if;
  if new.pipeline_returned_at is not null then
    new.log_date := (new.pipeline_returned_at at time zone 'Asia/Bangkok')::date;
    return new;
  end if;
  if new.record_origin = 'correction' and app_private.is_system_admin() then
    if new.estimated_action_date is not null and new.estimated_action_date < new.log_date then raise exception 'PIPELINE_ESTIMATED_DATE_ORDER: Estimated action date cannot precede the corrected Pending date.'; end if;
    return new;
  end if;
  select exists(select 1 from public.recruitment_logs l where l.application_id = new.application_id and l.superseded_at is null and l.log_id is distinct from new.log_id) into v_has_previous;
  if new.recruitment_process='Phone Screen' then
    -- A fresh application has its own entry date; shared profile outreach is not its stage entry.
    if tg_op='UPDATE' then new.log_date:=old.log_date;
    else new.log_date:=coalesce(new.log_date,(now() at time zone 'Asia/Bangkok')::date); end if;
  else
    select l.outcome_date into v_previous from public.recruitment_logs l where l.application_id = new.application_id and l.superseded_at is null and l.result = 1 and (app_private.pipeline_stage_index(l.recruitment_process) < app_private.pipeline_stage_index(new.recruitment_process) or (l.recruitment_process in ('Line Interview', 'Test') and l.recruitment_process = new.recruitment_process and l.round < new.round)) order by app_private.pipeline_stage_index(l.recruitment_process) desc, l.round desc, l.log_id desc limit 1;
    if v_previous is null then raise exception 'PIPELINE_DATE_ORDER: Pending date must derive from the previous passed Outcome.'; end if;
    new.log_date := v_previous;
  end if;
  if new.estimated_action_date is not null and new.estimated_action_date < new.log_date then raise exception 'PIPELINE_ESTIMATED_DATE_ORDER: Estimated action date cannot precede the derived Pending date.'; end if;
  return new;
end;
$$;

create or replace function app_private.set_application_rating(payload jsonb) returns jsonb
language plpgsql security definer set search_path='' as $$
declare
  v_id uuid := (payload->>'application_id')::uuid;
  v_rating smallint := (payload->>'rating')::smallint;
  v_current public.candidate_applications%rowtype;
begin
  if auth.uid() is null or app_private.can_manage_application(v_id) is not true then
    raise exception 'APPLICATION_WRITE_NOT_AUTHORIZED';
  end if;
  if v_rating is null or v_rating not between 1 and 5 or not payload ? 'expected_rating' then
    raise exception 'APPLICATION_RATING_INVALID';
  end if;
  select * into strict v_current from public.candidate_applications where application_id=v_id for update;
  if v_current.rating is distinct from v_rating then
    if v_current.rating is distinct from (payload->>'expected_rating')::smallint then
      raise exception 'APPLICATION_RATING_STALE';
    end if;
    perform set_config('app.action','pipeline:rating',true);
    update public.candidate_applications set rating=v_rating,version=version+1,updated_at=now() where application_id=v_id;
  end if;
  return jsonb_build_object('ok',true,'candidate_id',v_current.candidate_id,'application_id',v_id);
end $$;

create or replace function app_private.return_pipeline_application(payload jsonb) returns jsonb
language plpgsql security definer set search_path='' as $$
declare
  v_id uuid := (payload->>'application_id')::uuid;
  v_source uuid := (payload->>'expected_stage_instance_id')::uuid;
  v_expected_at timestamptz := (payload->>'expected_updated_at')::timestamptz;
  v_destination text := payload->>'stage';
  v_kind text := payload->>'kind';
  v_reason text := btrim(coalesce(payload->>'reason',''));
  v_replacement uuid := (payload->>'request_id')::uuid;
  v_at timestamptz;
  v_app public.candidate_applications%rowtype;
  v_current public.recruitment_logs%rowtype;
  v_round integer;
begin
  if auth.uid() is null or app_private.can_manage_application(v_id) is not true then
    raise exception 'APPLICATION_WRITE_NOT_AUTHORIZED';
  end if;
  if v_kind is null or v_kind not in ('move_back','restore') or v_reason !~ '[^[:space:]]'
     or length(v_reason)>1000 or v_source is null or v_expected_at is null or v_replacement is null
     or app_private.pipeline_stage_index(v_destination) is null then
    raise exception 'PIPELINE_RETURN_INVALID';
  end if;
  select * into strict v_app from public.candidate_applications where application_id=v_id for update;
  perform set_config('app.application_id',v_id::text,true);
  perform app_private.lock_pipeline_candidate(v_app.candidate_id);
  if exists(select 1 from public.recruitment_logs where stage_instance_id=v_replacement and application_id=v_id and pipeline_return_kind=v_kind and pipeline_returned_by=auth.uid()) then
    return jsonb_build_object('ok',true,'candidate_id',v_app.candidate_id,'application_id',v_id,'stage_instance_id',v_replacement);
  end if;
  if exists(select 1 from public.offers o where o.application_id=v_id and
       (o.start_confirmation='started' or (o.accepted_date is not null and o.start_confirmation is distinct from 'did_not_start'))) then
    raise exception 'PIPELINE_RESOLVE_OFFER_FIRST';
  end if;
  select * into v_current from public.recruitment_logs l
  where l.application_id=v_id and l.superseded_at is null
  order by app_private.pipeline_stage_index(l.recruitment_process) desc nulls last,l.round desc,l.log_id desc limit 1 for update;
  if v_current.stage_instance_id is distinct from v_source or v_current.updated_at is distinct from v_expected_at then
    raise exception 'PIPELINE_RETURN_STALE';
  end if;
  if (v_kind='restore' and (v_app.state<>'closed' or v_app.closure_reason<>'failed_stage' or v_current.result is distinct from 0))
     or (v_kind='move_back' and (v_app.state<>'active' or v_current.result=0)) then
    raise exception 'PIPELINE_RETURN_NOT_AVAILABLE';
  end if;
  if app_private.pipeline_stage_index(v_destination)>app_private.pipeline_stage_index(v_current.recruitment_process)
     or (v_kind='move_back' and v_destination=v_current.recruitment_process)
     or not exists(select 1 from public.recruitment_logs where application_id=v_id and recruitment_process=v_destination) then
    raise exception 'PIPELINE_RETURN_STAGE_INVALID';
  end if;
  if exists(select 1 from public.candidate_applications where candidate_id=v_app.candidate_id and group_id=v_app.group_id and state='active' and application_id<>v_id) then
    raise exception 'PIPELINE_RETURN_ACTIVE_APPLICATION_EXISTS';
  end if;
  select coalesce(max(round),0)+1 into v_round from public.recruitment_logs where application_id=v_id and recruitment_process=v_destination;
  v_at := clock_timestamp();
  perform set_config('app.action',case when v_kind='restore' then 'pipeline:restore' else 'pipeline:move-back' end,true);
  update public.recruitment_logs l set superseded_at=v_at,superseded_reason=v_reason,
    superseded_by_stage_instance_id=v_replacement,pipeline_reversed=true
  where l.application_id=v_id and l.superseded_at is null and
    (l.result is null or l.result=0 or app_private.pipeline_stage_index(l.recruitment_process)>app_private.pipeline_stage_index(v_destination));
  insert into public.recruitment_logs(application_id,candidate_id,stage_instance_id,recruitment_process,round,log_date,remark,created_at,
    pipeline_returned_at,pipeline_returned_by,pipeline_return_from,pipeline_return_kind)
  values(v_id,v_app.candidate_id,v_replacement,v_destination,v_round,(v_at at time zone 'Asia/Bangkok')::date,v_reason,v_at,
    v_at,auth.uid(),v_current.recruitment_process,v_kind);
  update public.candidate_applications set state='active',closure_reason=null,closed_at=null,version=version+1,updated_at=v_at where application_id=v_id;
  return jsonb_build_object('ok',true,'candidate_id',v_app.candidate_id,'application_id',v_id,'stage_instance_id',v_replacement);
end $$;

revoke all on function app_private.set_application_rating(jsonb), app_private.return_pipeline_application(jsonb) from public,anon;
grant execute on function app_private.set_application_rating(jsonb), app_private.return_pipeline_application(jsonb) to authenticated;

create or replace function public.app_pipeline_scoring_page_v1(
  p_search text default '', p_scope jsonb default '{}', p_rating integer default null,
  p_ascending boolean default false, p_page integer default 0
) returns jsonb language sql stable security invoker set search_path='' as $$
with eligible as materialized (
  select a.application_id,a.candidate_id,a.rating,c.name,c.nickname,g.group_position,
    app_private.can_manage_application(a.application_id) as can_rate
  from public.candidate_applications a
  join public.candidates c using(candidate_id)
  join public.position_groups g on g.group_id=a.group_id
  where auth.uid() is not null and app_private.is_recruitment_reader()
    and (p_rating is null or coalesce(a.rating,0)=p_rating)
    and (coalesce(btrim(p_search),'')='' or strpos(lower(concat_ws(' ',c.candidate_id,c.name,c.nickname,g.group_position)),lower(btrim(p_search)))>0)
    and (coalesce(p_scope->>'headerSite','')='' or exists(select 1 from public.document_groups d join public.requisitions r using(doc_id) where d.group_id=a.group_id and r.site=p_scope->>'headerSite'))
    and (coalesce(p_scope->>'headerPic','')='' or exists(select 1 from public.document_groups d join public.requisitions r using(doc_id) where d.group_id=a.group_id and lower(btrim(r.person_in_charge))=lower(btrim(p_scope->>'headerPic'))))
    and (not coalesce((p_scope->>'priorityOnly')::boolean,false) or exists(select 1 from public.document_groups d join public.requisitions r using(doc_id) where d.group_id=a.group_id and r.is_priority))
), page as (
  select * from eligible
  order by (rating is null),case when p_ascending then rating else -rating end,lower(name),application_id
  limit 20 offset greatest(coalesce(p_page,0),0)::bigint*20
)
select jsonb_build_object('total',(select count(*) from eligible),'rows',coalesce((
  select jsonb_agg(to_jsonb(p)||jsonb_build_object('stage',l.recruitment_process,'result',l.result)
    order by (p.rating is null),case when p_ascending then p.rating else -p.rating end,lower(p.name),p.application_id)
  from page p left join lateral (
    select recruitment_process,result from public.recruitment_logs l
    where l.application_id=p.application_id and l.superseded_at is null
    order by app_private.pipeline_stage_index(l.recruitment_process) desc nulls last,l.round desc,l.log_id desc limit 1
  ) l on true
),'[]'::jsonb));
$$;
revoke all on function public.app_pipeline_scoring_page_v1(text,jsonb,integer,boolean,integer) from public,anon;
grant execute on function public.app_pipeline_scoring_page_v1(text,jsonb,integer,boolean,integer) to authenticated;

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
      l.pipeline_reversed,l.pipeline_returned_at,l.pipeline_return_from,l.pipeline_return_kind,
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
        'superseded_by_stage_instance_id',l.superseded_by_stage_instance_id,'superseded_reason',l.superseded_reason,
        'pipeline_reversed',l.pipeline_reversed,'pipeline_returned_at',l.pipeline_returned_at,'pipeline_return_from',l.pipeline_return_from,'pipeline_return_kind',l.pipeline_return_kind),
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

-- Additive committed candidate receipts and bounded destination location.
-- Additive committed candidate receipts and bounded destination location.
create or replace function app_private.candidate_action_cards_v1(p_application_ids uuid[],p_as_of date default current_date) returns jsonb language plpgsql stable security invoker set search_path='' as $$
declare
  v_search text := '';
  v_sort text := 'board_last_update';
  v_direction text := 'asc';
  v_stage text := coalesce('{}'::jsonb->>'stage','');
  v_board text := coalesce('{}'::jsonb->>'boardFilter','all');
  v_group text := coalesce('{}'::jsonb->>'groupId','');
  v_since date;
  v_embedded_all_time boolean := coalesce(('{}'::jsonb->>'embeddedAllTime')::boolean,false);
  v_home_tab text := coalesce('{}'::jsonb->>'homeTab','');
  v_active_board boolean := coalesce(('{}'::jsonb->>'activeBoard')::boolean,false);
  v_as_of date := coalesce(p_as_of,current_date);
  v_global_reader boolean := app_private.is_global_recruitment_reader();
  v_cursor text;
  v_result jsonb; p_search text:=''; p_filters jsonb:='{}'; p_sort text:='board_last_update'; p_direction text:='asc';
begin
if auth.uid() is null or not app_private.is_recruitment_reader() then raise exception 'RECRUITMENT_READ_NOT_AUTHORIZED'; end if;
  with eligible_applications as materialized (
    select a.* from public.candidate_applications a
    where case when v_global_reader then app_private.secret_application_access(a.application_id) else app_private.can_read_application(a.application_id) end and case when v_global_reader then app_private.secret_candidate_access(a.candidate_id) else app_private.can_read_candidate(a.candidate_id) end
      and (coalesce(p_filters->>'candidateId','')='' or a.candidate_id=p_filters->>'candidateId')
      and (v_group='' or a.group_id=v_group)
      and (coalesce(p_filters->>'headerSite','')='' or exists(select 1 from public.document_groups d join public.requisitions r using(doc_id) where d.group_id=a.group_id and r.site=p_filters->>'headerSite'))
      and (coalesce(p_filters->>'headerPic','')='' or exists(select 1 from public.document_groups d join public.requisitions r using(doc_id) where d.group_id=a.group_id and lower(btrim(r.person_in_charge))=lower(btrim(p_filters->>'headerPic'))))
      and (not coalesce((p_filters->>'priorityOnly')::boolean,false) or exists(select 1 from public.document_groups d join public.requisitions r using(doc_id) where d.group_id=a.group_id and r.is_priority))

      and a.application_id=any(p_application_ids)
  ), latest as (
    select distinct on (l.application_id) l.application_id,l.recruitment_process,l.result,l.log_date,l.outcome_date,l.round,l.log_id
    from public.recruitment_logs l join eligible_applications eligible on eligible.application_id=l.application_id
    where l.superseded_at is null and l.superseded_by_stage_instance_id is null
    order by l.application_id,
      case l.recruitment_process when 'Phone Screen' then 1 when 'HR Interview' then 2 when 'Line Interview' then 3 when 'Test' then 4 when 'Reference Check' then 5 when 'Offer' then 6 else 0 end desc,
      l.round desc,l.log_id desc
  ), app_rows as not materialized (
    select a.application_id,a.candidate_id,a.group_id,a.state,a.created_at as application_created_at,
      c.name,c.nickname,c.phone_no,c.email,c.first_contact_date,c.channel,c.updated_at,c.home_site,c.created_by,c.responsible_recruiter_id,c.doc_group_id,c.ref_name,c.candidate_folder_url,
      coalesce(lat.recruitment_process,'No activity') as latest_process,lat.result as latest_result,lat.log_date as latest_log_date,lat.outcome_date,
      off.accepted_date,pg.group_position,
      coalesce(ctx.doc_ids,'{}'::text[]) as doc_ids,coalesce(ctx.sites,'{}'::text[]) as sites,coalesce(ctx.owners,'{}'::text[]) as person_in_charges,
      case v_sort
        when 'home_oldest_touch' then (case when coalesce(home_touch.last_touch,case when c.first_contact_date<=v_as_of then c.first_contact_date end) is null then '1' else '0' end)||coalesce(coalesce(home_touch.last_touch,case when c.first_contact_date<=v_as_of then c.first_contact_date end)::text,'')
        when 'home_newest_touch' then (case when coalesce(home_touch.last_touch,case when c.first_contact_date<=v_as_of then c.first_contact_date end) is null then '0' else '1' end)||coalesce(coalesce(home_touch.last_touch,case when c.first_contact_date<=v_as_of then c.first_contact_date end)::text,'')
        when 'home_progression' then lpad((case coalesce(lat.recruitment_process,'No activity') when 'Phone Screen' then 1 when 'HR Interview' then 2 when 'Line Interview' then 3 when 'Test' then 4 when 'Reference Check' then 5 when 'Offer' then 6 else 0 end)::text,2,'0')
        when 'board_last_update' then coalesce(lat.log_date::text,c.updated_at::text,'')
        when 'candidate_id' then case when c.candidate_id ~* '^CAN-[0-9]+$' then
          lower(split_part(c.candidate_id,'-',1))||'-'||lpad(length(coalesce(nullif(ltrim(split_part(c.candidate_id,'-',2),'0'),''),'0'))::text,20,'0')||'-'||
          coalesce(nullif(ltrim(split_part(c.candidate_id,'-',2),'0'),''),'0')||'-'||lower(c.candidate_id) else lower(c.candidate_id) end
        when 'name' then lower(coalesce(c.name,c.nickname,''))
        when 'application_id' then a.application_id::text
        else coalesce(to_char(lat.log_date,'YYYY-MM-DD'),'')
      end as sort_value,
      (lat.log_date is null) as no_activity,
      (lat.log_date is not null and v_as_of-lat.log_date>7 and lat.result is distinct from 0 and off.accepted_date is null
       and lat.recruitment_process in ('Phone Screen','HR Interview','Line Interview','Test','Reference Check','Offer')) as aging,
      coalesce(lat.recruitment_process='Offer' and lat.result=1,false) as passed_offer,
      jsonb_build_object('candidate_id',c.candidate_id,'name',c.name,'nickname',c.nickname,'phone_no',c.phone_no,'email',c.email,'home_site',c.home_site,
        'created_by',c.created_by,'responsible_recruiter_id',c.responsible_recruiter_id,'doc_group_id',c.doc_group_id,'ref_name',c.ref_name,'candidate_folder_url',c.candidate_folder_url,
        'first_contact_date',c.first_contact_date,'channel',c.channel,'updated_at',c.updated_at,'created_at',a.created_at,
        'application_id',a.application_id,'application_state',a.state,'rating',a.rating,'group_id',a.group_id,'doc_ids',coalesce(ctx.doc_ids,'{}'::text[]),
        'doc_id',array_to_string(ctx.doc_ids,', '),'group_position',pg.group_position,'sites',coalesce(ctx.sites,'{}'::text[]),
        'person_in_charges',coalesce(ctx.owners,'{}'::text[]),'site',array_to_string(ctx.sites,', '),
        'person_in_charge',array_to_string(ctx.owners,', '),'latest_process',coalesce(lat.recruitment_process,'No activity'),
        'latest_result',lat.result,'latest_log_date',lat.log_date,'accepted_date',off.accepted_date,
        'home_last_touch_date',coalesce(home_touch.last_touch,case when c.first_contact_date<=v_as_of then c.first_contact_date end),'home_pending_remark',(select l2.remark from public.recruitment_logs l2 where l2.application_id=a.application_id and l2.superseded_at is null and l2.superseded_by_stage_instance_id is null and l2.result is null order by case l2.recruitment_process when 'Phone Screen' then 1 when 'HR Interview' then 2 when 'Line Interview' then 3 when 'Test' then 4 when 'Reference Check' then 5 when 'Offer' then 6 else 0 end desc,l2.round desc,l2.log_id desc limit 1)) as item
    from eligible_applications a
    join public.candidates c on c.candidate_id=a.candidate_id
    left join public.position_groups pg on pg.group_id=a.group_id
    left join latest lat on lat.application_id=a.application_id
    left join lateral (select max(event.touch_date) last_touch from public.recruitment_logs t cross join lateral(values(t.log_date),(t.outcome_date)) event(touch_date) where t.application_id=a.application_id and t.superseded_at is null and t.superseded_by_stage_instance_id is null and event.touch_date is not null and event.touch_date<=v_as_of) home_touch on true
    left join lateral (select min(o.accepted_date) accepted_date from public.offers o where o.application_id=a.application_id and o.accepted_date is not null and o.start_confirmation is distinct from 'did_not_start') off on true
    left join lateral (
      select array_agg(distinct d.doc_id order by d.doc_id) doc_ids,
        array_agg(distinct r.site order by r.site) sites,
        array_agg(distinct r.person_in_charge order by r.person_in_charge) filter(where nullif(btrim(r.person_in_charge),'') is not null) owners
      from public.document_groups d join public.requisitions r on r.doc_id=d.doc_id where d.group_id=a.group_id
    ) ctx on true
    where case when v_global_reader then app_private.secret_application_access(a.application_id) else app_private.can_read_application(a.application_id) end and case when v_global_reader then app_private.secret_candidate_access(a.candidate_id) else app_private.can_read_candidate(a.candidate_id) end
      and (coalesce(p_filters->>'candidateId','')='' or c.candidate_id=p_filters->>'candidateId')
      and (v_group='' or a.group_id=v_group)
      and (coalesce(p_filters->>'headerSite','')='' or exists(select 1 from public.document_groups d join public.requisitions r using(doc_id) where d.group_id=a.group_id and r.site=p_filters->>'headerSite'))
      and (coalesce(p_filters->>'headerPic','')='' or exists(select 1 from public.document_groups d join public.requisitions r using(doc_id) where d.group_id=a.group_id and lower(btrim(r.person_in_charge))=lower(btrim(p_filters->>'headerPic'))))
      and (not coalesce((p_filters->>'priorityOnly')::boolean,false) or exists(select 1 from public.document_groups d join public.requisitions r using(doc_id) where d.group_id=a.group_id and r.is_priority))
      and (v_stage='' or coalesce(lat.recruitment_process,'No activity')=v_stage)
      and (not v_active_board or (coalesce(lat.recruitment_process,'No activity') in ('No activity','Phone Screen','HR Interview','Line Interview','Test','Reference Check','Offer') and lat.result is distinct from 0 and not coalesce(lat.recruitment_process='Offer' and lat.result=1,false)))
      and (not v_active_board or v_board<>'offer_pending' or off.accepted_date is null)
      and (v_home_tab='' or (v_home_tab='active_pipeline' and lat.application_id is not null and lat.recruitment_process in ('Phone Screen','HR Interview','Line Interview','Test','Reference Check','Offer') and lat.result is distinct from 0 and not exists(select 1 from public.offers any_offer where any_offer.candidate_id=a.candidate_id and app_private.can_read_application(any_offer.application_id))))
      and (v_board='all'
        or (v_board in ('aging','over_sla') and lat.log_date is not null and v_as_of-lat.log_date>7 and lat.result is distinct from 0 and off.accepted_date is null and lat.recruitment_process in ('Phone Screen','HR Interview','Line Interview','Test','Reference Check','Offer'))
        or (v_board='no_activity' and lat.application_id is null)
        or (v_board='offer_pending' and lat.recruitment_process='Offer' and lat.result is null)
        or (v_board='failed' and lat.result=0 and (v_since is null or coalesce(lat.outcome_date,lat.log_date) between v_since and v_as_of))
        or (v_board='passed_offer' and lat.recruitment_process='Offer' and lat.result=1 and (v_since is null or lat.log_date between v_since and v_as_of)))
      and (v_search='' or concat_ws(' ',c.candidate_id,
        case when c.candidate_id ~* '^CAN-[0-9]+$' then 'CAN-'||lpad(split_part(c.candidate_id,'-',2),greatest(5,length(split_part(c.candidate_id,'-',2))),'0') else c.candidate_id end,
        a.group_id,case when a.group_id ~* '^GRP-[0-9]+$' then 'GRP-'||lpad(split_part(a.group_id,'-',2),greatest(5,length(split_part(a.group_id,'-',2))),'0') else a.group_id end,
        pg.group_position,c.name,c.nickname,c.phone_no,c.email,ctx.doc_ids::text,ctx.sites::text,ctx.owners::text) ilike '%'||v_search||'%')

  ) select coalesce(jsonb_agg(item||jsonb_build_object(
 'has_readable_offer',exists(select 1 from public.offers o where o.candidate_id=app_rows.candidate_id and app_private.can_read_application(o.application_id)),
 'has_priority_requisition',exists(select 1 from public.document_groups d join public.requisitions r using(doc_id) where d.group_id=app_rows.group_id and r.is_priority))),'[]'::jsonb) into v_result from app_rows;
return v_result; end; $$;
revoke all on function app_private.candidate_action_cards_v1(uuid[],date) from public,anon;
grant execute on function app_private.candidate_action_cards_v1(uuid[],date) to authenticated;

-- Authorized board position; never returns records outside the supplied criteria.
create or replace function public.app_pipeline_card_location_v1(p_application_id uuid,p_search text default '',p_filters jsonb default '{}'::jsonb,p_sort text default 'board_last_update',p_direction text default 'asc') returns jsonb
language plpgsql stable security invoker set search_path='' as $$
declare
  v_search text := lower(case when btrim(coalesce(p_search,'')) ~* '^(CAN|GRP)-[0-9]+$' then upper(split_part(btrim(p_search),'-',1))||'-'||lpad(split_part(btrim(p_search),'-',2),greatest(5,length(split_part(btrim(p_search),'-',2))),'0') else btrim(coalesce(p_search,'')) end);
  v_sort text := coalesce(nullif(p_sort,''),'latest_log_date');
  v_direction text := lower(coalesce(p_direction,'desc'));
  v_stage text := coalesce(p_filters->>'stage','');
  v_board text := coalesce(p_filters->>'boardFilter','all');
  v_group text := coalesce(p_filters->>'groupId','');
  v_since date;
  v_embedded_all_time boolean := coalesce((p_filters->>'embeddedAllTime')::boolean,false);
  v_home_tab text := coalesce(p_filters->>'homeTab','');
  v_active_board boolean := coalesce((p_filters->>'activeBoard')::boolean,false);
  v_as_of date := coalesce(nullif(p_filters->>'asOf','')::date,current_date);
  v_global_reader boolean := app_private.is_global_recruitment_reader();
  v_cursor text;
  v_result jsonb;
  p_limit integer := 25; p_count_only boolean := false; p_before boolean := false;
  p_cursor_value jsonb := null; p_cursor_id text := null;
begin

  if auth.uid() is null or not app_private.is_recruitment_reader() then raise exception 'RECRUITMENT_READ_NOT_AUTHORIZED'; end if;
  if p_limit is null or p_count_only is null or p_before is null or (p_count_only and p_limit<>0) or (not p_count_only and p_limit not in (7,10,25,50,100)) then raise exception 'RECRUITMENT_LIST_LIMIT_INVALID'; end if;
  if v_sort not in ('latest_log_date','candidate_id','name','application_id','home_oldest_touch','home_newest_touch','home_progression','board_last_update') then raise exception 'RECRUITMENT_LIST_SORT_INVALID'; end if;
  if v_direction not in ('asc','desc') then raise exception 'RECRUITMENT_LIST_DIRECTION_INVALID'; end if;
  if v_board not in ('all','aging','no_activity','offer_pending','over_sla','failed','passed_offer') then raise exception 'RECRUITMENT_LIST_FILTER_INVALID'; end if;
  if v_home_tab not in ('','active_pipeline') or p_filters ?| array['scope','site','owner'] or exists(select 1 from jsonb_object_keys(coalesce(p_filters,'{}'::jsonb)) k where k not in ('stage','boardFilter','asOf','recentSince','groupId','headerSite','headerPic','priorityOnly','embeddedAllTime','candidateId','homeTab','activeBoard')) then raise exception 'RECRUITMENT_LIST_FILTER_INVALID'; end if;
  if v_active_board and v_stage not in ('No activity','Phone Screen','HR Interview','Line Interview','Test','Reference Check','Offer') then raise exception 'RECRUITMENT_LIST_FILTER_INVALID'; end if;
  if v_embedded_all_time then v_since := null;
  elsif nullif(p_filters->>'recentSince','') is not null then v_since := (p_filters->>'recentSince')::date;
  else v_since := v_as_of - 7; end if;
  if p_cursor_value is not null and (jsonb_typeof(p_cursor_value)<>'string' or nullif(p_cursor_id,'') is null) then raise exception 'RECRUITMENT_LIST_CURSOR_INVALID'; end if;
  if p_before and p_cursor_value is null then raise exception 'RECRUITMENT_LIST_CURSOR_INVALID'; end if;

  with eligible_applications as materialized (
    select a.* from public.candidate_applications a
    where case when v_global_reader then app_private.secret_application_access(a.application_id) else app_private.can_read_application(a.application_id) end and case when v_global_reader then app_private.secret_candidate_access(a.candidate_id) else app_private.can_read_candidate(a.candidate_id) end
      and (coalesce(p_filters->>'candidateId','')='' or a.candidate_id=p_filters->>'candidateId')
      and (v_group='' or a.group_id=v_group)
      and (coalesce(p_filters->>'headerSite','')='' or exists(select 1 from public.document_groups d join public.requisitions r using(doc_id) where d.group_id=a.group_id and r.site=p_filters->>'headerSite'))
      and (coalesce(p_filters->>'headerPic','')='' or exists(select 1 from public.document_groups d join public.requisitions r using(doc_id) where d.group_id=a.group_id and lower(btrim(r.person_in_charge))=lower(btrim(p_filters->>'headerPic'))))
      and (not coalesce((p_filters->>'priorityOnly')::boolean,false) or exists(select 1 from public.document_groups d join public.requisitions r using(doc_id) where d.group_id=a.group_id and r.is_priority))

  ), latest as (
    select distinct on (l.application_id) l.application_id,l.recruitment_process,l.result,l.log_date,l.outcome_date,l.round,l.log_id
    from public.recruitment_logs l join eligible_applications eligible on eligible.application_id=l.application_id
    where l.superseded_at is null and l.superseded_by_stage_instance_id is null
    order by l.application_id,
      case l.recruitment_process when 'Phone Screen' then 1 when 'HR Interview' then 2 when 'Line Interview' then 3 when 'Test' then 4 when 'Reference Check' then 5 when 'Offer' then 6 else 0 end desc,
      l.round desc,l.log_id desc
  ), app_rows as not materialized (
    select a.application_id,a.candidate_id,a.group_id,a.state,a.created_at as application_created_at,
      c.name,c.nickname,c.phone_no,c.email,c.first_contact_date,c.channel,c.updated_at,c.home_site,c.created_by,c.responsible_recruiter_id,c.doc_group_id,c.ref_name,c.candidate_folder_url,
      coalesce(lat.recruitment_process,'No activity') as latest_process,lat.result as latest_result,lat.log_date as latest_log_date,lat.outcome_date,
      off.accepted_date,pg.group_position,
      coalesce(ctx.doc_ids,'{}'::text[]) as doc_ids,coalesce(ctx.sites,'{}'::text[]) as sites,coalesce(ctx.owners,'{}'::text[]) as person_in_charges,
      case v_sort
        when 'home_oldest_touch' then (case when coalesce(home_touch.last_touch,case when c.first_contact_date<=v_as_of then c.first_contact_date end) is null then '1' else '0' end)||coalesce(coalesce(home_touch.last_touch,case when c.first_contact_date<=v_as_of then c.first_contact_date end)::text,'')
        when 'home_newest_touch' then (case when coalesce(home_touch.last_touch,case when c.first_contact_date<=v_as_of then c.first_contact_date end) is null then '0' else '1' end)||coalesce(coalesce(home_touch.last_touch,case when c.first_contact_date<=v_as_of then c.first_contact_date end)::text,'')
        when 'home_progression' then lpad((case coalesce(lat.recruitment_process,'No activity') when 'Phone Screen' then 1 when 'HR Interview' then 2 when 'Line Interview' then 3 when 'Test' then 4 when 'Reference Check' then 5 when 'Offer' then 6 else 0 end)::text,2,'0')
        when 'board_last_update' then coalesce(lat.log_date::text,c.updated_at::text,'')
        when 'candidate_id' then case when c.candidate_id ~* '^CAN-[0-9]+$' then
          lower(split_part(c.candidate_id,'-',1))||'-'||lpad(length(coalesce(nullif(ltrim(split_part(c.candidate_id,'-',2),'0'),''),'0'))::text,20,'0')||'-'||
          coalesce(nullif(ltrim(split_part(c.candidate_id,'-',2),'0'),''),'0')||'-'||lower(c.candidate_id) else lower(c.candidate_id) end
        when 'name' then lower(coalesce(c.name,c.nickname,''))
        when 'application_id' then a.application_id::text
        else coalesce(to_char(lat.log_date,'YYYY-MM-DD'),'')
      end as sort_value,
      (lat.log_date is null) as no_activity,
      (lat.log_date is not null and v_as_of-lat.log_date>7 and lat.result is distinct from 0 and off.accepted_date is null
       and lat.recruitment_process in ('Phone Screen','HR Interview','Line Interview','Test','Reference Check','Offer')) as aging,
      coalesce(lat.recruitment_process='Offer' and lat.result=1,false) as passed_offer,
      jsonb_build_object('candidate_id',c.candidate_id,'name',c.name,'nickname',c.nickname,'phone_no',c.phone_no,'email',c.email,'home_site',c.home_site,
        'created_by',c.created_by,'responsible_recruiter_id',c.responsible_recruiter_id,'doc_group_id',c.doc_group_id,'ref_name',c.ref_name,'candidate_folder_url',c.candidate_folder_url,
        'first_contact_date',c.first_contact_date,'channel',c.channel,'updated_at',c.updated_at,'created_at',a.created_at,
        'application_id',a.application_id,'application_state',a.state,'rating',a.rating,'group_id',a.group_id,'doc_ids',coalesce(ctx.doc_ids,'{}'::text[]),
        'doc_id',array_to_string(ctx.doc_ids,', '),'group_position',pg.group_position,'sites',coalesce(ctx.sites,'{}'::text[]),
        'person_in_charges',coalesce(ctx.owners,'{}'::text[]),'site',array_to_string(ctx.sites,', '),
        'person_in_charge',array_to_string(ctx.owners,', '),'latest_process',coalesce(lat.recruitment_process,'No activity'),
        'latest_result',lat.result,'latest_log_date',lat.log_date,'accepted_date',off.accepted_date,
        'home_last_touch_date',coalesce(home_touch.last_touch,case when c.first_contact_date<=v_as_of then c.first_contact_date end),'home_pending_remark',(select l2.remark from public.recruitment_logs l2 where l2.application_id=a.application_id and l2.superseded_at is null and l2.superseded_by_stage_instance_id is null and l2.result is null order by case l2.recruitment_process when 'Phone Screen' then 1 when 'HR Interview' then 2 when 'Line Interview' then 3 when 'Test' then 4 when 'Reference Check' then 5 when 'Offer' then 6 else 0 end desc,l2.round desc,l2.log_id desc limit 1)) as item
    from eligible_applications a
    join public.candidates c on c.candidate_id=a.candidate_id
    left join public.position_groups pg on pg.group_id=a.group_id
    left join latest lat on lat.application_id=a.application_id
    left join lateral (select max(event.touch_date) last_touch from public.recruitment_logs t cross join lateral(values(t.log_date),(t.outcome_date)) event(touch_date) where t.application_id=a.application_id and t.superseded_at is null and t.superseded_by_stage_instance_id is null and event.touch_date is not null and event.touch_date<=v_as_of) home_touch on true
    left join lateral (select min(o.accepted_date) accepted_date from public.offers o where o.application_id=a.application_id and o.accepted_date is not null and o.start_confirmation is distinct from 'did_not_start') off on true
    left join lateral (
      select array_agg(distinct d.doc_id order by d.doc_id) doc_ids,
        array_agg(distinct r.site order by r.site) sites,
        array_agg(distinct r.person_in_charge order by r.person_in_charge) filter(where nullif(btrim(r.person_in_charge),'') is not null) owners
      from public.document_groups d join public.requisitions r on r.doc_id=d.doc_id where d.group_id=a.group_id
    ) ctx on true
    where case when v_global_reader then app_private.secret_application_access(a.application_id) else app_private.can_read_application(a.application_id) end and case when v_global_reader then app_private.secret_candidate_access(a.candidate_id) else app_private.can_read_candidate(a.candidate_id) end
      and (coalesce(p_filters->>'candidateId','')='' or c.candidate_id=p_filters->>'candidateId')
      and (v_group='' or a.group_id=v_group)
      and (coalesce(p_filters->>'headerSite','')='' or exists(select 1 from public.document_groups d join public.requisitions r using(doc_id) where d.group_id=a.group_id and r.site=p_filters->>'headerSite'))
      and (coalesce(p_filters->>'headerPic','')='' or exists(select 1 from public.document_groups d join public.requisitions r using(doc_id) where d.group_id=a.group_id and lower(btrim(r.person_in_charge))=lower(btrim(p_filters->>'headerPic'))))
      and (not coalesce((p_filters->>'priorityOnly')::boolean,false) or exists(select 1 from public.document_groups d join public.requisitions r using(doc_id) where d.group_id=a.group_id and r.is_priority))
      and (v_stage='' or coalesce(lat.recruitment_process,'No activity')=v_stage)
      and (not v_active_board or (coalesce(lat.recruitment_process,'No activity') in ('No activity','Phone Screen','HR Interview','Line Interview','Test','Reference Check','Offer') and lat.result is distinct from 0 and not coalesce(lat.recruitment_process='Offer' and lat.result=1,false)))
      and (not v_active_board or v_board<>'offer_pending' or off.accepted_date is null)
      and (v_home_tab='' or (v_home_tab='active_pipeline' and lat.application_id is not null and lat.recruitment_process in ('Phone Screen','HR Interview','Line Interview','Test','Reference Check','Offer') and lat.result is distinct from 0 and not exists(select 1 from public.offers any_offer where any_offer.candidate_id=a.candidate_id and app_private.can_read_application(any_offer.application_id))))
      and (v_board='all'
        or (v_board in ('aging','over_sla') and lat.log_date is not null and v_as_of-lat.log_date>7 and lat.result is distinct from 0 and off.accepted_date is null and lat.recruitment_process in ('Phone Screen','HR Interview','Line Interview','Test','Reference Check','Offer'))
        or (v_board='no_activity' and lat.application_id is null)
        or (v_board='offer_pending' and lat.recruitment_process='Offer' and lat.result is null)
        or (v_board='failed' and lat.result=0 and (v_since is null or coalesce(lat.outcome_date,lat.log_date) between v_since and v_as_of))
        or (v_board='passed_offer' and lat.recruitment_process='Offer' and lat.result=1 and (v_since is null or lat.log_date between v_since and v_as_of)))
      and (v_search='' or concat_ws(' ',c.candidate_id,
        case when c.candidate_id ~* '^CAN-[0-9]+$' then 'CAN-'||lpad(split_part(c.candidate_id,'-',2),greatest(5,length(split_part(c.candidate_id,'-',2))),'0') else c.candidate_id end,
        a.group_id,case when a.group_id ~* '^GRP-[0-9]+$' then 'GRP-'||lpad(split_part(a.group_id,'-',2),greatest(5,length(split_part(a.group_id,'-',2))),'0') else a.group_id end,
        pg.group_position,c.name,c.nickname,c.phone_no,c.email,ctx.doc_ids::text,ctx.sites::text,ctx.owners::text) ilike '%'||v_search||'%')

  ), ranked as (
 select application_id,sort_value,row_number() over(order by case when v_direction='desc' then sort_value end desc,case when v_direction='asc' then sort_value end asc,application_id asc)-1 position from app_rows
), target as (select * from ranked where application_id=p_application_id)
select jsonb_build_object('application_id',target.application_id,'offset',target.position%25,'page',target.position/5+1,'block',target.position/25,
 'cursor',(select jsonb_build_object('value',sort_value,'id',application_id::text) from ranked where position=(target.position/25)*25-1)) into v_result from target;
return coalesce(v_result,jsonb_build_object('excluded',true));
end; $$;
revoke all on function public.app_pipeline_card_location_v1(uuid,text,jsonb,text,text) from public,anon;
grant execute on function public.app_pipeline_card_location_v1(uuid,text,jsonb,text,text) to authenticated;

-- Static dispatch preserves every existing validation, audit, concurrency and offer handoff.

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
 if p_operation not in ('app_start_pipeline_stage_v2','app_update_pipeline_pending_v2','app_complete_pipeline_stage_v2','app_pass_pipeline_jump_v2','app_correct_pipeline_stage_record_v3','app_upsert_candidate_profile_v2','app_upsert_candidate_note_v2','app_create_candidate_application_v1','app_transfer_candidate_application_v1','app_set_application_sourcing_v1','app_edit_candidate_application_v1','app_set_application_rating_v1','app_return_pipeline_application_v1') then raise exception 'CANDIDATE_ACTION_OPERATION_INVALID'; end if;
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
 when 'app_set_application_rating_v1' then v_result:=app_private.set_application_rating(p_payload);
 when 'app_return_pipeline_application_v1' then v_result:=app_private.return_pipeline_application(p_payload||jsonb_build_object('request_id',p_request_id));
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
 when p_operation in ('app_set_application_sourcing_v1','app_set_application_rating_v1') or (p_operation='app_edit_candidate_application_v1' and not p_payload ? 'group_id') then array['records','detail','audit']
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

create or replace function app_private.dashboard_pipeline_summary_data_v1(p_start date,p_end date,p_period text,p_scope jsonb,p_channel text) returns jsonb
language sql stable security invoker set search_path = '' as $$
with report_candidates as materialized (
    select c.candidate_id,c.channel,c.group_id,c.doc_group_id from app_private.report_candidates c where app_private.can_read_candidate(c.candidate_id)
  ), base as (
    select r.doc_id,r.level,r.head_count,r.status,r.pr_approved_date
    from app_private.report_requisitions r where app_private.can_read_requisition(r.doc_id)
      and (coalesce(p_scope->>'headerSite','')='' or r.site=p_scope->>'headerSite')
      and (coalesce(p_scope->>'headerPic','')='' or lower(btrim(coalesce(r.person_in_charge,'')))=lower(p_scope->>'headerPic'))
      and (coalesce((p_scope->>'priorityOnly')::boolean,false)=false or r.is_priority)
      and (jsonb_array_length(coalesce(p_scope->'sites','[]'::jsonb))=0 or r.site in (select jsonb_array_elements_text(p_scope->'sites')))
      and (jsonb_array_length(coalesce(p_scope->'departments','[]'::jsonb))=0 or r.department in (select jsonb_array_elements_text(p_scope->'departments')))
      and (jsonb_array_length(coalesce(p_scope->'levels','[]'::jsonb))=0 or exists(select 1 from jsonb_array_elements_text(p_scope->'levels') x(band) where btrim(coalesce(r.level,'')) ~* '^L?(0|[1-9]|1[0-4])$' and substring(btrim(r.level) from '([0-9]+)$')::int between split_part(x.band,'-',1)::int and split_part(x.band,'-',2)::int))
      and r.pr_approved_date is not null and r.pr_approved_date<=p_end
  ), req_state as materialized (
    select b.*,
      (select l.status from app_private.report_requisition_logs l where l.doc_id=b.doc_id and l.log_date<=p_end order by l.log_date desc,l.log_id desc limit 1) as last_status,
      exists(select 1 from app_private.report_requisition_logs l where l.doc_id=b.doc_id) as has_logs,
      (select l.log_date from app_private.report_requisition_logs l where l.doc_id=b.doc_id and l.status='filled' and l.log_date<=p_end order by l.log_date desc,l.log_id desc limit 1) as logged_filled_date,
      (select max(o.accepted_date) from app_private.report_offers o where o.doc_id=b.doc_id and o.accepted_date<=p_end and (select count(*) from app_private.report_offers cap where cap.doc_id=b.doc_id and cap.accepted_date is not null and cap.accepted_date<=o.accepted_date and (cap.start_confirmation is distinct from 'did_not_start' or (cap.start_confirmed_at is null or (cap.start_confirmed_at at time zone 'UTC')::date >= o.accepted_date+1))) >= b.head_count) as offer_filled_date
    from base b
  ), eligible as (
    select s.doc_id
    from req_state s
    where (s.last_status is distinct from 'cancel') and (s.has_logs or s.status is distinct from 'cancel')
      and (coalesce(s.offer_filled_date,case when s.last_status='filled' then s.logged_filled_date end) is null or coalesce(s.offer_filled_date,case when s.last_status='filled' then s.logged_filled_date end)>=p_start)
      and (p_period in ('pim','custom') or (case when btrim(coalesce(s.level,'')) ~* '^L?(0|[1-9]|1[0-4])$' then case when substring(btrim(s.level) from '([0-9]+)$')::int<=6 then 30 when substring(btrim(s.level) from '([0-9]+)$')::int<=9 then 45 else 60 end end is not null and p_start<=p_end and s.pr_approved_date+(case when substring(btrim(s.level) from '([0-9]+)$')::int<=6 then 30 when substring(btrim(s.level) from '([0-9]+)$')::int<=9 then 45 else 60 end)>=p_start))
  ), group_docs as (
    select distinct d.group_id
    from eligible e join app_private.report_document_groups d on d.doc_id=e.doc_id where d.group_id is not null
  ), source_rows as (
    select u.group_id,u.week_start,u.applicants_fb,u.applicants_jobthai,u.applicants_jobtopgun,u.applicants_jobdb,u.applicants_jobbkk,u.applicants_linkedin,u.applicants_walkin,u.applicants_referral,u.applicants_others
    from app_private.report_sourcing_weekly_updates u join group_docs g using(group_id) where u.week_start between p_start and p_end
  ), source_channel_rows as (
    select s.group_id,s.week_start,x.label,coalesce(x.applicants,0)::int as applicants
    from source_rows s cross join lateral (values
      ('Facebook',s.applicants_fb),('JobThai',s.applicants_jobthai),('JobTopGun',s.applicants_jobtopgun),('JobsDB',s.applicants_jobdb),('JobBKK',s.applicants_jobbkk),('LinkedIn',s.applicants_linkedin),('Walk-in',s.applicants_walkin),('Referral',s.applicants_referral),('Others',s.applicants_others)
    ) x(label,applicants)
  ), date_scoped_logs as materialized (
    select l.application_id,l.candidate_id,l.recruitment_process,l.result,l.entry_assignment_id,l.outcome_assignment_id
    from app_private.report_recruitment_logs l
    where (l.superseded_at is null or (l.pipeline_reversed and l.superseded_at>=app_private.dashboard_period_cutoff(p_end)))
      and l.recruitment_process in ('Phone Screen','HR Interview','Line Interview','Test','Reference Check','Offer')
      and (l.result=1 or l.recruitment_process='Phone Screen')
      and (case when l.result=1 then coalesce(l.outcome_date,l.log_date) else l.log_date end) between p_start and p_end
  ), relevant_assignments as materialized (
    select a.assignment_id,a.application_id,a.group_id from app_private.report_candidate_application_assignments a
    where a.assignment_id in (select entry_assignment_id from date_scoped_logs union select outcome_assignment_id from date_scoped_logs)
  ), relevant_documents as materialized (
    select dg.doc_group_id,dg.group_id from app_private.report_document_groups dg
    where dg.doc_group_id in (select doc_group_id from report_candidates where doc_group_id is not null)
  ), group_scoped_logs as materialized (
    select l.application_id,l.candidate_id,l.recruitment_process,l.result,btrim(coalesce(c.channel,'')) as channel
    from date_scoped_logs l
    join report_candidates c on c.candidate_id=l.candidate_id
    left join relevant_assignments a on a.assignment_id=case when l.result is null then l.entry_assignment_id else l.outcome_assignment_id end and (l.application_id is null or a.application_id=l.application_id)
    left join relevant_documents dg on dg.doc_group_id=c.doc_group_id
    where (p_channel='all' or btrim(coalesce(c.channel,''))=p_channel)
      and coalesce(a.group_id,c.group_id,dg.group_id) in (select group_id from group_docs)
  ), readable_log_applications as materialized (
    select application_id from (select distinct application_id from group_scoped_logs where application_id is not null) a
    where app_private.can_read_application(a.application_id)
  ), authorized_stage_activity as (
    select l.candidate_id,l.recruitment_process,l.result,
      case when p_channel<>'all' or l.channel in ('Facebook','JobThai','JobTopGun','JobsDB','JobBKK','LinkedIn','Walk-in','Referral','Others') then l.channel else 'Unknown' end as channel
    from group_scoped_logs l
    join readable_log_applications a using(application_id)
  ), stage_counts as materialized (
    -- The report projects counts only. Aggregate candidate membership once for the funnel and sources.
    select recruitment_process as stage,channel,
      count(distinct candidate_id) filter(where result=1)::int as passed,
      count(distinct candidate_id) filter(where recruitment_process='Phone Screen')::int as resumed
    from authorized_stage_activity
    group by grouping sets ((recruitment_process,channel),(recruitment_process))
  ),
  hire_rows as (
    select o.offer_id,o.candidate_id,btrim(coalesce(c.channel,'')) as channel,o.accepted_date,
      row_number() over(partition by o.candidate_id order by o.accepted_date,o.offer_id) as hire_rank
    from app_private.report_offers o join eligible e on e.doc_id=o.doc_id
    join report_candidates c on c.candidate_id=o.candidate_id
    where o.accepted_date between p_start and p_end and (p_channel='all' or btrim(coalesce(c.channel,''))=p_channel)
  ),
  channel_rows as (
    select case when p_channel<>'all' then p_channel when x.label in ('Facebook','JobThai','JobTopGun','JobsDB','JobBKK','LinkedIn','Walk-in','Referral','Others') then x.label else 'Unknown' end as label,
      case when x.label='Facebook' then 'channel_fb' when x.label='JobThai' then 'channel_jobthai' when x.label='JobTopGun' then 'channel_jobtopgun' when x.label='JobsDB' then 'channel_jobdb' when x.label='JobBKK' then 'channel_jobbkk' when x.label='LinkedIn' then 'channel_linkedin' when x.label='Walk-in' then 'channel_walkin' when x.label='Referral' then 'channel_referral' when x.label='Others' then 'channel_others' else 'unknown' end as key,
      coalesce(sum(s.applicants),0)::int as applicants,
      coalesce((select t.passed from stage_counts t where t.stage='Phone Screen' and t.channel=x.label),0) as phone,
      (select count(*)::int from hire_rows h where h.hire_rank=1 and (case when p_channel<>'all' then h.channel when h.channel in ('Facebook','JobThai','JobTopGun','JobsDB','JobBKK','LinkedIn','Walk-in','Referral','Others') then h.channel else 'Unknown' end)=x.label) as hired
    from (select unnest(case when p_channel='all' then array['Facebook','JobThai','JobTopGun','JobsDB','JobBKK','LinkedIn','Walk-in','Referral','Others','Unknown'] else array[p_channel] end) as label) x
    left join source_channel_rows s on (p_channel='all' and s.label=x.label or p_channel<>'all' and s.label=p_channel)
    group by x.label
  ), funnel_stages as (
    select unnest(array['applicants','Resume Screening','Phone Screen','HR Interview','Line Interview','Test','Reference Check','Offer']) as stage,generate_series(1,8) as ordinal
  ), funnel_counts as (
    select fs.stage,fs.ordinal,
      case when fs.stage='applicants' then coalesce((select sum(applicants) from channel_rows),0)::int
           when fs.stage='Resume Screening' then coalesce(t.resumed,0)
           else coalesce(t.passed,0) end as count
    from funnel_stages fs
    left join stage_counts t on t.channel is null and t.stage=case when fs.stage='Resume Screening' then 'Phone Screen' else fs.stage end
  ), funnel_json as (
    select coalesce(jsonb_agg(jsonb_build_object('key',stage,'label',stage,'count',count,'conversionRate',case when previous_count>0 then count::numeric/previous_count else null end,'yieldRate',case when applicant_count>0 then count::numeric/applicant_count else null end,'barRatio',case when applicant_count>0 then least(count::numeric/applicant_count,1) else null end,'segments',segments) order by ordinal),'[]'::jsonb) as rows
    from (select f.*,lag(count) over(order by ordinal) as previous_count,first_value(count) over(order by ordinal) as applicant_count,
      (select coalesce(jsonb_agg(jsonb_build_object('key',c.key,'label',c.label,'count',case when f.stage='applicants' then c.applicants when f.stage='Resume Screening' then coalesce(t.resumed,0) else coalesce(t.passed,0) end,'color',case c.key when 'channel_fb' then '#3B6FE8' when 'channel_jobthai' then '#F28C45' when 'channel_jobtopgun' then '#31B978' when 'channel_jobdb' then '#7666E4' when 'channel_jobbkk' then '#E76683' when 'channel_linkedin' then '#26A6C6' when 'channel_walkin' then '#23B4A4' when 'channel_referral' then '#B477D3' when 'channel_others' then '#70829A' else '#94A3B8' end) order by case c.key when 'channel_fb' then 1 when 'channel_jobthai' then 2 when 'channel_jobtopgun' then 3 when 'channel_jobdb' then 4 when 'channel_jobbkk' then 5 when 'channel_linkedin' then 6 when 'channel_walkin' then 7 when 'channel_referral' then 8 when 'channel_others' then 9 else 10 end),'[]'::jsonb) from channel_rows c left join stage_counts t on t.channel=c.label
        and t.stage=case when f.stage='Resume Screening' then 'Phone Screen' else f.stage end) as segments
      from funnel_counts f) q
  ), reassignment_json as (
    select jsonb_build_object('in',count(*) filter(where a.group_id in (select group_id from group_docs))::int,'out',count(*) filter(where a.from_group_id in (select group_id from group_docs))::int) as values
    from app_private.report_candidate_application_assignments a where a.from_group_id is not null and app_private.can_read_application(a.application_id) and (a.started_at at time zone 'Asia/Bangkok')::date between p_start and p_end
      and (a.group_id in (select group_id from group_docs) or a.from_group_id in (select group_id from group_docs))
  ), options_json as (
    select coalesce(jsonb_agg(channel order by ordinal,channel),'[]'::jsonb) as options from (
      select channel,min(ordinal) as ordinal from (
        select label as channel,ordinal from (values ('Facebook',1),('JobThai',2),('JobTopGun',3),('JobsDB',4),('JobBKK',5),('LinkedIn',6),('Walk-in',7),('Referral',8),('Others',9)) fixed(label,ordinal)
        union all select distinct btrim(c.channel),10 from report_candidates c where nullif(btrim(c.channel),'') is not null
      ) raw_options group by channel
    ) o
  )
  select jsonb_build_object('range',jsonb_build_object('start',p_start,'end',p_end),'reassignments',r.values,'funnelRows',f.rows,'sourceRows',coalesce((select jsonb_agg(jsonb_build_object('key',key,'label',label,'color',case key when 'channel_fb' then '#3B6FE8' when 'channel_jobthai' then '#F28C45' when 'channel_jobtopgun' then '#31B978' when 'channel_jobdb' then '#7666E4' when 'channel_jobbkk' then '#E76683' when 'channel_linkedin' then '#26A6C6' when 'channel_walkin' then '#23B4A4' when 'channel_referral' then '#B477D3' when 'channel_others' then '#70829A' else '#94A3B8' end,'applicants',applicants,'phone',phone,'hired',hired) order by applicants desc,case key when 'channel_fb' then 1 when 'channel_jobthai' then 2 when 'channel_jobtopgun' then 3 when 'channel_jobdb' then 4 when 'channel_jobbkk' then 5 when 'channel_linkedin' then 6 when 'channel_walkin' then 7 when 'channel_referral' then 8 when 'channel_others' then 9 else 10 end) from channel_rows where applicants+phone+hired>0),'[]'::jsonb),'channelOptions',o.options)
from reassignment_json r cross join funnel_json f cross join options_json o;
$$;

create or replace function app_private.dashboard_rejection_events_v1(p_start date,p_end date,p_scope jsonb,p_include_undated boolean)
returns table(event_id text,log_id bigint,application_id uuid,candidate_id text,candidate_name text,group_id text,position_name text,event_date date,stage text,round integer,actor text,main_key text,detail_key text,main_en text,main_th text,detail_en text,detail_th text,requisitions jsonb,scope_context boolean,unresolved_context boolean,undated boolean)
language sql stable security invoker set search_path = '' as $$
with failure_logs as materialized (
  select l.*,d.failure_date from app_private.report_recruitment_logs l
  cross join lateral (select case when l.recruitment_process in ('Phone Screen','HR Interview','Line Interview','Test','Reference Check','Offer') and l.stage_instance_id is not null then l.outcome_date else coalesce(l.outcome_date,l.log_date) end as failure_date) d
  where (d.failure_date between p_start and p_end or (p_include_undated and d.failure_date is null))
    and l.result=0 and ((l.superseded_at is null and l.superseded_by_stage_instance_id is null)
      or (l.pipeline_reversed and l.superseded_at>=app_private.dashboard_period_cutoff(p_end)))
), needed_candidate_ids as materialized (
  select distinct candidate_id from failure_logs
), authorized_candidates as materialized (
  select c.candidate_id,c.name,c.group_id,c.doc_group_id
  from app_private.report_candidates c join needed_candidate_ids n using(candidate_id)
  where app_private.can_read_candidate(c.candidate_id)
), needed_application_ids as materialized (
  select distinct application_id,candidate_id from failure_logs where application_id is not null
), authorized_applications as materialized (
  select a.application_id,a.candidate_id,a.group_id
  from app_private.report_candidate_applications a join needed_application_ids n using(application_id,candidate_id)
  where app_private.can_read_application(a.application_id)
), assignment_history as materialized (
  select a.application_id from authorized_applications a
  where exists (select 1 from app_private.report_candidate_application_assignments h where h.application_id=a.application_id)
), failures as (
  select l.*,c.name candidate_name,a.group_id application_group,
    case when l.outcome_assignment_id is not null then assignment.group_id
      when history.application_id is not null then null
      else coalesce(a.group_id,c.group_id,(select dg.group_id from app_private.report_document_groups dg where dg.doc_group_id=c.doc_group_id limit 1)) end resolved_group,
    case when l.failure_actor in ('company','candidate') then l.failure_actor else 'unclassified' end normalized_actor,
    case when nullif(btrim(l.failure_reason_snapshot->>'main_en'),'') is not null or nullif(btrim(l.failure_reason_snapshot->>'main_th'),'') is not null then coalesce(nullif(l.failure_reason_snapshot->>'main_en',''),l.failure_reason_snapshot->>'main_th') else 'Unclassified reason' end normalized_main_en,
    case when nullif(btrim(l.failure_reason_snapshot->>'main_en'),'') is not null or nullif(btrim(l.failure_reason_snapshot->>'main_th'),'') is not null then coalesce(nullif(l.failure_reason_snapshot->>'main_th',''),l.failure_reason_snapshot->>'main_en') else 'ไม่ได้ระบุเหตุผล' end normalized_main_th,
    case when nullif(btrim(l.failure_reason_snapshot->>'detail_en'),'') is not null or nullif(btrim(l.failure_reason_snapshot->>'detail_th'),'') is not null then coalesce(nullif(l.failure_reason_snapshot->>'detail_en',''),l.failure_reason_snapshot->>'detail_th') else 'Unclassified reason' end normalized_detail_en,
    case when nullif(btrim(l.failure_reason_snapshot->>'detail_en'),'') is not null or nullif(btrim(l.failure_reason_snapshot->>'detail_th'),'') is not null then coalesce(nullif(l.failure_reason_snapshot->>'detail_th',''),l.failure_reason_snapshot->>'detail_en') else 'ไม่ได้ระบุเหตุผล' end normalized_detail_th,
    case when l.failure_reason_snapshot is null or (nullif(btrim(l.failure_reason_snapshot->>'main_en'),'') is null and nullif(btrim(l.failure_reason_snapshot->>'main_th'),'') is null) then to_jsonb('unclassified'::text)
      when l.failure_main_reason_id is not null then to_jsonb(l.failure_main_reason_id::text)
      else jsonb_build_array(coalesce(nullif(l.failure_reason_snapshot->>'main_en',''),l.failure_reason_snapshot->>'main_th'),coalesce(nullif(l.failure_reason_snapshot->>'main_th',''),l.failure_reason_snapshot->>'main_en')) end main_value,
    case when l.failure_reason_snapshot is null or (nullif(btrim(l.failure_reason_snapshot->>'detail_en'),'') is null and nullif(btrim(l.failure_reason_snapshot->>'detail_th'),'') is null) then to_jsonb('unclassified'::text)
      when l.failure_detail_reason_id is not null then to_jsonb(l.failure_detail_reason_id::text)
      else jsonb_build_array(coalesce(nullif(l.failure_reason_snapshot->>'detail_en',''),l.failure_reason_snapshot->>'detail_th'),coalesce(nullif(l.failure_reason_snapshot->>'detail_th',''),l.failure_reason_snapshot->>'detail_en')) end detail_value
  from failure_logs l join authorized_candidates c on c.candidate_id=l.candidate_id
  left join authorized_applications a on a.application_id=l.application_id and a.candidate_id=l.candidate_id
  left join assignment_history history on history.application_id=l.application_id
  left join app_private.report_candidate_application_assignments assignment on assignment.assignment_id=l.outcome_assignment_id and assignment.application_id=l.application_id
  where l.application_id is null or a.application_id is not null
), keyed as (
  select f.*,coalesce(f.application_id::text,f.candidate_id)||':'||coalesce(f.stage_instance_id::text,'legacy-'||f.log_id::text) event_id,
    app_private.dashboard_json_compact_v1(jsonb_build_array(normalized_actor,main_value)) main_key,
    app_private.dashboard_json_compact_v1(jsonb_build_array(app_private.dashboard_json_compact_v1(jsonb_build_array(normalized_actor,main_value)),detail_value)) detail_key
  from failures f
), failure_groups as materialized (
  select distinct resolved_group from failures where resolved_group is not null
), group_links as materialized (
  select dg.group_id,dg.doc_id from failure_groups g join app_private.report_document_groups dg on dg.group_id=g.resolved_group
), scoped_requisitions as materialized (
  select r.doc_id,r.site,r.department,r.position,r.person_in_charge,r.level,r.is_priority
  from (select distinct doc_id from group_links) links join app_private.report_requisitions r using(doc_id)
  where app_private.can_read_requisition(r.doc_id)
    and (coalesce(p_scope->>'headerSite','')='' or r.site=p_scope->>'headerSite')
    and (coalesce(p_scope->>'headerPic','')='' or lower(btrim(coalesce(r.person_in_charge,'')))=lower(p_scope->>'headerPic'))
    and (coalesce((p_scope->>'priorityOnly')::boolean,false)=false or r.is_priority)
    and (jsonb_array_length(coalesce(p_scope->'sites','[]'::jsonb))=0 or r.site in(select jsonb_array_elements_text(p_scope->'sites')))
    and (jsonb_array_length(coalesce(p_scope->'departments','[]'::jsonb))=0 or r.department in(select jsonb_array_elements_text(p_scope->'departments')))
    and (jsonb_array_length(coalesce(p_scope->'levels','[]'::jsonb))=0 or exists(select 1 from jsonb_array_elements_text(p_scope->'levels') x(band) where btrim(coalesce(r.level,'')) ~* '^L?(0|[1-9]|1[0-4])$' and substring(btrim(r.level) from '([0-9]+)$')::int between split_part(x.band,'-',1)::int and split_part(x.band,'-',2)::int))
), group_context as materialized (
  select g.resolved_group,coalesce(max(pg.group_position),min(r.position)) position_name,
    bool_or(dg.group_id is not null) has_links,bool_or(r.doc_id is not null) has_scope_context,
    coalesce(jsonb_agg(jsonb_build_object('doc_id',r.doc_id,'site',r.site,'department',r.department,'position',r.position,'person_in_charge',r.person_in_charge) order by r.doc_id) filter(where r.doc_id is not null),'[]'::jsonb) requisitions
  from failure_groups g
  left join group_links dg on dg.group_id=g.resolved_group
  left join app_private.report_position_groups pg on pg.group_id=dg.group_id
  left join scoped_requisitions r on r.doc_id=dg.doc_id
  group by g.resolved_group
), context_rows as (
  select k.*,context.position_name,coalesce(context.requisitions,'[]'::jsonb) requisitions,context.has_links,context.has_scope_context
  from keyed k left join group_context context using(resolved_group)
)
select c.event_id,c.log_id,c.application_id,c.candidate_id,c.candidate_name,c.resolved_group,c.position_name,c.failure_date,c.recruitment_process,c.round,c.normalized_actor,c.main_key,c.detail_key,
  c.normalized_main_en,c.normalized_main_th,c.normalized_detail_en,c.normalized_detail_th,c.requisitions,coalesce(c.has_scope_context,false),
  c.resolved_group is null or coalesce(c.has_links,false)=false,c.failure_date is null
from context_rows c
$$;

create or replace function public.app_dashboard_bottleneck_summary_v1(
  p_start date,p_end date,p_prior_start date,p_prior_end date,p_scope jsonb default '{}'::jsonb,p_channel text default 'all',p_trend_dates date[] default '{}'
) returns jsonb language plpgsql stable security invoker set search_path='' as $$
declare v_as_of date; v_result jsonb;
begin
  if auth.uid() is null or not app_private.is_recruitment_reader() then raise exception 'RECRUITMENT_READ_NOT_AUTHORIZED'; end if;
  if p_start is null or p_end is null or p_start>p_end or ((p_prior_start is null)<>(p_prior_end is null)) or (p_prior_start is not null and p_prior_start>p_prior_end) then raise exception 'REPORT_RANGE_INVALID'; end if;
  if jsonb_typeof(coalesce(p_scope,'{}'::jsonb))<>'object' or exists(select 1 from jsonb_object_keys(coalesce(p_scope,'{}'::jsonb)) k where k not in ('headerSite','headerPic','priorityOnly','sites','departments','levels')) then raise exception 'REPORT_SCOPE_INVALID'; end if;
  if cardinality(coalesce(p_trend_dates,'{}'::date[]))>8 or exists(select 1 from unnest(coalesce(p_trend_dates,'{}'::date[])) d where d<p_start or d>p_end) then raise exception 'REPORT_RANGE_INVALID'; end if;
  v_as_of:=least(p_end,(now() at time zone 'Asia/Bangkok')::date);
  if exists(select 1 from (select d,lag(d) over(order by ord) prev from unnest(coalesce(p_trend_dates,'{}'::date[])) with ordinality t(d,ord)) x where d is null or d<=prev) then raise exception 'REPORT_RANGE_INVALID'; end if;
  with authorized_candidates as materialized (
    select c.candidate_id,c.name,c.channel from app_private.report_candidates c where app_private.can_read_candidate(c.candidate_id)
  ), authorized_applications as materialized (
    select a.application_id,a.candidate_id,a.group_id from app_private.report_candidate_applications a where app_private.can_read_application(a.application_id)
  ), authorized_logs as materialized (
    select l.* from app_private.report_recruitment_logs l join authorized_candidates c on c.candidate_id=l.candidate_id
      left join authorized_applications a on a.application_id=l.application_id
    where ((l.superseded_at is null and l.superseded_by_stage_instance_id is null) or l.pipeline_reversed)
      and l.recruitment_process in ('Phone Screen','HR Interview','Line Interview','Test','Reference Check','Offer')
      and (l.application_id is null or a.application_id is not null)
  ), direct_rows as (
    select l.stage_instance_id::text attempt_id,l.application_id,l.candidate_id,l.recruitment_process stage,l.round,l.log_id,l.log_date entry_date,
      case when l.result is null then null else l.outcome_date end outcome_date,l.result,l.estimated_action_date due_date,
      (l.pending_edited_at at time zone 'Asia/Bangkok')::date edited_date,(l.record_origin='migration' and l.pending_edited_at is null) unreliable,false invalid_due,
      case when l.migration_note ilike '%outcome-only%' then 'Outcome-only legacy record' when coalesce(l.migration_note,'') ~* '(inferred|clamped)' then 'Inferred or clamped migration date'
        when l.log_date is null then 'Missing or invalid entry date' when l.result is not null and l.outcome_date is null then 'Missing or invalid outcome date'
        when l.outcome_date is not null and l.outcome_date<l.log_date then 'Outcome precedes entry' else null end exclusion,l.entry_assignment_id,l.outcome_assignment_id
    from authorized_logs l where l.stage_instance_id is not null
  ), legacy_grouped as (
    select l.*,coalesce(sum(case when l.result is not null then 1 else 0 end) over(partition by l.application_id,l.recruitment_process,l.round order by l.log_date,l.log_id rows between unbounded preceding and 1 preceding),0)::integer pair_group
    from authorized_logs l where l.stage_instance_id is null
  ), pending_rows as (
    select l.*,row_number() over(partition by l.application_id,l.recruitment_process,l.round,l.pair_group order by l.log_date desc,l.log_id desc) pending_rank from legacy_grouped l where l.result is null
  ), outcome_rows as (
    select l.*,p.log_id pending_log_id,p.log_date pending_log_date,p.estimated_action_date pending_due,p.pending_edited_at pending_edited,p.record_origin pending_origin
    from legacy_grouped l left join lateral(select p.log_id,p.log_date,p.estimated_action_date,p.pending_edited_at,p.record_origin from pending_rows p
      where p.application_id=l.application_id and p.recruitment_process=l.recruitment_process and p.round=l.round and p.pair_group=l.pair_group order by p.log_date desc,p.log_id desc limit 1) p on true where l.result is not null
  ), paired_results as (
    select ('legacy-'||o.log_id::text) attempt_id,o.application_id,o.candidate_id,o.recruitment_process stage,o.round,o.log_id,o.pending_log_date entry_date,coalesce(o.outcome_date,o.log_date) outcome_date,o.result,
      coalesce(o.pending_due,o.estimated_action_date) due_date,(coalesce(o.pending_edited,o.pending_edited_at) at time zone 'Asia/Bangkok')::date edited_date,
      (coalesce(o.pending_origin,o.record_origin)='migration' and coalesce(o.pending_edited,o.pending_edited_at) is null) unreliable,false invalid_due,
      case when o.migration_note ilike '%outcome-only%' then 'Outcome-only legacy record' when coalesce(o.migration_note,'') ~* '(inferred|clamped)' then 'Inferred or clamped migration date'
        when o.pending_log_date is null then 'Missing or invalid entry date'
        when coalesce(o.outcome_date,o.log_date) is null then 'Missing or invalid outcome date'
        when coalesce(o.outcome_date,o.log_date)<o.pending_log_date then 'Outcome precedes entry' else null end exclusion,o.entry_assignment_id,o.outcome_assignment_id from outcome_rows o
  ), standalone_pending as (
    select ('legacy-'||p.log_id::text) attempt_id,p.application_id,p.candidate_id,p.recruitment_process stage,p.round,p.log_id,p.log_date entry_date,null::date outcome_date,null::smallint result,
      p.estimated_action_date due_date,(p.pending_edited_at at time zone 'Asia/Bangkok')::date edited_date,(p.record_origin='migration' and p.pending_edited_at is null) unreliable,false invalid_due,
      case when p.migration_note ilike '%outcome-only%' then 'Outcome-only legacy record' when coalesce(p.migration_note,'') ~* '(inferred|clamped)' then 'Inferred or clamped migration date'
        when p.log_date is null then 'Missing or invalid entry date' else null end exclusion,p.entry_assignment_id,p.outcome_assignment_id from pending_rows p
    where not exists(select 1 from outcome_rows o where o.application_id=p.application_id and o.recruitment_process=p.recruitment_process and o.round=p.round and o.pair_group=p.pair_group and o.pending_log_id=p.log_id)
  ), attempts as materialized (
    select a.*,case when a.exclusion is null and a.entry_date is not null and a.outcome_date is not null then a.outcome_date-a.entry_date end::integer duration
    from (select * from direct_rows union all select * from paired_results union all select * from standalone_pending) a
    ), scoped_req as materialized (
      select r.doc_id,r.site,r.department,r.position,r.person_in_charge,r.level,r.is_priority,r.head_count,r.status,r.created_at,r.pr_approved_date,dg.group_id
      from app_private.report_document_groups dg join app_private.report_requisitions r on r.doc_id=dg.doc_id
      where app_private.can_read_requisition(r.doc_id) and (coalesce(p_scope->>'headerSite','')='' or r.site=p_scope->>'headerSite')
        and (coalesce(p_scope->>'headerPic','')='' or lower(btrim(coalesce(r.person_in_charge,'')))=lower(btrim(p_scope->>'headerPic')))
        and (not coalesce((p_scope->>'priorityOnly')::boolean,false) or r.is_priority)
        and (jsonb_array_length(coalesce(p_scope->'sites','[]'::jsonb))=0 or r.site in(select jsonb_array_elements_text(p_scope->'sites')))
        and (jsonb_array_length(coalesce(p_scope->'departments','[]'::jsonb))=0 or r.department in(select jsonb_array_elements_text(p_scope->'departments')))
        and (jsonb_array_length(coalesce(p_scope->'levels','[]'::jsonb))=0 or exists(select 1 from jsonb_array_elements_text(p_scope->'levels') x(band)
          where btrim(coalesce(r.level,'')) ~* '^L?(0|[1-9]|1[0-4])$' and substring(r.level from '([0-9]+)$')::integer between split_part(x.band,'-',1)::integer and split_part(x.band,'-',2)::integer))
    ), assignments as materialized (
      select aa.* from app_private.report_candidate_application_assignments aa join authorized_applications a using(application_id)
    ), scoped_logs as materialized (
      select l.* from app_private.report_requisition_logs l where exists(select 1 from scoped_req r where r.doc_id=l.doc_id)
    ), scoped_offers as materialized (
      select o.* from app_private.report_offers o where exists(select 1 from scoped_req r where r.doc_id=o.doc_id)
    ), terminal_events as materialized (
      select t.application_id,case when t.recruitment_process in ('Rejected','Withdrawn') or t.stage_instance_id is null then t.log_date else t.outcome_date end terminal_date,t.superseded_at reversed_at
      from app_private.report_recruitment_logs t join authorized_applications a on a.application_id=t.application_id join authorized_candidates c on c.candidate_id=t.candidate_id
      where ((t.superseded_at is null and t.superseded_by_stage_instance_id is null) or t.pipeline_reversed) and (t.recruitment_process in ('Rejected','Withdrawn') or t.result=0)
    ), accepted_apps as materialized (
      select o.application_id,o.accepted_date from app_private.report_offers o where o.application_id is not null and o.accepted_date<=v_as_of and o.start_confirmation is distinct from 'did_not_start'
    ), windows as (
      select 0::bigint ord,p_start starts,v_as_of as_of,p_end display_end
      union all select -1,p_prior_start,least(p_prior_end,v_as_of),p_prior_end where p_start<=v_as_of and p_prior_start<=v_as_of
      union all select ord,coalesce(lag(d) over(order by ord)+1,p_start),least(d,v_as_of),d from unnest(coalesce(p_trend_dates,'{}'::date[])) with ordinality t(d,ord)
    ), summaries as materialized (
      select w.*,report.metrics,report.detail from windows w cross join lateral (
        with assignment_at_date as materialized (
      select distinct on (aa.application_id) aa.application_id,aa.group_id from assignments aa
      where (aa.started_at at time zone 'Asia/Bangkok')::date<=w.as_of and (aa.ended_at is null or (aa.ended_at at time zone 'Asia/Bangkok')::date>w.as_of)
      order by aa.application_id,aa.started_at desc,aa.assignment_id desc
    ), app_context as materialized (
      select a.application_id,a.candidate_id,c.name,coalesce(aa.group_id,a.group_id) group_id
      from authorized_applications a join authorized_candidates c on c.candidate_id=a.candidate_id
      left join assignment_at_date aa on aa.application_id=a.application_id
      where (lower(coalesce(nullif(btrim(c.channel),''),'Others'))=lower(coalesce(nullif(btrim(p_channel),''),'all')) or lower(coalesce(p_channel,'all'))='all')
    ), requisition_history_any as materialized (
      select distinct doc_id from scoped_logs
    ), requisition_history_at_date as materialized (
      select distinct on (doc_id) doc_id,status from scoped_logs where log_date<=w.as_of order by doc_id,log_date asc,log_id desc
    ), requisition_filled_at_date as materialized (
      select doc_id,min(log_date) filled_log_date from scoped_logs where log_date<=w.as_of and status='filled' group by doc_id
    ), offer_by_doc as materialized (
      select doc_id,count(*) filter(where accepted_date<=w.as_of and (start_confirmation is distinct from 'did_not_start'
        or (start_confirmed_at at time zone 'Asia/Bangkok')::date>w.as_of))::integer accepted_at_date,
        max((start_confirmed_at at time zone 'Asia/Bangkok')::date) filter(where start_confirmation='did_not_start'
          and (start_confirmed_at at time zone 'Asia/Bangkok')::date<=w.as_of) no_show_date
      from scoped_offers group by doc_id
    ), req_state as (
      select r.*,case when ha.doc_id is not null then hd.status
        else case when (r.created_at at time zone 'Asia/Bangkok')::date>w.as_of then 'ongoing' else r.status end end state_at_date,
        hf.filled_log_date,coalesce(ob.accepted_at_date,0)::integer accepted_at_date,ob.no_show_date is not null has_no_show,ob.no_show_date
      from scoped_req r left join requisition_history_any ha on ha.doc_id=r.doc_id left join requisition_history_at_date hd on hd.doc_id=r.doc_id
        left join requisition_filled_at_date hf on hf.doc_id=r.doc_id left join offer_by_doc ob on ob.doc_id=r.doc_id
      where (r.created_at at time zone 'Asia/Bangkok')::date<=w.as_of and (r.pr_approved_date is null or r.pr_approved_date<=w.as_of)
    ), open_req as (
      select r.* from req_state r where coalesce(r.state_at_date,'ongoing')<>'cancel'
        and (coalesce(r.state_at_date,'ongoing')<>'filled' or (r.has_no_show and r.no_show_date>=r.filled_log_date))
        and greatest(coalesce(r.head_count,0)-r.accepted_at_date,0)>0
    ), contexts as (
      select c.application_id,c.candidate_id,c.name,c.group_id,count(distinct r.doc_id) filter(where r.doc_id is not null) req_count
      from app_context c left join open_req r on r.group_id=c.group_id group by c.application_id,c.candidate_id,c.name,c.group_id
    ), ranked_attempts as materialized (
      select a.*,count(*) filter(where a.outcome_date is null or a.outcome_date>w.as_of) over(partition by a.application_id)::integer unresolved_count,
        row_number() over(partition by a.application_id order by a.entry_date desc,(a.outcome_date is null or a.outcome_date>w.as_of) desc,a.round desc,a.log_id desc) latest_rank
      from attempts a left join authorized_logs source on source.log_id=a.log_id
      where a.entry_date<=w.as_of and a.exclusion is null
        and (source.superseded_at is null or source.superseded_at>=app_private.dashboard_period_cutoff(w.as_of))
    ), unresolved as (
      select a.* from ranked_attempts a where a.latest_rank=1 and (a.outcome_date is null or a.outcome_date>w.as_of)
    ), terminal_apps as (
      select application_id from terminal_events where terminal_date<=w.as_of and (reversed_at is null or reversed_at>=app_private.dashboard_period_cutoff(w.as_of))
      union select application_id from accepted_apps where accepted_date<=w.as_of
    ), eligible_queue as (
      select u.*,c.name candidate_name,c.group_id,c.req_count,u.unresolved_count>1 conflict,(t.application_id is not null) terminal
      from unresolved u join contexts c on c.application_id=u.application_id left join terminal_apps t on t.application_id=u.application_id
      where c.req_count>0
    ), waiting_rows as (
      select q.*,greatest(w.as_of-q.entry_date,0)::integer wait_days,
        case when q.invalid_due or q.edited_date>w.as_of or (q.unreliable and w.as_of<(now() at time zone 'Asia/Bangkok')::date) then 'unavailable'
          when q.due_date is null then 'unscheduled' when q.due_date<w.as_of then 'overdue' when q.due_date=w.as_of then 'today' else 'upcoming' end status
      from eligible_queue q where not q.terminal and w.starts<=w.as_of
    ), stage_wait as (
      select stage,count(*)::integer waiting,max(wait_days)::integer oldest from waiting_rows group by stage
    ), status_counts as (
      select count(*)::integer waiting,count(*) filter(where status='overdue')::integer overdue,count(*) filter(where status='unavailable')::integer unavailable,
        max(wait_days)::integer longest,count(*) filter(where status='today')::integer today,count(*) filter(where status='upcoming')::integer upcoming,
        count(*) filter(where status='unscheduled')::integer unscheduled,count(*) filter(where conflict)::integer conflicts from waiting_rows
    ), pic_counts as (
      select coalesce(array_agg(distinct r.person_in_charge order by r.person_in_charge) filter(where nullif(btrim(r.person_in_charge),'') is not null),'{}'::text[]) pics
      from waiting_rows w join scoped_req r on r.group_id=w.group_id
    )
    , queue_summary as (
      select sc.*,coalesce((select jsonb_object_agg(stage,jsonb_build_object('waiting',waiting,'oldest',oldest)) from stage_wait where w.ord=0),'{}'::jsonb) stage_wait from status_counts sc
  ), eligible_attempts as (
    select x.* from attempts x join app_context c on c.application_id=x.application_id
    left join authorized_logs source on source.log_id=x.log_id
    where (source.superseded_at is null or source.superseded_at>=app_private.dashboard_period_cutoff(w.as_of))
      and (exists(select 1 from scoped_req r where r.group_id=coalesce((select aa.group_id from assignments aa
        where aa.assignment_id=case when x.result is null then x.entry_assignment_id else x.outcome_assignment_id end and aa.application_id=x.application_id),c.group_id))
      or not exists(select 1 from assignments aa where aa.assignment_id=case when x.result is null then x.entry_assignment_id else x.outcome_assignment_id end and aa.application_id=x.application_id)
        and exists(select 1 from scoped_req r where r.group_id=c.group_id))
  ), completed as (
    select * from eligible_attempts where result is not null and outcome_date between w.starts and w.as_of
  ), valid as (select * from completed where duration is not null and exclusion is null), stage_order as (
    select unnest(array['Phone Screen','HR Interview','Line Interview','Test','Reference Check','Offer']) stage,unnest(array[1,2,3,4,5,6]) ord
  ), completion_stats as (
    select stage,count(*)::integer sample,percentile_cont(.5) within group(order by duration)::numeric median,percentile_cont(.9) within group(order by duration)::numeric p90 from valid where w.ord=0 group by stage
  ), stage_rows as (
    select s.stage,coalesce(c.sample,0) sample,c.median,c.p90,
      coalesce((qs.stage_wait->s.stage->>'waiting')::integer,0) waiting,(qs.stage_wait->s.stage->>'oldest')::integer oldest,s.ord
    from stage_order s cross join queue_summary qs left join completion_stats c using(stage)
  ), primary_row as (select * from stage_rows where median is not null order by median desc,waiting desc,oldest desc nulls last,ord limit 1),
  channel_options as (select coalesce(jsonb_agg(distinct coalesce(nullif(btrim(c.channel),''),'Others') order by coalesce(nullif(btrim(c.channel),''),'Others')),'[]'::jsonb) values
    from authorized_candidates c),
  excluded as (select count(*)::integer n from eligible_attempts where exclusion is not null and ((outcome_date between w.starts and w.as_of) or (outcome_date is null and entry_date<=w.as_of))),
  med as (select percentile_cont(.5) within group(order by duration)::numeric value from valid)
  select jsonb_build_object('waiting',qs.waiting,'median',med.value,'overdue',qs.overdue,'longest',qs.longest,'unavailable',qs.unavailable) metrics,
    case when w.ord=0 then jsonb_build_object('asOf',w.as_of,'start',w.starts,'future',w.starts>w.as_of,'channel',coalesce(p_channel,'all'),
    'stages',coalesce((select jsonb_agg(jsonb_build_object('stage',stage,'sample',sample,'median',median,'p90',p90,'waiting',waiting,'oldest',oldest) order by ord) from stage_rows),'[]'::jsonb),
    'primary',(select jsonb_build_object('stage',stage,'sample',sample,'median',median,'p90',p90,'waiting',waiting,'oldest',oldest) from primary_row),
    'excluded',(select n from excluded),'conflicts',qs.conflicts,'statusCounts',jsonb_build_object('overdue',qs.overdue,'today',qs.today,'upcoming',qs.upcoming,'unscheduled',qs.unscheduled,'unavailable',qs.unavailable),'picOptions',to_jsonb((select pics from pic_counts)),'channelOptions',(select values from channel_options)) end detail
    from med cross join queue_summary qs
      ) report
    )
  select s.detail || jsonb_build_object('metrics',s.metrics,'priorMetrics',(select metrics from summaries where ord=-1),
    'priorRange',case when p_prior_start is null then null else jsonb_build_object('start',p_prior_start,'end',p_prior_end) end,
    'trends',coalesce((select jsonb_agg(metrics || jsonb_build_object('date',display_end,'overdue',case when (metrics->>'unavailable')::integer>0 then null else metrics->'overdue' end) order by ord) from summaries where ord>0),'[]'::jsonb))
  into v_result from summaries s where s.ord=0;
  return v_result;
end; $$;

create or replace function public.app_dashboard_bottleneck_queue_v1(
  p_as_of date,p_scope jsonb,p_channel text,p_stage text default null,p_status text default null,p_pic text default null,p_search text default '',
  p_after_value text default null,p_after_id text default null,p_before_value text default null,p_before_id text default null,p_limit integer default 20
) returns jsonb language plpgsql stable security invoker set search_path='' as $$
declare v_resolved_status text; v_has_more boolean:=false; v_has_more_before boolean:=false; v_rows jsonb; v_first_value text; v_first_id text; v_last_value text; v_last_id text; v_search text:=lower(case when btrim(coalesce(p_search,'')) ~* '^(CAN|GRP)-[0-9]+$' then upper(split_part(btrim(p_search),'-',1))||'-'||lpad(split_part(btrim(p_search),'-',2),greatest(5,length(split_part(btrim(p_search),'-',2))),'0') else btrim(coalesce(p_search,'')) end);
begin
  if auth.uid() is null or not app_private.is_recruitment_reader() then raise exception 'RECRUITMENT_READ_NOT_AUTHORIZED'; end if;
  if p_as_of is null or p_limit is null or p_limit<1 or p_limit>20 or (p_after_value is null)<>(p_after_id is null)
    or (p_before_value is null)<>(p_before_id is null) or ((p_after_value is not null)::integer+(p_before_value is not null)::integer)>1
    or (p_after_value is null and p_before_value is null and (p_after_id is not null or p_before_id is not null)) then raise exception 'BOTTLENECK_CURSOR_INVALID'; end if;
  if p_status is not null and p_status not in ('auto','overdue','today','upcoming','unscheduled','unavailable') then raise exception 'BOTTLENECK_FILTER_INVALID'; end if;
  if p_stage is not null and p_stage not in ('Phone Screen','HR Interview','Line Interview','Test','Reference Check','Offer') then raise exception 'BOTTLENECK_FILTER_INVALID'; end if;
  if length(coalesce(p_search,''))>200 or jsonb_typeof(coalesce(p_scope,'{}'::jsonb))<>'object'
    or exists(select 1 from jsonb_object_keys(coalesce(p_scope,'{}'::jsonb)) k where k not in ('headerSite','headerPic','priorityOnly','sites','departments','levels')) then raise exception 'BOTTLENECK_FILTER_INVALID'; end if;
  with authorized_candidates as materialized (
    select c.candidate_id,c.name,c.channel from app_private.report_candidates c where app_private.can_read_candidate(c.candidate_id)
  ), authorized_applications as materialized (
    select a.application_id,a.candidate_id,a.group_id from app_private.report_candidate_applications a where app_private.can_read_application(a.application_id)
  ), authorized_logs as materialized (
    select l.* from app_private.report_recruitment_logs l join authorized_candidates c on c.candidate_id=l.candidate_id
      left join authorized_applications a on a.application_id=l.application_id
    where ((l.superseded_at is null and l.superseded_by_stage_instance_id is null) or (l.pipeline_reversed and l.superseded_at>=app_private.dashboard_period_cutoff(p_as_of)))
      and l.recruitment_process in ('Phone Screen','HR Interview','Line Interview','Test','Reference Check','Offer')
      and (l.application_id is null or a.application_id is not null)
  ), direct_rows as (
    select l.stage_instance_id::text attempt_id,l.application_id,l.candidate_id,l.recruitment_process stage,l.round,l.log_id,l.log_date entry_date,
      case when l.result is null then null else l.outcome_date end outcome_date,l.result,l.estimated_action_date due_date,
      (l.pending_edited_at at time zone 'Asia/Bangkok')::date edited_date,
      (l.record_origin='migration' and l.pending_edited_at is null) unreliable,false invalid_due,
      case when l.migration_note ilike '%outcome-only%' then 'Outcome-only legacy record' when coalesce(l.migration_note,'') ~* '(inferred|clamped)' then 'Inferred or clamped migration date'
        when l.log_date is null then 'Missing or invalid entry date' when l.result is not null and l.outcome_date is null then 'Missing or invalid outcome date'
        when l.outcome_date is not null and l.outcome_date<l.log_date then 'Outcome precedes entry' else null end exclusion,
      l.entry_assignment_id,l.outcome_assignment_id
    from authorized_logs l where l.stage_instance_id is not null
  ), legacy_grouped as (
    select l.*,coalesce(sum(case when l.result is not null then 1 else 0 end) over(partition by l.application_id,l.recruitment_process,l.round
      order by l.log_date,l.log_id rows between unbounded preceding and 1 preceding),0)::integer pair_group
    from authorized_logs l where l.stage_instance_id is null
  ), pending_rows as (
    select l.*,row_number() over(partition by l.application_id,l.recruitment_process,l.round,l.pair_group order by l.log_date desc,l.log_id desc) pending_rank
    from legacy_grouped l where l.result is null
  ), outcome_rows as (
    select l.*,p.log_id pending_log_id,p.log_date pending_log_date,p.estimated_action_date pending_due,p.pending_edited_at pending_edited,p.record_origin pending_origin
    from legacy_grouped l left join lateral (select p.log_id,p.log_date,p.estimated_action_date,p.pending_edited_at,p.record_origin from pending_rows p
      where p.application_id=l.application_id and p.recruitment_process=l.recruitment_process and p.round=l.round and p.pair_group=l.pair_group
      order by p.log_date desc,p.log_id desc limit 1) p on true where l.result is not null
  ), paired_results as (
    select ('legacy-'||o.log_id::text) attempt_id,o.application_id,o.candidate_id,o.recruitment_process stage,o.round,o.log_id,o.pending_log_date entry_date,
      coalesce(o.outcome_date,o.log_date) outcome_date,o.result,coalesce(o.pending_due,o.estimated_action_date) due_date,(coalesce(o.pending_edited,o.pending_edited_at) at time zone 'Asia/Bangkok')::date edited_date,
      (coalesce(o.pending_origin,o.record_origin)='migration' and coalesce(o.pending_edited,o.pending_edited_at) is null) unreliable,false invalid_due,
      case when o.migration_note ilike '%outcome-only%' then 'Outcome-only legacy record' when coalesce(o.migration_note,'') ~* '(inferred|clamped)' then 'Inferred or clamped migration date'
        when o.pending_log_date is null then 'Missing or invalid entry date'
        when coalesce(o.outcome_date,o.log_date) is null then 'Missing or invalid outcome date'
        when coalesce(o.outcome_date,o.log_date)<o.pending_log_date then 'Outcome precedes entry' else null end exclusion,o.entry_assignment_id,o.outcome_assignment_id
    from outcome_rows o
  ), standalone_pending as (
    select ('legacy-'||p.log_id::text) attempt_id,p.application_id,p.candidate_id,p.recruitment_process stage,p.round,p.log_id,p.log_date entry_date,
      null::date outcome_date,null::smallint result,p.estimated_action_date due_date,(p.pending_edited_at at time zone 'Asia/Bangkok')::date edited_date,
      (p.record_origin='migration' and p.pending_edited_at is null) unreliable,false invalid_due,
      case when p.migration_note ilike '%outcome-only%' then 'Outcome-only legacy record' when coalesce(p.migration_note,'') ~* '(inferred|clamped)' then 'Inferred or clamped migration date'
        when p.log_date is null then 'Missing or invalid entry date' else null end exclusion,p.entry_assignment_id,p.outcome_assignment_id
    from pending_rows p where not exists(select 1 from outcome_rows o where o.application_id=p.application_id and o.recruitment_process=p.recruitment_process
      and o.round=p.round and o.pair_group=p.pair_group and o.pending_log_id=p.log_id)
  ), attempts as (
    select a.*,case when a.exclusion is null and a.entry_date is not null and a.outcome_date is not null then a.outcome_date-a.entry_date end::integer duration
    from (select * from direct_rows union all select * from paired_results union all select * from standalone_pending) a
  ), assignment_at_date as materialized (
    select distinct on (aa.application_id) aa.application_id,aa.group_id from app_private.report_candidate_application_assignments aa
    where (aa.started_at at time zone 'Asia/Bangkok')::date<=p_as_of and (aa.ended_at is null or (aa.ended_at at time zone 'Asia/Bangkok')::date>p_as_of)
    order by aa.application_id,aa.started_at desc,aa.assignment_id desc
  ), app_context as materialized (
    select a.application_id,a.candidate_id,c.name,coalesce(aa.group_id,a.group_id) group_id,
      lower(coalesce(nullif(btrim(c.channel),''),'Others')) channel_key
    from authorized_applications a join authorized_candidates c on c.candidate_id=a.candidate_id
    left join assignment_at_date aa on aa.application_id=a.application_id
    where (lower(coalesce(nullif(btrim(c.channel),''),'Others'))=lower(coalesce(nullif(btrim(p_channel),''),'all')) or lower(coalesce(p_channel,'all'))='all')
  ), scoped_req as (
    select r.doc_id,r.site,r.department,r.position,r.person_in_charge,r.level,r.is_priority,r.head_count,r.status,r.created_at,r.pr_approved_date,dg.group_id
    from app_private.report_document_groups dg join app_private.report_requisitions r on r.doc_id=dg.doc_id
    where app_private.can_read_requisition(r.doc_id)
      and (coalesce(p_scope->>'headerSite','')='' or r.site=p_scope->>'headerSite')
      and (coalesce(p_scope->>'headerPic','')='' or lower(btrim(coalesce(r.person_in_charge,'')))=lower(btrim(p_scope->>'headerPic')))
      and (not coalesce((p_scope->>'priorityOnly')::boolean,false) or r.is_priority)
      and (jsonb_array_length(coalesce(p_scope->'sites','[]'::jsonb))=0 or r.site in(select jsonb_array_elements_text(p_scope->'sites')))
      and (jsonb_array_length(coalesce(p_scope->'departments','[]'::jsonb))=0 or r.department in(select jsonb_array_elements_text(p_scope->'departments')))
      and (jsonb_array_length(coalesce(p_scope->'levels','[]'::jsonb))=0 or exists(select 1 from jsonb_array_elements_text(p_scope->'levels') x(band)
        where btrim(coalesce(r.level,'')) ~* '^L?(0|[1-9]|1[0-4])$' and substring(r.level from '([0-9]+)$')::integer between split_part(x.band,'-',1)::integer and split_part(x.band,'-',2)::integer))
  ), requisition_history_any as materialized (
    select distinct doc_id from app_private.report_requisition_logs
  ), requisition_history_at_date as materialized (
    select distinct on (doc_id) doc_id,status from app_private.report_requisition_logs where log_date<=p_as_of order by doc_id,log_date asc,log_id desc
  ), requisition_filled_at_date as materialized (
    select doc_id,min(log_date) filled_log_date from app_private.report_requisition_logs where log_date<=p_as_of and status='filled' group by doc_id
  ), offer_by_doc as materialized (
    select doc_id,count(*) filter(where accepted_date<=p_as_of and (start_confirmation is distinct from 'did_not_start'
      or (start_confirmed_at at time zone 'Asia/Bangkok')::date>p_as_of))::integer accepted_at_date,
      max((start_confirmed_at at time zone 'Asia/Bangkok')::date) filter(where start_confirmation='did_not_start'
        and (start_confirmed_at at time zone 'Asia/Bangkok')::date<=p_as_of) no_show_date
    from app_private.report_offers group by doc_id
  ), req_state as (
    select r.*,case when ha.doc_id is not null then hd.status
      else case when (r.created_at at time zone 'Asia/Bangkok')::date>p_as_of then 'ongoing' else r.status end end state_at_date,
      hf.filled_log_date,coalesce(ob.accepted_at_date,0)::integer accepted_at_date,ob.no_show_date is not null has_no_show,ob.no_show_date
    from scoped_req r left join requisition_history_any ha on ha.doc_id=r.doc_id left join requisition_history_at_date hd on hd.doc_id=r.doc_id
      left join requisition_filled_at_date hf on hf.doc_id=r.doc_id left join offer_by_doc ob on ob.doc_id=r.doc_id
    where (r.created_at at time zone 'Asia/Bangkok')::date<=p_as_of and (r.pr_approved_date is null or r.pr_approved_date<=p_as_of)
  ), open_req as (
    select r.* from req_state r where coalesce(r.state_at_date,'ongoing')<>'cancel'
      and (coalesce(r.state_at_date,'ongoing')<>'filled' or (r.has_no_show and r.no_show_date>=r.filled_log_date))
      and greatest(coalesce(r.head_count,0)-r.accepted_at_date,0)>0
  ), contexts as (
    select c.application_id,c.candidate_id,c.name,c.group_id,count(distinct r.doc_id) filter(where r.doc_id is not null) req_count
    from app_context c left join open_req r on r.group_id=c.group_id group by c.application_id,c.candidate_id,c.name,c.group_id
  ), ranked_attempts as materialized (
    select a.*,count(*) filter(where a.outcome_date is null or a.outcome_date>p_as_of) over(partition by a.application_id)::integer unresolved_count,
      row_number() over(partition by a.application_id order by a.entry_date desc,(a.outcome_date is null or a.outcome_date>p_as_of) desc,a.round desc,a.log_id desc) latest_rank
    from attempts a left join authorized_logs source on source.log_id=a.log_id
    where a.entry_date<=p_as_of and a.exclusion is null
  ), unresolved as (
    select a.* from ranked_attempts a where a.latest_rank=1 and (a.outcome_date is null or a.outcome_date>p_as_of)
  ), terminal_apps as materialized (
    select t.application_id from app_private.report_recruitment_logs t join authorized_applications allowed_a on allowed_a.application_id=t.application_id
      join authorized_candidates allowed_c on allowed_c.candidate_id=t.candidate_id
    where t.application_id is not null and ((t.superseded_at is null and t.superseded_by_stage_instance_id is null)
      or (t.pipeline_reversed and t.superseded_at>=app_private.dashboard_period_cutoff(p_as_of)))
      and (t.recruitment_process in ('Rejected','Withdrawn') or t.result=0)
      and case when t.recruitment_process in ('Rejected','Withdrawn') or t.stage_instance_id is null then t.log_date else t.outcome_date end<=p_as_of
    group by t.application_id
    union
    select o.application_id from app_private.report_offers o where o.application_id is not null and o.accepted_date<=p_as_of and o.start_confirmation is distinct from 'did_not_start'
  ), eligible_queue as (
    select u.*,c.name candidate_name,c.group_id,c.req_count,u.unresolved_count>1 conflict,(t.application_id is not null) terminal
    from unresolved u join contexts c on c.application_id=u.application_id left join terminal_apps t on t.application_id=u.application_id where c.req_count>0
  ), normalized_queue as (
    select q.*,greatest(p_as_of-q.entry_date,0)::integer wait_days,
      case when q.invalid_due or q.edited_date>p_as_of or (q.unreliable and p_as_of<(now() at time zone 'Asia/Bangkok')::date) then 'unavailable'
        when q.due_date is null then 'unscheduled' when q.due_date<p_as_of then 'overdue' when q.due_date=p_as_of then 'today' else 'upcoming' end status
    from eligible_queue q where not q.terminal
  ), queue_status as (
    select case when p_status='auto' then case when exists(select 1 from normalized_queue where status='overdue') then 'overdue' end else p_status end resolved
  ), queue_source as (
    select q.*,lpad(case when status='overdue' then '0' else '1' end,1,'0')||':'||coalesce(to_char(due_date,'YYYY-MM-DD'),'9999-12-31')||':'||lpad(greatest(0,999999-wait_days)::text,6,'0') sort_value
    from normalized_queue q
  ), eligible as materialized (
    select q.* from queue_source q
    where (p_stage is null or q.stage=p_stage) and ((select resolved from queue_status) is null or q.status=(select resolved from queue_status))
      and (nullif(btrim(p_pic),'') is null or exists(select 1 from open_req r where r.group_id=q.group_id and lower(btrim(coalesce(r.person_in_charge,'')))=lower(btrim(p_pic))))
      and (v_search='' or concat_ws(' ',q.candidate_id,
        case when q.candidate_id ~* '^CAN-[0-9]+$' then 'CAN-'||lpad(split_part(q.candidate_id,'-',2),greatest(5,length(split_part(q.candidate_id,'-',2))),'0') else q.candidate_id end,
        q.group_id,case when q.group_id ~* '^GRP-[0-9]+$' then 'GRP-'||lpad(split_part(q.group_id,'-',2),greatest(5,length(split_part(q.group_id,'-',2))),'0') else q.group_id end,
        q.candidate_name,q.application_id::text,q.stage) ilike '%'||v_search||'%'
        or exists(select 1 from scoped_req r where r.group_id=q.group_id and concat_ws(' ',r.group_id,
          case when r.group_id ~* '^GRP-[0-9]+$' then 'GRP-'||lpad(split_part(r.group_id,'-',2),greatest(5,length(split_part(r.group_id,'-',2))),'0') else r.group_id end,
          r.doc_id,r.position,r.site,r.department,r.person_in_charge) ilike '%'||v_search||'%'))
  ),
  anchored as (
    select e.*,case when p_after_value is not null then (e.sort_value,e.application_id::text)>(p_after_value,p_after_id)
      when p_before_value is not null then (e.sort_value,e.application_id::text)<(p_before_value,p_before_id) else true end matches_cursor
    from eligible e
  ), page_raw as (
    select * from anchored where matches_cursor order by
      case when p_before_value is not null then sort_value end desc,
      case when p_before_value is not null then application_id::text end desc,
      case when p_before_value is null then sort_value end asc,
      case when p_before_value is null then application_id::text end asc
    limit p_limit+1
  ), selected as (select * from page_raw order by
      case when p_before_value is not null then sort_value end asc,
      case when p_before_value is not null then application_id::text end asc,
      case when p_before_value is null then sort_value end asc,
      case when p_before_value is null then application_id::text end asc limit p_limit),
  page_stats as (select min(sort_value) first_value,max(sort_value) last_value,
      (array_agg(application_id::text order by sort_value,application_id::text))[1] first_id,
      (array_agg(application_id::text order by sort_value desc,application_id::text desc))[1] last_id from selected),
  extra as (select count(*)::integer n from page_raw),
  items as (select coalesce(jsonb_agg(jsonb_build_object(
      'candidate',jsonb_build_object('candidate_id',s.candidate_id,'name',s.candidate_name,'application_id',s.application_id),
      'instance',jsonb_build_object('id',s.attempt_id,'logId',s.log_id,'candidateId',s.candidate_id,'applicationId',s.application_id,'groupId',s.group_id,
        'stage',s.stage,'round',s.round,'entry',s.entry_date,'outcome',s.outcome_date,'result',s.result,'due',s.due_date,'edited',s.edited_date,
        'unreliable',s.unreliable,'invalidDue',s.invalid_due,'duration',s.duration,'exclusion',s.exclusion),
      'requisitions',coalesce(detail.rows,'[]'::jsonb),'wait',s.wait_days,'status',s.status,'conflict',s.conflict) order by s.sort_value,s.application_id),'[]'::jsonb) rows
    from selected s cross join lateral(select jsonb_agg(jsonb_build_object('doc_id',r.doc_id,'position',r.position,'site',r.site,'department',r.department,'person_in_charge',r.person_in_charge) order by r.doc_id) rows
      from scoped_req r where r.group_id=s.group_id) detail)
  select (select n>p_limit from extra),(p_after_value is not null or (p_before_value is not null and (select n>p_limit from extra))),
    page_stats.first_value,page_stats.first_id,page_stats.last_value,page_stats.last_id,items.rows,coalesce((select resolved from queue_status),'all')
  into v_has_more,v_has_more_before,v_first_value,v_first_id,v_last_value,v_last_id,v_rows,v_resolved_status
  from page_stats cross join extra cross join items;
  if p_before_value is not null then v_has_more:=true; end if;
  return jsonb_build_object('rows',v_rows,'resolvedStatus',v_resolved_status,'hasMore',v_has_more,'hasMoreBefore',v_has_more_before,
    'nextCursor',case when v_has_more and v_last_id is not null then jsonb_build_object('value',v_last_value,'id',v_last_id) else null end,
    'previousCursor',case when v_has_more_before and v_first_id is not null then jsonb_build_object('value',v_first_value,'id',v_first_id) else null end);
end; $$;
