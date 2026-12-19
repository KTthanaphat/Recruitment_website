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
