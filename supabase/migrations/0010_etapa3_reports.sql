-- supabase/migrations/0010_etapa3_reports.sql
begin;

create index if not exists leads_owner_created_sp_idx
  on public.leads (owner_id, ((created_at at time zone 'America/Sao_Paulo')));
create index if not exists lead_activities_owner_created_sp_idx
  on public.lead_activities (owner_id, ((created_at at time zone 'America/Sao_Paulo')));
create index if not exists lead_activities_owner_type_created_idx
  on public.lead_activities (owner_id, type, created_at desc);
create index if not exists clients_owner_created_sp_idx
  on public.clients (owner_id, ((created_at at time zone 'America/Sao_Paulo')));
create index if not exists clients_owner_niche_idx
  on public.clients (owner_id, niche);
create index if not exists contracts_owner_service_idx
  on public.contracts (owner_id, service, status);
create index if not exists projects_owner_created_sp_idx
  on public.projects (owner_id, ((created_at at time zone 'America/Sao_Paulo')));
create index if not exists projects_owner_completed_sp_idx
  on public.projects (owner_id, ((completed_at at time zone 'America/Sao_Paulo')))
  where completed_at is not null;
create index if not exists project_tasks_owner_due_status_idx
  on public.project_tasks (owner_id, due_date, status)
  where status in ('pending', 'in_progress');
create index if not exists project_revisions_owner_status_project_idx
  on public.project_revisions (owner_id, status, project_id)
  where status in ('requested', 'in_progress');

create or replace function public.report_require_session()
returns void
language plpgsql
stable
security invoker
set search_path = ''
as $$
begin
  if auth.uid() is null then
    raise exception 'Sessão autenticada necessária.' using errcode = '42501';
  end if;
end;
$$;

create or replace function public.report_validate_period(p_start timestamptz, p_end timestamptz)
returns void
language plpgsql
stable
security invoker
set search_path = ''
as $$
declare
  v_local_days integer;
begin
  perform public.report_require_session();
  if p_start is null or p_end is null or p_end <= p_start then
    raise exception 'Período inválido: informe início anterior ao fim exclusivo.' using errcode = '22023';
  end if;
  if (p_start at time zone 'America/Sao_Paulo')::time <> time '00:00:00'
    or (p_end at time zone 'America/Sao_Paulo')::time <> time '00:00:00' then
    raise exception 'O período deve começar e terminar à meia-noite em America/Sao_Paulo.' using errcode = '22023';
  end if;
  v_local_days := ((p_end at time zone 'America/Sao_Paulo')::date
    - (p_start at time zone 'America/Sao_Paulo')::date);
  if v_local_days > 1095 then
    raise exception 'O período não pode exceder 1095 dias.' using errcode = '22023';
  end if;
end;
$$;

create or replace function public.report_normalize_niche(p_niche text)
returns text
language plpgsql
immutable
security invoker
set search_path = ''
as $$
declare
  v_niche text := nullif(pg_catalog.btrim(p_niche), '');
begin
  if v_niche is null then
    return null;
  end if;
  if not (v_niche = any (array[
    'barbearia', 'manicure', 'nail_designer', 'salao_beleza', 'restaurante',
    'pizzaria', 'hamburgueria', 'lanchonete', 'cafeteria', 'clinica_estetica',
    'imobiliaria', 'construtora', 'advogado', 'bar', 'comercio', 'outros'
  ])) then
    raise exception 'Nicho inválido para o relatório.' using errcode = '22023';
  end if;
  return v_niche;
end;
$$;

create or replace function public.report_bucket(p_start timestamptz, p_end timestamptz)
returns text
language sql
stable
security invoker
set search_path = ''
as $$
  select case
    when ((p_end at time zone 'America/Sao_Paulo')::date
      - (p_start at time zone 'America/Sao_Paulo')::date) <= 31 then 'day'
    when ((p_end at time zone 'America/Sao_Paulo')::date
      - (p_start at time zone 'America/Sao_Paulo')::date) <= 180 then 'week'
    else 'month'
  end;
$$;

create or replace function public.report_buckets(p_start timestamptz, p_end timestamptz)
returns table (bucket_start timestamp, label text)
language sql
stable
security invoker
set search_path = ''
as $$
  with bounds as (
    select public.report_bucket(p_start, p_end) as unit,
      pg_catalog.date_trunc(public.report_bucket(p_start, p_end), p_start at time zone 'America/Sao_Paulo') as first_bucket,
      pg_catalog.date_trunc(
        public.report_bucket(p_start, p_end),
        (p_end - interval '1 microsecond') at time zone 'America/Sao_Paulo'
      ) as last_bucket
  )
  select series.bucket_start, pg_catalog.to_char(series.bucket_start, 'YYYY-MM-DD') as label
  from bounds b
  cross join lateral pg_catalog.generate_series(
    b.first_bucket,
    b.last_bucket,
    case b.unit
      when 'day' then interval '1 day'
      when 'week' then interval '7 days'
      else interval '1 month'
    end
  ) as series(bucket_start);
$$;

create or replace function public.report_rate(p_numerator bigint, p_denominator bigint)
returns numeric
language sql
immutable
security invoker
set search_path = ''
as $$
  select case when coalesce(p_denominator, 0) = 0 then null
    else p_numerator::numeric / p_denominator::numeric end;
$$;

create or replace function public.report_export_scope(
  p_module text,
  p_start timestamptz,
  p_end timestamptz,
  p_niche text,
  p_city text,
  p_status text,
  p_service text
)
returns text
language sql
immutable
security invoker
set search_path = ''
as $$
  select pg_catalog.md5(pg_catalog.jsonb_build_array(
    p_module,
    pg_catalog.round(extract(epoch from p_start) * 1000000)::bigint,
    pg_catalog.round(extract(epoch from p_end) * 1000000)::bigint,
    coalesce(p_niche, ''), coalesce(p_city, ''), coalesce(p_status, ''), coalesce(p_service, '')
  )::text);
$$;

create or replace view public.report_client_dimensions
with (security_invoker = true)
as
select
  c.id as client_id,
  c.name as client_name,
  c.status,
  c.city,
  c.state,
  case when linked.lead_id is not null then linked.niche else c.niche end as niche,
  c.source,
  c.created_at,
  c.converted_at,
  latest_contract.service,
  linked.lead_id as linked_lead_id
from public.clients c
left join lateral (
  select lc.lead_id, l.niche
  from public.lead_client_links lc
  join public.leads l on l.id = lc.lead_id and l.owner_id = lc.owner_id
  where lc.owner_id = c.owner_id and lc.client_id = c.id
  order by lc.converted_at desc, lc.id desc
  limit 1
) linked on true
left join lateral (
  select ct.service
  from public.contracts ct
  where ct.owner_id = c.owner_id and ct.client_id = c.id
  order by ct.contracted_at desc, ct.created_at desc, ct.id desc
  limit 1
) latest_contract on true;

create or replace view public.report_project_dimensions
with (security_invoker = true)
as
select
  p.id as project_id,
  p.client_id,
  p.contract_id,
  p.source_link_id,
  p.name as project_name,
  p.service,
  p.status,
  p.start_date,
  p.due_date,
  p.completed_at,
  p.delivered_at,
  p.created_at,
  p.contracted_value,
  cd.client_name,
  cd.niche,
  cd.city,
  cd.state
from public.projects p
join public.report_client_dimensions cd on cd.client_id = p.client_id;

create or replace view public.report_financial_entries
with (security_invoker = true)
as
select
  'receipt'::text as kind,
  'posted'::text as status,
  p.id as entry_id,
  p.contract_id,
  null::uuid as project_id,
  ct.client_id,
  p.received_at as occurred_at,
  null::date as due_date,
  p.amount,
  p.payment_method,
  null::uuid as category_id,
  null::text as category_name,
  ct.service,
  cd.niche,
  cd.city,
  cd.state
from public.financial_payments p
join public.contracts ct on ct.id = p.contract_id and ct.owner_id = p.owner_id
join public.report_client_dimensions cd on cd.client_id = ct.client_id
where p.type = 'receipt'
union all
select
  'refund'::text,
  'posted'::text,
  p.id,
  p.contract_id,
  null::uuid,
  ct.client_id,
  p.received_at,
  null::date,
  p.amount,
  p.payment_method,
  null::uuid,
  null::text,
  ct.service,
  cd.niche,
  cd.city,
  cd.state
from public.financial_payments p
join public.contracts ct on ct.id = p.contract_id and ct.owner_id = p.owner_id
join public.report_client_dimensions cd on cd.client_id = ct.client_id
where p.type = 'refund'
union all
select
  'expense'::text,
  e.status,
  e.id,
  e.contract_id,
  e.project_id,
  coalesce(ct.client_id, pj.client_id),
  case when e.paid_at is not null then e.paid_at
    else (e.expense_date::timestamp at time zone 'America/Sao_Paulo') end,
  e.due_date,
  e.amount,
  e.payment_method,
  e.category_id,
  cat.name,
  coalesce(ct.service, pj.service),
  cd.niche,
  cd.city,
  cd.state
from public.financial_expenses e
left join public.contracts ct on ct.id = e.contract_id and ct.owner_id = e.owner_id
left join public.projects pj on pj.id = e.project_id and pj.owner_id = e.owner_id
left join public.expense_categories cat on cat.id = e.category_id and cat.owner_id = e.owner_id
left join public.report_client_dimensions cd on cd.client_id = coalesce(ct.client_id, pj.client_id);

create or replace view public.report_consolidated_facts
with (security_invoker = true)
as
select
  'lead'::text as entity_type,
  l.id as entity_id,
  l.created_at as occurred_at,
  l.niche,
  l.city,
  l.state,
  l.offered_service as service,
  l.status,
  l.estimated_value,
  l.negotiated_value,
  l.contracted_value,
  0::numeric as contract_value,
  0::numeric as project_value,
  0::numeric as receipt_value,
  0::numeric as refund_value,
  0::numeric as expense_value
from public.leads l
union all
select
  'client', c.client_id, c.created_at, c.niche, c.city, c.state, c.service, c.status,
  0::numeric, 0::numeric, 0::numeric, 0::numeric, 0::numeric, 0::numeric, 0::numeric, 0::numeric
from public.report_client_dimensions c
union all
select
  'project', p.project_id, p.created_at, p.niche, p.city, p.state, p.service, p.status,
  0::numeric, 0::numeric, 0::numeric, 0::numeric, p.contracted_value, 0::numeric, 0::numeric, 0::numeric
from public.report_project_dimensions p
union all
select
  'contract', ct.id, (ct.contracted_at::timestamp at time zone 'America/Sao_Paulo'),
  cd.niche, cd.city, cd.state, ct.service, ct.status,
  0::numeric, 0::numeric, 0::numeric, ct.total_value, 0::numeric, 0::numeric, 0::numeric, 0::numeric
from public.contracts ct
join public.report_client_dimensions cd on cd.client_id = ct.client_id
where ct.status = 'active'
union all
select
  'payment', f.entry_id, f.occurred_at, f.niche, f.city, f.state, f.service, f.kind,
  0::numeric, 0::numeric, 0::numeric, 0::numeric, 0::numeric,
  case when f.kind = 'receipt' then f.amount else 0::numeric end,
  case when f.kind = 'refund' then f.amount else 0::numeric end,
  0::numeric
from public.report_financial_entries f
where f.kind in ('receipt', 'refund')
union all
select
  'expense', f.entry_id, f.occurred_at, f.niche, f.city, f.state, f.service, f.status,
  0::numeric, 0::numeric, 0::numeric, 0::numeric, 0::numeric, 0::numeric, 0::numeric, f.amount
from public.report_financial_entries f
where f.kind = 'expense' and f.status = 'paid';

revoke all on public.report_client_dimensions from public, anon, authenticated;
revoke all on public.report_project_dimensions from public, anon, authenticated;
revoke all on public.report_financial_entries from public, anon, authenticated;
revoke all on public.report_consolidated_facts from public, anon, authenticated;
grant select on public.report_client_dimensions to authenticated;
grant select on public.report_project_dimensions to authenticated;
grant select on public.report_financial_entries to authenticated;
grant select on public.report_consolidated_facts to authenticated;

revoke all on function public.report_require_session() from public, anon, authenticated, service_role;
revoke all on function public.report_validate_period(timestamptz, timestamptz) from public, anon, authenticated, service_role;
revoke all on function public.report_normalize_niche(text) from public, anon, authenticated, service_role;
revoke all on function public.report_bucket(timestamptz, timestamptz) from public, anon, authenticated, service_role;
revoke all on function public.report_buckets(timestamptz, timestamptz) from public, anon, authenticated, service_role;
revoke all on function public.report_rate(bigint, bigint) from public, anon, authenticated, service_role;
revoke all on function public.report_export_scope(text, timestamptz, timestamptz, text, text, text, text)
  from public, anon, authenticated, service_role;
grant execute on function public.report_require_session() to authenticated;
grant execute on function public.report_validate_period(timestamptz, timestamptz) to authenticated;
grant execute on function public.report_normalize_niche(text) to authenticated;
grant execute on function public.report_bucket(timestamptz, timestamptz) to authenticated;
grant execute on function public.report_buckets(timestamptz, timestamptz) to authenticated;
grant execute on function public.report_rate(bigint, bigint) to authenticated;
grant execute on function public.report_export_scope(text, timestamptz, timestamptz, text, text, text, text)
  to authenticated;

create or replace function public.report_rate_json(p_numerator bigint, p_denominator bigint)
returns jsonb
language sql
immutable
security invoker
set search_path = ''
as $$
  select pg_catalog.jsonb_build_object(
    'numerator', coalesce(p_numerator, 0),
    'denominator', coalesce(p_denominator, 0),
    'value', public.report_rate(p_numerator, p_denominator),
    'sufficient', coalesce(p_denominator, 0) >= 5
  );
$$;

create or replace function public.get_report_prospecting(
  p_start timestamptz,
  p_end timestamptz,
  p_niche text default null,
  p_city text default null,
  p_status text default null,
  p_service text default null
)
returns jsonb
language plpgsql
stable
security invoker
set search_path = ''
as $$
declare
  v_niche text := public.report_normalize_niche(p_niche);
  v_city text := nullif(pg_catalog.btrim(p_city), '');
  v_status text := nullif(pg_catalog.btrim(p_status), '');
  v_service text := nullif(pg_catalog.btrim(p_service), '');
begin
  perform public.report_validate_period(p_start, p_end);
  if v_status is not null and v_status <> all (array[
    'novo', 'contato_realizado', 'aguardando_resposta', 'pediu_informacoes',
    'interessado', 'negociando', 'aceitou', 'ignorou', 'nao_interessado', 'follow_up', 'perdido'
  ]) then
    raise exception 'Status de lead inválido.' using errcode = '22023';
  end if;

  return (
    with params as (
      select v_niche as niche, v_city as city, v_status as status, v_service as service
    ),
    cohort as (
      select l.*
      from public.leads l cross join params f
      where l.created_at >= p_start and l.created_at < p_end
        and (f.niche is null or l.niche = f.niche)
        and (f.city is null or l.city = f.city)
        and (f.status is null or l.status = f.status)
        and (f.service is null or l.offered_service = f.service)
    ),
    contacts as (
      select a.id, a.lead_id, a.created_at
      from public.lead_activities a
      join public.leads l on l.id = a.lead_id and l.owner_id = a.owner_id
      cross join params f
      where a.created_at >= p_start and a.created_at < p_end
        and a.type in ('primeiro_contato', 'mensagem', 'ligacao')
        and (f.niche is null or l.niche = f.niche)
        and (f.city is null or l.city = f.city)
        and (f.status is null or l.status = f.status)
        and (f.service is null or l.offered_service = f.service)
    ),
    responses as (
      select a.id, a.lead_id, a.created_at
      from public.lead_activities a
      join public.leads l on l.id = a.lead_id and l.owner_id = a.owner_id
      cross join params f
      where a.created_at >= p_start and a.created_at < p_end
        and a.type = 'resposta'
        and (f.niche is null or l.niche = f.niche)
        and (f.city is null or l.city = f.city)
        and (f.status is null or l.status = f.status)
        and (f.service is null or l.offered_service = f.service)
    ),
    conversions as (
      select lc.id, lc.lead_id, lc.converted_at
      from public.lead_client_links lc
      join public.leads l on l.id = lc.lead_id and l.owner_id = lc.owner_id
      cross join params f
      where lc.converted_at >= p_start and lc.converted_at < p_end
        and (f.niche is null or l.niche = f.niche)
        and (f.city is null or l.city = f.city)
        and (f.status is null or l.status = f.status)
        and (f.service is null or l.offered_service = f.service)
    ),
    cohort_conversions as (
      select l.id as lead_id, l.created_at, min(lc.converted_at) as converted_at
      from cohort l
      join public.lead_client_links lc on lc.lead_id = l.id and lc.owner_id = l.owner_id
      where lc.converted_at >= p_start and lc.converted_at < p_end
      group by l.id, l.created_at
    ),
    summary as (
      select
        (select count(*) from cohort) as cohort_total,
        (select count(*) from contacts) as contacts,
        (select count(distinct lead_id) from contacts) as contacted_leads,
        (select count(*) from responses) as responses,
        (select count(distinct lead_id) from responses) as responded_leads,
        (select exists (
          select 1
          from responses r
          where not exists (
            select 1 from contacts c where c.lead_id = r.lead_id
          )
        )) as has_response_without_contact,
        (select count(*) from conversions) as conversions,
        (select count(*) from cohort_conversions) as cohort_conversions
    ),
    series as (
      select b.bucket_start, b.label,
        (select count(*) from cohort l
          where pg_catalog.date_trunc(public.report_bucket(p_start, p_end), l.created_at at time zone 'America/Sao_Paulo') = b.bucket_start) as leads,
        (select count(*) from cohort_conversions c
          where pg_catalog.date_trunc(public.report_bucket(p_start, p_end), c.created_at at time zone 'America/Sao_Paulo') = b.bucket_start) as conversions,
        (select count(distinct lead_id) from responses r
          where pg_catalog.date_trunc(public.report_bucket(p_start, p_end), r.created_at at time zone 'America/Sao_Paulo') = b.bucket_start) as responded_leads,
        (select count(distinct lead_id) from contacts c
          where pg_catalog.date_trunc(public.report_bucket(p_start, p_end), c.created_at at time zone 'America/Sao_Paulo') = b.bucket_start) as contacted_leads
      from public.report_buckets(p_start, p_end) b
    ),
    grouped as (
      select coalesce(l.niche, 'Não informado') as key, count(*)::bigint as count,
        count(c.lead_id)::bigint as conversions
      from cohort l left join cohort_conversions c on c.lead_id = l.id
      group by coalesce(l.niche, 'Não informado')
    ),
    ranked as (
      select g.*, pg_catalog.row_number() over (order by g.count desc, g.key) as rank
      from grouped g
    )
    select pg_catalog.jsonb_build_object(
      'meta', pg_catalog.jsonb_build_object(
        'generated_at', pg_catalog.now(), 'start_date', (p_start at time zone 'America/Sao_Paulo')::date,
        'end_date', ((p_end - interval '1 microsecond') at time zone 'America/Sao_Paulo')::date,
        'start_at', p_start, 'end_at', p_end,
        'filters', pg_catalog.jsonb_build_object('period', null, 'niche', v_niche, 'city', v_city, 'status', v_status, 'service', v_service),
        'warnings', pg_catalog.array_to_json(pg_catalog.array_remove(array[
          case when s.cohort_total = 0 then 'Nenhum lead na coorte e nos filtros selecionados.' end,
          case when s.contacted_leads > 0 and s.contacted_leads < 5 then 'Taxa de resposta sem amostra mínima de 5 leads contatados.' end,
          case when s.cohort_total > 0 and s.cohort_total < 5 then 'Taxa de conversão sem amostra mínima de 5 leads na coorte.' end,
          case when s.has_response_without_contact then 'Há respostas sem contato identificado no período; a taxa pode superar 100%.' end
        ], null))
      ),
      'cohort', pg_catalog.jsonb_build_object('total', s.cohort_total),
      'events', pg_catalog.jsonb_build_object(
        'contacts', s.contacts, 'contactedLeads', s.contacted_leads,
        'responses', s.responses, 'respondedLeads', s.responded_leads, 'conversions', s.conversions
      ),
      'rates', pg_catalog.jsonb_build_object(
        'response', public.report_rate_json(s.responded_leads, s.contacted_leads),
        'conversion', public.report_rate_json(s.cohort_conversions, s.cohort_total)
      ),
      'series', coalesce((
        select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
          'bucket', x.bucket_start, 'label', x.label, 'count', x.leads,
          'numerator', x.conversions, 'denominator', x.leads,
          'rate', public.report_rate_json(x.conversions, x.leads)
        ) order by x.bucket_start)
        from series x
      ), '[]'::jsonb),
      'byStatus', coalesce((
        select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object('key', x.key, 'label', x.key, 'count', x.count) order by x.count desc, x.key)
        from (select l.status as key, count(*)::bigint as count from cohort l group by l.status) x
      ), '[]'::jsonb),
      'byNiche', coalesce((
        select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object('key', x.key, 'label', x.key, 'count', x.count) order by x.count desc, x.key)
        from (select coalesce(l.niche, 'Não informado') as key, count(*)::bigint as count from cohort l group by coalesce(l.niche, 'Não informado')) x
      ), '[]'::jsonb),
      'byCity', coalesce((
        select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object('key', x.key, 'label', x.key, 'count', x.count) order by x.count desc, x.key)
        from (select coalesce(l.city, 'Não informado') as key, count(*)::bigint as count from cohort l group by coalesce(l.city, 'Não informado')) x
      ), '[]'::jsonb),
      'byService', coalesce((
        select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object('key', x.key, 'label', x.key, 'count', x.count) order by x.count desc, x.key)
        from (select coalesce(l.offered_service, 'Não informado') as key, count(*)::bigint as count from cohort l group by coalesce(l.offered_service, 'Não informado')) x
      ), '[]'::jsonb),
      'ranking', coalesce((
        select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
          'key', x.key, 'label', x.key, 'count', x.count,
          'rate', public.report_rate_json(x.conversions, x.count), 'rank', x.rank
        ) order by x.count desc, x.key)
        from ranked x
      ), '[]'::jsonb)
    )
    from summary s
  );
end;
$$;

create or replace function public.get_report_opportunities(
  p_start timestamptz,
  p_end timestamptz,
  p_niche text default null,
  p_city text default null,
  p_status text default null,
  p_service text default null
)
returns jsonb
language plpgsql
stable
security invoker
set search_path = ''
as $$
declare
  v_niche text := public.report_normalize_niche(p_niche);
  v_city text := nullif(pg_catalog.btrim(p_city), '');
  v_status text := nullif(pg_catalog.btrim(p_status), '');
  v_service text := nullif(pg_catalog.btrim(p_service), '');
begin
  perform public.report_validate_period(p_start, p_end);
  if v_status is not null and v_status <> all (array[
    'novo', 'contato_realizado', 'aguardando_resposta', 'pediu_informacoes',
    'interessado', 'negociando', 'aceitou', 'ignorou', 'nao_interessado', 'follow_up', 'perdido'
  ]) then
    raise exception 'Status de lead inválido.' using errcode = '22023';
  end if;

  return (
    with params as (
      select v_niche as niche, v_city as city, v_status as status, v_service as service
    ),
    cohort as (
      select l.*
      from public.leads l cross join params f
      where l.created_at >= p_start and l.created_at < p_end
        and (f.niche is null or l.niche = f.niche)
        and (f.city is null or l.city = f.city)
        and (f.status is null or l.status = f.status)
        and (f.service is null or l.offered_service = f.service)
    ),
    qualified as (
      select l.* from cohort l
      where pg_catalog.cardinality(l.needs) > 0
        and l.status not in ('aceitou', 'perdido', 'nao_interessado')
    ),
    conversions as (
      select lc.id, lc.lead_id, lc.converted_at
      from public.lead_client_links lc
      join cohort l on l.id = lc.lead_id
      where lc.converted_at >= p_start and lc.converted_at < p_end
    ),
    receipts as (
      select
        public.financial_to_cents(coalesce(sum(case when f.kind = 'receipt' then f.amount else 0 end), 0)) as receipts,
        public.financial_to_cents(coalesce(sum(case when f.kind = 'refund' then f.amount else 0 end), 0)) as refunds
      from public.report_financial_entries f
      join public.contracts ct on ct.id = f.contract_id
      join public.lead_client_links lc on lc.id = ct.source_link_id
      join cohort l on l.id = lc.lead_id
      where f.occurred_at >= p_start and f.occurred_at < p_end
    ),
    summary as (
      select
        (select count(*) from cohort) as total_leads,
        (select count(*) from qualified) as qualified,
        (select count(*) from qualified q where q.status = 'novo' and not exists (
          select 1 from public.lead_activities a
          where a.lead_id = q.id and a.type in ('primeiro_contato', 'mensagem', 'ligacao')
        )) as not_prospected,
        (select count(*) from qualified where has_instagram = 'yes' and has_website = 'no') as confirmed,
        (select count(*) from qualified where has_instagram = 'yes' and has_website = 'unverified') as unverified,
        (select public.financial_to_cents(coalesce(sum(estimated_value), 0)) from qualified) as estimated,
        (select public.financial_to_cents(coalesce(sum(negotiated_value), 0)) from qualified) as negotiated,
        (select public.financial_to_cents(coalesce(sum(contracted_value), 0)) from qualified) as contracted,
        (select receipts - refunds from receipts) as received,
        (select count(*) from conversions) as conversions
    ),
    service_groups as (
      select coalesce(q.offered_service, 'Não informado') as key,
        count(*)::bigint as count,
        public.financial_to_cents(coalesce(sum(q.estimated_value), 0)) as estimated,
        public.financial_to_cents(coalesce(sum(q.negotiated_value), 0)) as negotiated,
        count(distinct c.id)::bigint as conversions
      from qualified q left join conversions c on c.lead_id = q.id
      group by coalesce(q.offered_service, 'Não informado')
    ),
    ranked as (
      select g.*, pg_catalog.row_number() over (order by g.count desc, g.key) as rank
      from service_groups g
    )
    select pg_catalog.jsonb_build_object(
      'meta', pg_catalog.jsonb_build_object(
        'generated_at', pg_catalog.now(), 'start_date', (p_start at time zone 'America/Sao_Paulo')::date,
        'end_date', ((p_end - interval '1 microsecond') at time zone 'America/Sao_Paulo')::date,
        'start_at', p_start, 'end_at', p_end,
        'filters', pg_catalog.jsonb_build_object('period', null, 'niche', v_niche, 'city', v_city, 'status', v_status, 'service', v_service),
        'warnings', pg_catalog.array_to_json(pg_catalog.array_remove(array[
          case when s.total_leads = 0 then 'Nenhum lead na coorte e nos filtros selecionados.' end,
          case when s.total_leads > 0 and s.total_leads < 5 then 'Taxa de conversão sem amostra mínima de 5 leads.' end
        ], null))
      ),
      'totalLeads', s.total_leads, 'qualified', s.qualified, 'notProspected', s.not_prospected,
      'instagramWithoutSiteConfirmed', s.confirmed, 'instagramWithoutSiteUnverified', s.unverified,
      'estimatedCents', s.estimated, 'negotiatedCents', s.negotiated,
      'contractedSnapshotCents', s.contracted, 'receivedLedgerCents', s.received,
      'conversionRate', public.report_rate_json(s.conversions, s.total_leads),
      'byNiche', coalesce((
        select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object('key', x.key, 'label', x.key, 'count', x.count) order by x.count desc, x.key)
        from (select coalesce(niche, 'Não informado') as key, count(*)::bigint as count from qualified group by coalesce(niche, 'Não informado')) x
      ), '[]'::jsonb),
      'byNeed', coalesce((
        select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object('key', x.key, 'label', x.key, 'count', x.count) order by x.count desc, x.key)
        from (select need as key, count(*)::bigint as count from qualified cross join lateral pg_catalog.unnest(needs) as need group by need) x
      ), '[]'::jsonb),
      'byPriority', coalesce((
        select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object('key', x.key, 'label', x.key, 'count', x.count) order by x.count desc, x.key)
        from (select priority as key, count(*)::bigint as count from qualified group by priority) x
      ), '[]'::jsonb),
      'byCity', coalesce((
        select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object('key', x.key, 'label', x.key, 'count', x.count) order by x.count desc, x.key)
        from (select coalesce(city, 'Não informado') as key, count(*)::bigint as count from qualified group by coalesce(city, 'Não informado')) x
      ), '[]'::jsonb),
      'byState', coalesce((
        select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object('key', x.key, 'label', x.key, 'count', x.count) order by x.count desc, x.key)
        from (select coalesce(state, 'Não informado') as key, count(*)::bigint as count from qualified group by coalesce(state, 'Não informado')) x
      ), '[]'::jsonb),
      'byService', coalesce((
        select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object('key', x.key, 'label', x.key, 'count', x.count, 'amountCents', x.estimated) order by x.count desc, x.key)
        from service_groups x
      ), '[]'::jsonb),
      'ranking', coalesce((
        select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
          'key', x.key, 'label', x.key, 'count', x.count, 'amountCents', x.estimated,
          'rate', public.report_rate_json(x.conversions, x.count), 'rank', x.rank
        ) order by x.count desc, x.key)
        from ranked x
      ), '[]'::jsonb)
    )
    from summary s
  );
end;
$$;

revoke all on function public.report_rate_json(bigint, bigint) from public, anon, authenticated, service_role;
revoke all on function public.get_report_prospecting(timestamptz, timestamptz, text, text, text, text)
  from public, anon, authenticated, service_role;
revoke all on function public.get_report_opportunities(timestamptz, timestamptz, text, text, text, text)
  from public, anon, authenticated, service_role;
grant execute on function public.report_rate_json(bigint, bigint) to authenticated;
grant execute on function public.get_report_prospecting(timestamptz, timestamptz, text, text, text, text)
  to authenticated;
grant execute on function public.get_report_opportunities(timestamptz, timestamptz, text, text, text, text)
  to authenticated;

create or replace function public.get_report_clients(
  p_start timestamptz,
  p_end timestamptz,
  p_niche text default null,
  p_city text default null,
  p_status text default null,
  p_service text default null
)
returns jsonb
language plpgsql
stable
security invoker
set search_path = ''
as $$
declare
  v_niche text := public.report_normalize_niche(p_niche);
  v_city text := nullif(pg_catalog.btrim(p_city), '');
  v_status text := nullif(pg_catalog.btrim(p_status), '');
  v_service text := nullif(pg_catalog.btrim(p_service), '');
begin
  perform public.report_validate_period(p_start, p_end);
  if v_status is not null and v_status <> all (array[
    'active', 'in_project', 'awaiting_payment', 'awaiting_approval', 'project_completed', 'inactive'
  ]) then
    raise exception 'Status de cliente inválido.' using errcode = '22023';
  end if;

  return (
    with params as (
      select v_niche as niche, v_city as city, v_status as status, v_service as service
    ),
    base as (
      select c.* from public.report_client_dimensions c cross join params f
      where (f.niche is null or c.niche = f.niche)
        and (f.city is null or c.city = f.city)
        and (f.status is null or c.status = f.status)
        and (f.service is null or c.service = f.service)
    ),
    balances as (
      select ct.client_id,
        sum(greatest(ct.total_value - coalesce(net.net_received, 0), 0)) as pending
      from public.contracts ct
      join base c on c.client_id = ct.client_id
      left join lateral (
        select sum(case when p.type = 'receipt' then p.amount else -p.amount end) as net_received
        from public.financial_payments p where p.contract_id = ct.id
      ) net on true
      where ct.status = 'active'
      group by ct.client_id
    ),
    pending_clients as (
      select client_id, pending from balances where pending > 0
    ),
    active_projects as (
      select distinct p.client_id
      from public.projects p join base c on c.client_id = p.client_id
      where p.status not in ('cancelled', 'completed', 'delivered')
    ),
    new_clients as (
      select c.* from base c where c.created_at >= p_start and c.created_at < p_end
    ),
    conversions as (
      select lc.id, lc.client_id, lc.converted_at
      from public.lead_client_links lc join base c on c.client_id = lc.client_id
      where lc.converted_at >= p_start and lc.converted_at < p_end
    ),
    client_events as (
      select a.id::text as id, a.client_id, c.client_name, a.type, a.description, a.created_at, 'client'::text as source
      from public.client_activities a join base c on c.client_id = a.client_id
      where a.created_at >= p_start and a.created_at < p_end
    ),
    lead_events as (
      select a.id::text, lc.client_id, c.client_name, a.type, a.description, a.created_at, 'lead'::text
      from public.lead_activities a
      join public.lead_client_links lc on lc.lead_id = a.lead_id
      join base c on c.client_id = lc.client_id
      where a.created_at >= p_start and a.created_at < p_end
        and (
          a.type <> 'conversao'
          or not exists (
            select 1 from public.client_activities ca
            where ca.client_id = c.client_id
              and ca.type = 'conversion'
              and ca.metadata ->> 'lead_id' = lc.lead_id::text
          )
        )
        and not exists (
          select 1 from public.client_activities ca
          where ca.client_id = c.client_id and ca.created_at = a.created_at and ca.description = a.description
        )
    ),
    contract_events as (
      select ct.id::text, ct.client_id, c.client_name, 'contract'::text as type,
        'Contrato de ' || ct.service || ' registrado.' as description,
        (ct.contracted_at::timestamp at time zone 'America/Sao_Paulo') as created_at,
        'contract'::text as source
      from public.contracts ct join base c on c.client_id = ct.client_id
      where (ct.contracted_at::timestamp at time zone 'America/Sao_Paulo') >= p_start
        and (ct.contracted_at::timestamp at time zone 'America/Sao_Paulo') < p_end
        and not exists (
          select 1 from public.client_activities ca where ca.client_id = ct.client_id and ca.contract_id = ct.id
        )
    ),
    history_union as (
      select * from client_events union all select * from lead_events union all select * from contract_events
    ),
    history as (
      select * from history_union order by created_at desc, id desc limit 100
    ),
    history_count as (select count(*)::bigint as total from history_union),
    summary as (
      select
        (select count(*) from base) as total,
        (select count(*) from base where status = 'active') as active,
        (select count(*) from base where status = 'inactive') as inactive,
        (select count(*) from base c where exists (select 1 from active_projects p where p.client_id = c.client_id)) as in_project,
        (select count(*) from pending_clients) as pending_payment,
        (select coalesce(sum(pending), 0) from pending_clients) as pending,
        (select count(*) from new_clients) as new_clients,
        (select count(*) from conversions) as conversions
    ),
    series as (
      select b.bucket_start, b.label,
        (select count(*) from new_clients c
          where pg_catalog.date_trunc(public.report_bucket(p_start, p_end), c.created_at at time zone 'America/Sao_Paulo') = b.bucket_start) as count
      from public.report_buckets(p_start, p_end) b
    )
    select pg_catalog.jsonb_build_object(
      'meta', pg_catalog.jsonb_build_object(
        'generated_at', pg_catalog.now(), 'start_date', (p_start at time zone 'America/Sao_Paulo')::date,
        'end_date', ((p_end - interval '1 microsecond') at time zone 'America/Sao_Paulo')::date,
        'start_at', p_start, 'end_at', p_end,
        'filters', pg_catalog.jsonb_build_object('period', null, 'niche', v_niche, 'city', v_city, 'status', v_status, 'service', v_service),
        'warnings', pg_catalog.array_to_json(pg_catalog.array_remove(array[
          case when s.total = 0 then 'Nenhum cliente nos filtros selecionados.' end,
          case when h.total > 100 then 'O histórico está limitado aos 100 eventos mais recentes.' end
        ], null))
      ),
      'total', s.total, 'active', s.active, 'inactive', s.inactive, 'inProject', s.in_project,
      'pendingPayment', s.pending_payment, 'pendingCents', public.financial_to_cents(s.pending),
      'newInPeriod', s.new_clients, 'conversionsInPeriod', s.conversions,
      'series', coalesce((
        select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
          'bucket', x.bucket_start, 'label', x.label, 'count', x.count
        ) order by x.bucket_start)
        from series x
      ), '[]'::jsonb),
      'byStatus', coalesce((
        select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object('key', x.key, 'label', x.key, 'count', x.count) order by x.count desc, x.key)
        from (select status as key, count(*)::bigint as count from base group by status) x
      ), '[]'::jsonb),
      'byNiche', coalesce((
        select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object('key', x.key, 'label', x.key, 'count', x.count) order by x.count desc, x.key)
        from (select coalesce(niche, 'Não informado') as key, count(*)::bigint as count from base group by coalesce(niche, 'Não informado')) x
      ), '[]'::jsonb),
      'byCity', coalesce((
        select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object('key', x.key, 'label', x.key, 'count', x.count) order by x.count desc, x.key)
        from (select coalesce(city, 'Não informado') as key, count(*)::bigint as count from base group by coalesce(city, 'Não informado')) x
      ), '[]'::jsonb),
      'byService', coalesce((
        select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object('key', x.key, 'label', x.key, 'count', x.count) order by x.count desc, x.key)
        from (select coalesce(service, 'Não informado') as key, count(*)::bigint as count from base group by coalesce(service, 'Não informado')) x
      ), '[]'::jsonb),
      'history', coalesce((select pg_catalog.jsonb_agg(pg_catalog.to_jsonb(x) order by x.created_at desc, x.id desc) from history x), '[]'::jsonb),
      'historyTruncated', (select total > 100 from history_count)
    )
    from summary s cross join history_count h
  );
end;
$$;

create or replace function public.get_report_projects(
  p_start timestamptz,
  p_end timestamptz,
  p_niche text default null,
  p_city text default null,
  p_status text default null,
  p_service text default null
)
returns jsonb
language plpgsql
stable
security invoker
set search_path = ''
as $$
declare
  v_niche text := public.report_normalize_niche(p_niche);
  v_city text := nullif(pg_catalog.btrim(p_city), '');
  v_status text := nullif(pg_catalog.btrim(p_status), '');
  v_service text := nullif(pg_catalog.btrim(p_service), '');
begin
  perform public.report_validate_period(p_start, p_end);
  if v_status is not null and v_status <> all (array[
    'not_started', 'planning', 'in_development', 'awaiting_client_info', 'in_review',
    'awaiting_approval', 'changes_requested', 'completed', 'delivered', 'cancelled'
  ]) then
    raise exception 'Status de projeto inválido.' using errcode = '22023';
  end if;

  return (
    with params as (
      select v_niche as niche, v_city as city, v_status as status, v_service as service,
        ((p_end - interval '1 microsecond') at time zone 'America/Sao_Paulo')::date as as_of_date
    ),
    base as (
      select p.* from public.report_project_dimensions p cross join params f
      where (f.niche is null or p.niche = f.niche)
        and (f.city is null or p.city = f.city)
        and (f.status is null or p.status = f.status)
        and (f.service is null or p.service = f.service)
    ),
    cohort as (
      select p.* from base p where p.created_at >= p_start and p.created_at < p_end
    ),
    completed as (
      select p.* from base p
      where p.status in ('completed', 'delivered') and p.completed_at >= p_start and p.completed_at < p_end
    ),
    flags as (
      select p.*,
        (p.due_date < f.as_of_date and p.status not in ('completed', 'delivered', 'cancelled')) as delayed,
        (p.status = 'in_review' or exists (
          select 1 from public.project_revisions r
          where r.project_id = p.project_id and r.status in ('requested', 'in_progress')
        )) as pending_review,
        (p.status = 'awaiting_approval') as pending_approval,
        exists (
          select 1 from public.project_tasks t
          where t.project_id = p.project_id and t.status in ('pending', 'in_progress') and t.due_date < f.as_of_date
        ) as overdue_tasks
      from base p cross join params f
    ),
    attention as (
      select * from flags where delayed or pending_review or pending_approval or overdue_tasks
    ),
    attention_count as (select count(*)::bigint as total from attention),
    summary as (
      select
        (select count(*) from base) as total,
        (select count(*) from flags where delayed) as delayed,
        (select count(*) from cohort where status not in ('cancelled')) as cohort_denominator,
        (select count(*) from cohort where status in ('completed', 'delivered')) as cohort_completed,
        (select pg_catalog.round(pg_catalog.avg(
          extract(epoch from (p.completed_at at time zone 'America/Sao_Paulo') - p.start_date::timestamp) / 86400
        ), 2) from completed p where p.start_date is not null and p.completed_at is not null) as average_days,
        (select total from attention_count) as attention_total,
        (select count(*) from flags where pending_review) as pending_review,
        (select count(*) from flags where pending_approval) as pending_approval,
        (select count(*) from flags where overdue_tasks) as overdue_tasks
    ),
    productivity as (
      select b.bucket_start, b.label,
        (select count(*) from completed p
          where pg_catalog.date_trunc(public.report_bucket(p_start, p_end), p.completed_at at time zone 'America/Sao_Paulo') = b.bucket_start) as completed
      from public.report_buckets(p_start, p_end) b
    )
    select pg_catalog.jsonb_build_object(
      'meta', pg_catalog.jsonb_build_object(
        'generated_at', pg_catalog.now(), 'start_date', (p_start at time zone 'America/Sao_Paulo')::date,
        'end_date', ((p_end - interval '1 microsecond') at time zone 'America/Sao_Paulo')::date,
        'start_at', p_start, 'end_at', p_end,
        'filters', pg_catalog.jsonb_build_object('period', null, 'niche', v_niche, 'city', v_city, 'status', v_status, 'service', v_service),
        'warnings', pg_catalog.array_to_json(pg_catalog.array_remove(array[
          case when s.total = 0 then 'Nenhum projeto nos filtros selecionados.' end,
          case when s.cohort_denominator > 0 and s.cohort_denominator < 5 then 'Taxa de conclusão sem amostra mínima de 5 projetos.' end,
          case when s.attention_total > 50 then 'A lista de atenção está limitada aos 50 projetos mais recentes.' end
        ], null))
      ),
      'total', s.total, 'delayed', s.delayed, 'averageDurationDays', s.average_days,
      'completionRate', public.report_rate_json(s.cohort_completed, s.cohort_denominator),
      'byStatus', coalesce((
        select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object('key', x.key, 'label', x.key, 'count', x.count) order by x.count desc, x.key)
        from (select status as key, count(*)::bigint as count from base group by status) x
      ), '[]'::jsonb),
      'productivity', coalesce((
        select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object('bucket', x.bucket_start, 'label', x.label, 'count', x.completed) order by x.bucket_start)
        from productivity x
      ), '[]'::jsonb),
      'attention', pg_catalog.jsonb_build_object(
        'total', s.attention_total, 'delayed', s.delayed,
        'pendingReview', s.pending_review, 'pendingApproval', s.pending_approval,
        'overdueTasks', s.overdue_tasks,
        'items', coalesce((
          select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
            'projectId', x.project_id, 'projectName', x.project_name, 'clientName', x.client_name,
            'service', x.service, 'status', x.status, 'dueDate', x.due_date,
            'reasons', pg_catalog.array_to_json(pg_catalog.array_remove(array[
              case when x.delayed then 'Prazo vencido' end,
              case when x.pending_review then 'Revisão pendente' end,
              case when x.pending_approval then 'Aprovação pendente' end,
              case when x.overdue_tasks then 'Tarefa vencida' end
            ], null))
          ) order by x.due_date nulls last, x.project_name, x.project_id)
          from (select * from attention order by created_at desc, project_id limit 50) x
        ), '[]'::jsonb),
        'truncated', s.attention_total > 50
      )
    )
    from summary s cross join params f
  );
end;
$$;

revoke all on function public.get_report_clients(timestamptz, timestamptz, text, text, text, text)
  from public, anon, authenticated, service_role;
revoke all on function public.get_report_projects(timestamptz, timestamptz, text, text, text, text)
  from public, anon, authenticated, service_role;
grant execute on function public.get_report_clients(timestamptz, timestamptz, text, text, text, text)
  to authenticated;
grant execute on function public.get_report_projects(timestamptz, timestamptz, text, text, text, text)
  to authenticated;

create or replace function public.get_report_financial(
  p_start timestamptz,
  p_end timestamptz,
  p_niche text default null,
  p_city text default null,
  p_status text default null,
  p_service text default null
)
returns jsonb
language plpgsql
stable
security invoker
set search_path = ''
as $$
declare
  v_niche text := public.report_normalize_niche(p_niche);
  v_city text := nullif(pg_catalog.btrim(p_city), '');
  v_status text := nullif(pg_catalog.btrim(p_status), '');
  v_service text := nullif(pg_catalog.btrim(p_service), '');
begin
  perform public.report_validate_period(p_start, p_end);
  if v_status is not null then
    raise exception 'Status não se aplica à visão financeira.' using errcode = '22023';
  end if;

  return (
    with params as (
      select v_niche as niche, v_city as city, v_service as service,
        ((p_end - interval '1 microsecond') at time zone 'America/Sao_Paulo')::date as as_of_date
    ),
    entries as (
      select f.* from public.report_financial_entries f cross join params p
      where (p.niche is null or f.niche = p.niche)
        and (p.city is null or f.city = p.city)
        and (p.service is null or f.service = p.service)
    ),
    period_entries as (
      select * from entries where occurred_at >= p_start and occurred_at < p_end
    ),
    active_contracts as (
      select ct.id as contract_id, ct.client_id, ct.total_value, ct.due_date,
        cd.client_name, ct.service
      from public.contracts ct
      join public.report_client_dimensions cd on cd.client_id = ct.client_id
      cross join params p
      where ct.status = 'active'
        and (p.niche is null or cd.niche = p.niche)
        and (p.city is null or cd.city = p.city)
        and (p.service is null or ct.service = p.service)
    ),
    balances as (
      select ac.contract_id, ac.client_id, ac.total_value, ac.due_date, ac.client_name, ac.service,
        greatest(ac.total_value - coalesce(net.net_received, 0), 0) as remaining
      from active_contracts ac
      left join lateral (
        select sum(case when p.type = 'receipt' then p.amount else -p.amount end) as net_received
        from public.financial_payments p where p.contract_id = ac.contract_id
      ) net on true
    ),
    installment_rows as (
      select b.contract_id, b.client_name, b.service, i.due_date,
        greatest(i.amount - coalesce(allocated.amount, 0), 0) as remaining
      from balances b
      join public.contract_installments i on i.contract_id = b.contract_id
      left join lateral (
        select sum(case when p.type = 'receipt' then a.amount else -a.amount end) as amount
        from public.financial_payment_allocations a
        join public.financial_payments p
          on p.id = a.payment_id and p.owner_id = a.owner_id and p.contract_id = a.contract_id
        where a.installment_id = i.id
      ) allocated on true
      where greatest(i.amount - coalesce(allocated.amount, 0), 0) > 0
    ),
    general_rows as (
      select b.contract_id, b.client_name, b.service, b.due_date, b.remaining
      from balances b
      where b.due_date is not null and b.remaining > 0
        and not exists (select 1 from public.contract_installments i where i.contract_id = b.contract_id)
    ),
    receivables as (
      select * from installment_rows union all select * from general_rows
    ),
    overdue as (
      select r.* from receivables r cross join params p where r.due_date < p.as_of_date
    ),
    upcoming as (
      select r.* from receivables r cross join params p where r.due_date >= p.as_of_date
    ),
    opening as (
      select coalesce(sum(case
        when kind = 'receipt' then amount
        when kind = 'refund' then -amount
        when kind = 'expense' and status = 'paid' then -amount
        else 0::numeric end), 0) as amount
      from entries where occurred_at < p_start
    ),
    bucket_totals as (
      select b.bucket_start, b.label,
        coalesce(sum(case when f.kind = 'receipt' then f.amount else 0::numeric end), 0) as receipts,
        coalesce(sum(case when f.kind = 'refund' then f.amount else 0::numeric end), 0) as refunds,
        coalesce(sum(case when f.kind = 'expense' and f.status = 'paid' then f.amount else 0::numeric end), 0) as expenses
      from public.report_buckets(p_start, p_end) b
      left join period_entries f
        on pg_catalog.date_trunc(public.report_bucket(p_start, p_end), f.occurred_at at time zone 'America/Sao_Paulo') = b.bucket_start
      group by b.bucket_start, b.label
    ),
    cash as (
      select x.*, x.receipts - x.refunds - x.expenses as net,
        o.amount + pg_catalog.sum(x.receipts - x.refunds - x.expenses) over (order by x.bucket_start) as balance
      from bucket_totals x cross join opening o
    ),
    summary as (
      select
        (select coalesce(sum(total_value), 0) from active_contracts) as contracted,
        (select coalesce(sum(case when kind = 'receipt' then amount else -amount end), 0) from entries where kind in ('receipt', 'refund')) as historical_received,
        (select coalesce(sum(remaining), 0) from balances) as pending,
        (select coalesce(sum(case when kind = 'receipt' then amount else 0::numeric end), 0) from period_entries) as period_receipts,
        (select coalesce(sum(case when kind = 'refund' then amount else 0::numeric end), 0) from period_entries) as period_refunds,
        (select coalesce(sum(case when kind = 'expense' and status = 'paid' then amount else 0::numeric end), 0) from period_entries) as paid_expenses,
        (select coalesce(sum(amount), 0) from entries where kind = 'expense' and status = 'pending') as pending_expenses,
        (select coalesce(sum(remaining), 0) from overdue) as overdue,
        (select coalesce(sum(amount), 0) from entries e cross join params p
          where e.kind = 'expense' and e.status = 'pending' and e.due_date < p.as_of_date) as overdue_expenses,
        (select count(*) from overdue) as overdue_count,
        (select count(*) from upcoming) as upcoming_count
    )
    select pg_catalog.jsonb_build_object(
      'meta', pg_catalog.jsonb_build_object(
        'generated_at', pg_catalog.now(), 'start_date', (p_start at time zone 'America/Sao_Paulo')::date,
        'end_date', ((p_end - interval '1 microsecond') at time zone 'America/Sao_Paulo')::date,
        'start_at', p_start, 'end_at', p_end,
        'filters', pg_catalog.jsonb_build_object('period', null, 'niche', v_niche, 'city', v_city, 'status', null, 'service', v_service),
        'warnings', pg_catalog.array_to_json(pg_catalog.array_remove(array[
          case when s.period_receipts = 0 and s.period_refunds = 0 and s.paid_expenses = 0
            then 'Nenhum movimento financeiro realizado no período.' end,
          case when v_niche is not null or v_city is not null or v_service is not null
            then 'Despesas sem contrato/projeto não podem ser atribuídas aos filtros dimensionais.' end
        ], null))
      ),
      'contractedActiveCents', public.financial_to_cents(s.contracted),
      'receivedHistoricalCents', public.financial_to_cents(s.historical_received),
      'pendingCents', public.financial_to_cents(s.pending),
      'periodReceiptsCents', public.financial_to_cents(s.period_receipts),
      'periodRefundsCents', public.financial_to_cents(s.period_refunds),
      'periodNetReceiptsCents', public.financial_to_cents(s.period_receipts - s.period_refunds),
      'periodPaidExpensesCents', public.financial_to_cents(s.paid_expenses),
      'pendingExpensesCents', public.financial_to_cents(s.pending_expenses),
      'periodProfitCents', public.financial_to_cents(s.period_receipts - s.period_refunds - s.paid_expenses),
      'overdueCents', public.financial_to_cents(s.overdue),
      'overdueExpensesCents', public.financial_to_cents(s.overdue_expenses),
      'cashFlow', coalesce((
        select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
          'label', x.label, 'receiptsCents', public.financial_to_cents(x.receipts),
          'expensesCents', public.financial_to_cents(x.expenses),
          'netCents', public.financial_to_cents(x.net), 'balanceCents', public.financial_to_cents(x.balance)
        ) order by x.bucket_start)
        from cash x
      ), '[]'::jsonb),
      'categories', coalesce((
        select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
          'categoryId', x.category_id, 'name', x.name, 'amountCents', x.amount
        ) order by x.amount desc, x.name)
        from (
          select f.category_id, coalesce(f.category_name, 'Não informado') as name,
            public.financial_to_cents(sum(f.amount))::bigint as amount
          from period_entries f where f.kind = 'expense' and f.status = 'paid'
          group by f.category_id, coalesce(f.category_name, 'Não informado')
        ) x
      ), '[]'::jsonb),
      'paymentMethods', coalesce((
        select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
          'method', x.method, 'receiptsCents', x.receipts, 'refundsCents', x.refunds
        ) order by x.method)
        from (
          select coalesce(payment_method, 'Não informado') as method,
            public.financial_to_cents(sum(case when kind = 'receipt' then amount else 0::numeric end))::bigint as receipts,
            public.financial_to_cents(sum(case when kind = 'refund' then amount else 0::numeric end))::bigint as refunds
          from period_entries where kind in ('receipt', 'refund') group by coalesce(payment_method, 'Não informado')
        ) x
      ), '[]'::jsonb),
      'overdue', coalesce((
        select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
          'contractId', x.contract_id, 'clientName', x.client_name, 'service', x.service,
          'dueDate', x.due_date, 'remainingCents', public.financial_to_cents(x.remaining)
        ) order by x.due_date, x.client_name, x.contract_id)
        from (select * from overdue order by due_date, client_name, contract_id limit 50) x
      ), '[]'::jsonb),
      'upcoming', coalesce((
        select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
          'contractId', x.contract_id, 'clientName', x.client_name, 'service', x.service,
          'dueDate', x.due_date, 'remainingCents', public.financial_to_cents(x.remaining)
        ) order by x.due_date, x.client_name, x.contract_id)
        from (select * from upcoming order by due_date, client_name, contract_id limit 50) x
      ), '[]'::jsonb),
      'listsTruncated', s.overdue_count > 50 or s.upcoming_count > 50
    )
    from summary s
  );
end;
$$;

revoke all on function public.get_report_financial(timestamptz, timestamptz, text, text, text, text)
  from public, anon, authenticated, service_role;
grant execute on function public.get_report_financial(timestamptz, timestamptz, text, text, text, text)
  to authenticated;

create or replace view public.report_export_detail
with (security_invoker = true)
as
select
  m.module,
  l.created_at as sort_at,
  l.id,
  l.niche,
  l.city,
  l.offered_service as service,
  l.status,
  pg_catalog.jsonb_build_object(
    'id', l.id, 'name', l.name, 'niche', l.niche, 'city', l.city, 'state', l.state,
    'status', l.status, 'offered_service', l.offered_service, 'created_at', l.created_at,
    'updated_at', l.updated_at, 'estimated_value', public.financial_to_cents(l.estimated_value),
    'negotiated_value', public.financial_to_cents(l.negotiated_value),
    'contracted_value', public.financial_to_cents(l.contracted_value),
    'needs', pg_catalog.array_to_string(l.needs, ','), 'priority', l.priority,
    'has_website', l.has_website, 'has_instagram', l.has_instagram,
    'linked_client_id', linked.client_id, 'converted_at', linked.converted_at,
    'eligible', case when pg_catalog.cardinality(l.needs) > 0
      and l.status not in ('aceitou', 'perdido', 'nao_interessado') then 1 else 0 end
  ) as payload
from public.leads l
cross join (values ('leads'::text), ('opportunities'::text)) as m(module)
left join lateral (
  select lc.client_id, lc.converted_at from public.lead_client_links lc where lc.lead_id = l.id
) linked on true
where m.module = 'leads' or (
  pg_catalog.cardinality(l.needs) > 0 and l.status not in ('aceitou', 'perdido', 'nao_interessado')
)
union all
select
  'clients', c.created_at, c.client_id, c.niche, c.city, c.service, c.status,
  pg_catalog.jsonb_build_object(
    'id', c.client_id, 'name', c.client_name, 'niche', c.niche, 'city', c.city, 'state', c.state,
    'status', c.status, 'source', c.source, 'service', c.service, 'created_at', c.created_at,
    'converted_at', c.converted_at, 'linked_lead_id', c.linked_lead_id
  )
from public.report_client_dimensions c
union all
select
  'projects', p.created_at, p.project_id, p.niche, p.city, p.service, p.status,
  pg_catalog.jsonb_build_object(
    'id', p.project_id, 'client_id', p.client_id, 'contract_id', p.contract_id,
    'source_link_id', p.source_link_id, 'name', p.project_name, 'service', p.service,
    'status', p.status, 'start_date', p.start_date, 'due_date', p.due_date,
    'completed_at', p.completed_at, 'delivered_at', p.delivered_at, 'created_at', p.created_at,
    'contracted_value', public.financial_to_cents(p.contracted_value)
  )
from public.report_project_dimensions p
union all
select
  'receipts', f.occurred_at, f.entry_id, f.niche, f.city, f.service, f.kind,
  pg_catalog.jsonb_build_object(
    'id', f.entry_id, 'contract_id', f.contract_id, 'client_id', f.client_id,
    'related_payment_id', payment.related_payment_id, 'type', f.kind,
    'amount', public.financial_to_cents(f.amount),
    'received_at', f.occurred_at, 'payment_method', f.payment_method,
    'service', f.service, 'niche', f.niche, 'city', f.city
  )
from public.report_financial_entries f
left join public.financial_payments payment on payment.id = f.entry_id
where f.kind in ('receipt', 'refund')
union all
select
  'expenses', f.occurred_at, f.entry_id, f.niche, f.city, f.service, f.status,
  pg_catalog.jsonb_build_object(
    'id', f.entry_id, 'client_id', f.client_id, 'contract_id', f.contract_id, 'project_id', f.project_id,
    'category_id', f.category_id, 'category_name', f.category_name, 'description', e.description,
    'amount', public.financial_to_cents(f.amount), 'expense_date', e.expense_date,
    'due_date', f.due_date, 'paid_at', e.paid_at,
    'status', f.status, 'payment_method', f.payment_method, 'service', f.service, 'niche', f.niche, 'city', f.city
  )
from public.report_financial_entries f
join public.financial_expenses e on e.id = f.entry_id
where f.kind = 'expense' and f.status <> 'cancelled';

-- Derivada canônica do Consolidado: visão e export consomem exatamente a mesma agregação.
create or replace function public.report_consolidated_groups(
  p_start timestamptz,
  p_end timestamptz,
  p_niche text default null,
  p_city text default null,
  p_service text default null
)
returns table (
  bucket_start timestamp,
  niche text,
  city text,
  service text,
  leads bigint,
  clients bigint,
  projects bigint,
  movements bigint,
  receipts numeric,
  refunds numeric,
  expenses numeric,
  estimated numeric,
  negotiated numeric,
  lead_contracted numeric,
  contract_contracted numeric,
  project_contracted numeric
)
language plpgsql
stable
security invoker
set search_path = ''
as $$
declare
  v_niche text := public.report_normalize_niche(p_niche);
  v_city text := nullif(pg_catalog.btrim(p_city), '');
  v_service text := nullif(pg_catalog.btrim(p_service), '');
begin
  perform public.report_validate_period(p_start, p_end);
  return query
    with params as (
      select v_niche as niche, v_city as city, v_service as service
    ), facts as (
      select f.* from public.report_consolidated_facts f cross join params p
      where f.occurred_at >= p_start and f.occurred_at < p_end
        and (p.niche is null or f.niche = p.niche)
        and (p.city is null or f.city = p.city)
        and (p.service is null or f.service = p.service)
    )
    select
      pg_catalog.date_trunc(public.report_bucket(p_start, p_end), f.occurred_at at time zone 'America/Sao_Paulo'),
      coalesce(f.niche, 'Não informado'), coalesce(f.city, 'Não informado'), coalesce(f.service, 'Não informado'),
      count(*) filter (where f.entity_type = 'lead'),
      count(*) filter (where f.entity_type = 'client'),
      count(*) filter (where f.entity_type = 'project'),
      count(*) filter (where f.entity_type in ('payment', 'expense')),
      coalesce(sum(f.receipt_value), 0), coalesce(sum(f.refund_value), 0), coalesce(sum(f.expense_value), 0),
      coalesce(sum(f.estimated_value), 0), coalesce(sum(f.negotiated_value), 0),
      coalesce(sum(case when f.entity_type = 'lead' then f.contracted_value else 0::numeric end), 0),
      coalesce(sum(f.contract_value), 0), coalesce(sum(f.project_value), 0)
    from facts f
    group by 1, 2, 3, 4;
end;
$$;

create or replace function public.get_report_consolidated(
  p_start timestamptz,
  p_end timestamptz,
  p_niche text default null,
  p_city text default null,
  p_status text default null,
  p_service text default null
)
returns jsonb
language plpgsql
stable
security invoker
set search_path = ''
as $$
declare
  v_niche text := public.report_normalize_niche(p_niche);
  v_city text := nullif(pg_catalog.btrim(p_city), '');
  v_status text := nullif(pg_catalog.btrim(p_status), '');
  v_service text := nullif(pg_catalog.btrim(p_service), '');
begin
  perform public.report_validate_period(p_start, p_end);
  if v_status is not null then
    raise exception 'Status não se aplica à visão consolidada.' using errcode = '22023';
  end if;

  return (
    with groups as (
      select * from public.report_consolidated_groups(p_start, p_end, v_niche, v_city, v_service)
    ),
    summary as (
      select
        coalesce(sum(leads), 0)::bigint as leads,
        coalesce(sum(clients), 0)::bigint as clients,
        coalesce(sum(projects), 0)::bigint as projects,
        coalesce(sum(movements), 0)::bigint as movements,
        coalesce(sum(receipts), 0) as receipts,
        coalesce(sum(refunds), 0) as refunds,
        coalesce(sum(expenses), 0) as expenses,
        coalesce(sum(estimated), 0) as estimated,
        coalesce(sum(negotiated), 0) as negotiated,
        coalesce(sum(lead_contracted), 0) as lead_contracted,
        coalesce(sum(contract_contracted), 0) as contract_contracted,
        coalesce(sum(project_contracted), 0) as project_contracted
      from groups
    ),
    period_groups as (
      select b.bucket_start, b.label,
        coalesce(sum(g.leads), 0)::bigint as leads,
        coalesce(sum(g.clients), 0)::bigint as clients,
        coalesce(sum(g.projects), 0)::bigint as projects,
        coalesce(sum(g.movements), 0)::bigint as movements,
        coalesce(sum(g.receipts), 0) as receipts,
        coalesce(sum(g.refunds), 0) as refunds,
        coalesce(sum(g.expenses), 0) as expenses,
        coalesce(sum(g.estimated), 0) as estimated,
        coalesce(sum(g.negotiated), 0) as negotiated,
        coalesce(sum(g.lead_contracted), 0) as lead_contracted,
        coalesce(sum(g.contract_contracted), 0) as contract_contracted,
        coalesce(sum(g.project_contracted), 0) as project_contracted
      from public.report_buckets(p_start, p_end) b
      left join groups g on g.bucket_start = b.bucket_start
      group by b.bucket_start, b.label
    ),
    niche_groups as (
      select niche,
        sum(leads)::bigint as leads, sum(clients)::bigint as clients,
        sum(projects)::bigint as projects, sum(movements)::bigint as movements,
        sum(receipts) as receipts, sum(refunds) as refunds, sum(expenses) as expenses,
        sum(estimated) as estimated, sum(negotiated) as negotiated,
        sum(lead_contracted) as lead_contracted, sum(contract_contracted) as contract_contracted,
        sum(project_contracted) as project_contracted
      from groups group by niche
    ),
    city_groups as (
      select city,
        sum(leads)::bigint as leads, sum(clients)::bigint as clients,
        sum(projects)::bigint as projects, sum(movements)::bigint as movements,
        sum(receipts) as receipts, sum(refunds) as refunds, sum(expenses) as expenses,
        sum(estimated) as estimated, sum(negotiated) as negotiated,
        sum(lead_contracted) as lead_contracted, sum(contract_contracted) as contract_contracted,
        sum(project_contracted) as project_contracted
      from groups group by city
    ),
    service_groups as (
      select service,
        sum(leads)::bigint as leads, sum(clients)::bigint as clients,
        sum(projects)::bigint as projects, sum(movements)::bigint as movements,
        sum(receipts) as receipts, sum(refunds) as refunds, sum(expenses) as expenses,
        sum(estimated) as estimated, sum(negotiated) as negotiated,
        sum(lead_contracted) as lead_contracted, sum(contract_contracted) as contract_contracted,
        sum(project_contracted) as project_contracted
      from groups group by service
    ),
    cross_counted as (
      select g.*, pg_catalog.row_number() over (order by bucket_start desc, niche desc, city desc, service desc) as position,
        count(*) over () as total
      from groups g
    )
    select pg_catalog.jsonb_build_object(
      'meta', pg_catalog.jsonb_build_object(
        'generated_at', pg_catalog.now(), 'start_date', (p_start at time zone 'America/Sao_Paulo')::date,
        'end_date', ((p_end - interval '1 microsecond') at time zone 'America/Sao_Paulo')::date,
        'start_at', p_start, 'end_at', p_end,
        'filters', pg_catalog.jsonb_build_object('period', null, 'niche', v_niche, 'city', v_city, 'status', null, 'service', v_service),
        'warnings', pg_catalog.array_to_json(pg_catalog.array_remove(array[
          case when not exists (select 1 from groups)
            then 'Nenhum fato no período e nos filtros selecionados.' end,
          case when (select total from cross_counted limit 1) > 10000
            then 'Os cruzamentos estão limitados aos 200 grupos mais recentes; o export será abortado pelo limite de 10.000 grupos.'
          when (select total from cross_counted limit 1) > 200
            then 'Os cruzamentos estão limitados aos 200 grupos mais recentes; o export contém todos.' end
        ], null))
      ),
      'totals', pg_catalog.jsonb_build_object(
        'leads', s.leads, 'clients', s.clients, 'projects', s.projects, 'movements', s.movements,
        'receiptsCents', public.financial_to_cents(s.receipts), 'refundsCents', public.financial_to_cents(s.refunds),
        'paidExpensesCents', public.financial_to_cents(s.expenses),
        'netCents', public.financial_to_cents(s.receipts - s.refunds - s.expenses),
        'leadEstimatedCents', public.financial_to_cents(s.estimated),
        'leadNegotiatedCents', public.financial_to_cents(s.negotiated),
        'leadContractedSnapshotCents', public.financial_to_cents(s.lead_contracted),
        'contractContractedCents', public.financial_to_cents(s.contract_contracted),
        'projectContractedCents', public.financial_to_cents(s.project_contracted)
      ),
      'byPeriod', coalesce((
        select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
          'bucket', x.bucket_start, 'niche', 'Todos', 'city', 'Todas', 'service', 'Todos',
          'leads', x.leads, 'clients', x.clients, 'projects', x.projects, 'movements', x.movements,
          'receiptsCents', public.financial_to_cents(x.receipts), 'refundsCents', public.financial_to_cents(x.refunds),
          'paidExpensesCents', public.financial_to_cents(x.expenses),
          'leadEstimatedCents', public.financial_to_cents(x.estimated),
          'leadNegotiatedCents', public.financial_to_cents(x.negotiated),
          'leadContractedSnapshotCents', public.financial_to_cents(x.lead_contracted),
          'contractContractedCents', public.financial_to_cents(x.contract_contracted),
          'projectContractedCents', public.financial_to_cents(x.project_contracted)
        ) order by x.bucket_start)
        from period_groups x
      ), '[]'::jsonb),
      'byNiche', coalesce((
        select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
          'bucket', (p_start at time zone 'America/Sao_Paulo'), 'niche', x.niche, 'city', 'Todas', 'service', 'Todos',
          'leads', x.leads, 'clients', x.clients, 'projects', x.projects, 'movements', x.movements,
          'receiptsCents', public.financial_to_cents(x.receipts), 'refundsCents', public.financial_to_cents(x.refunds),
          'paidExpensesCents', public.financial_to_cents(x.expenses),
          'leadEstimatedCents', public.financial_to_cents(x.estimated),
          'leadNegotiatedCents', public.financial_to_cents(x.negotiated),
          'leadContractedSnapshotCents', public.financial_to_cents(x.lead_contracted),
          'contractContractedCents', public.financial_to_cents(x.contract_contracted),
          'projectContractedCents', public.financial_to_cents(x.project_contracted)
        ) order by x.movements desc, x.leads desc, x.niche)
        from (select * from niche_groups order by movements desc, leads desc, niche limit 50) x
      ), '[]'::jsonb),
      'byCity', coalesce((
        select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
          'bucket', (p_start at time zone 'America/Sao_Paulo'), 'niche', 'Todos', 'city', x.city, 'service', 'Todos',
          'leads', x.leads, 'clients', x.clients, 'projects', x.projects, 'movements', x.movements,
          'receiptsCents', public.financial_to_cents(x.receipts), 'refundsCents', public.financial_to_cents(x.refunds),
          'paidExpensesCents', public.financial_to_cents(x.expenses),
          'leadEstimatedCents', public.financial_to_cents(x.estimated),
          'leadNegotiatedCents', public.financial_to_cents(x.negotiated),
          'leadContractedSnapshotCents', public.financial_to_cents(x.lead_contracted),
          'contractContractedCents', public.financial_to_cents(x.contract_contracted),
          'projectContractedCents', public.financial_to_cents(x.project_contracted)
        ) order by x.movements desc, x.leads desc, x.city)
        from (select * from city_groups order by movements desc, leads desc, city limit 50) x
      ), '[]'::jsonb),
      'byService', coalesce((
        select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
          'bucket', (p_start at time zone 'America/Sao_Paulo'), 'niche', 'Todos', 'city', 'Todas', 'service', x.service,
          'leads', x.leads, 'clients', x.clients, 'projects', x.projects, 'movements', x.movements,
          'receiptsCents', public.financial_to_cents(x.receipts), 'refundsCents', public.financial_to_cents(x.refunds),
          'paidExpensesCents', public.financial_to_cents(x.expenses),
          'leadEstimatedCents', public.financial_to_cents(x.estimated),
          'leadNegotiatedCents', public.financial_to_cents(x.negotiated),
          'leadContractedSnapshotCents', public.financial_to_cents(x.lead_contracted),
          'contractContractedCents', public.financial_to_cents(x.contract_contracted),
          'projectContractedCents', public.financial_to_cents(x.project_contracted)
        ) order by x.movements desc, x.leads desc, x.service)
        from (select * from service_groups order by movements desc, leads desc, service limit 50) x
      ), '[]'::jsonb),
      'crossBuckets', coalesce((
        select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
          'bucket', x.bucket_start, 'niche', x.niche, 'city', x.city, 'service', x.service,
          'leads', x.leads, 'clients', x.clients, 'projects', x.projects, 'movements', x.movements,
          'receiptsCents', public.financial_to_cents(x.receipts), 'refundsCents', public.financial_to_cents(x.refunds),
          'paidExpensesCents', public.financial_to_cents(x.expenses),
          'leadEstimatedCents', public.financial_to_cents(x.estimated),
          'leadNegotiatedCents', public.financial_to_cents(x.negotiated),
          'leadContractedSnapshotCents', public.financial_to_cents(x.lead_contracted),
          'contractContractedCents', public.financial_to_cents(x.contract_contracted),
          'projectContractedCents', public.financial_to_cents(x.project_contracted)
        ) order by x.bucket_start, x.niche, x.city, x.service)
        from (select * from cross_counted where position <= 200 order by position) x
      ), '[]'::jsonb),
      'crossBucketsTruncated', coalesce((select total > 200 from cross_counted limit 1), false),
      'groupsTruncated', (select count(*) from niche_groups) > 50
        or (select count(*) from city_groups) > 50 or (select count(*) from service_groups) > 50
    )
    from summary s
  );
end;
$$;

create or replace function public.get_report_export(
  p_module text,
  p_start timestamptz,
  p_end timestamptz,
  p_niche text default null,
  p_city text default null,
  p_status text default null,
  p_service text default null,
  p_cursor jsonb default null,
  p_limit integer default 1000
)
returns jsonb
language plpgsql
stable
security invoker
set search_path = ''
as $$
declare
  v_module text := pg_catalog.lower(pg_catalog.btrim(p_module));
  v_niche text := public.report_normalize_niche(p_niche);
  v_city text := nullif(pg_catalog.btrim(p_city), '');
  v_status text := nullif(pg_catalog.btrim(p_status), '');
  v_service text := nullif(pg_catalog.btrim(p_service), '');
  v_scope text;
  v_total bigint;
  v_rows jsonb := '[]'::jsonb;
  v_next jsonb;
  v_cursor_at timestamptz;
  v_cursor_id uuid;
  v_cursor_bucket timestamp;
  v_cursor_niche text;
  v_cursor_city text;
  v_cursor_service text;
begin
  perform public.report_validate_period(p_start, p_end);
  if v_module is null or v_module not in ('leads', 'opportunities', 'clients', 'projects', 'receipts', 'expenses', 'consolidated') then
    raise exception 'Módulo de export inválido.' using errcode = '22023';
  end if;
  if p_limit is null or p_limit < 1 or p_limit > 1000 then
    raise exception 'O limite da página deve estar entre 1 e 1000.' using errcode = '22023';
  end if;
  if v_module in ('leads', 'opportunities') and v_status is not null and v_status <> all (array[
    'novo', 'contato_realizado', 'aguardando_resposta', 'pediu_informacoes',
    'interessado', 'negociando', 'aceitou', 'ignorou', 'nao_interessado', 'follow_up', 'perdido'
  ]) then
    raise exception 'Status de lead inválido.' using errcode = '22023';
  end if;
  if v_module = 'clients' and v_status is not null and v_status <> all (array[
    'active', 'in_project', 'awaiting_payment', 'awaiting_approval', 'project_completed', 'inactive'
  ]) then
    raise exception 'Status de cliente inválido.' using errcode = '22023';
  end if;
  if v_module = 'projects' and v_status is not null and v_status <> all (array[
    'not_started', 'planning', 'in_development', 'awaiting_client_info', 'in_review',
    'awaiting_approval', 'changes_requested', 'completed', 'delivered', 'cancelled'
  ]) then
    raise exception 'Status de projeto inválido.' using errcode = '22023';
  end if;
  if v_module in ('receipts', 'expenses', 'consolidated') and v_status is not null then
    raise exception 'Status não se aplica a este módulo de export.' using errcode = '22023';
  end if;

  v_scope := public.report_export_scope(v_module, p_start, p_end, v_niche, v_city, v_status, v_service);
  if p_cursor is not null then
    if pg_catalog.jsonb_typeof(p_cursor) <> 'object' or p_cursor ->> 'scope' is distinct from v_scope then
      raise exception 'Cursor inválido ou pertencente a outro escopo.' using errcode = '22023';
    end if;
  end if;

  if v_module <> 'consolidated' then
    if p_cursor is not null then
      begin
        v_cursor_at := (p_cursor ->> 'occurredAt')::timestamptz;
        v_cursor_id := (p_cursor ->> 'id')::uuid;
      exception when others then
        raise exception 'Cursor detalhado inválido.' using errcode = '22023';
      end;
      if v_cursor_at is null or v_cursor_id is null then
        raise exception 'Cursor detalhado incompleto.' using errcode = '22023';
      end if;
    end if;

    with filtered as (
      select d.* from public.report_export_detail d
      where d.module = v_module and d.sort_at >= p_start and d.sort_at < p_end
        and (v_niche is null or d.niche = v_niche)
        and (v_city is null or d.city = v_city)
        and (v_service is null or d.service = v_service)
        and (v_status is null or d.status = v_status)
    ), counted as (
      select count(*)::bigint as total from filtered
    ), page as (
      select f.* from filtered f
      where v_cursor_at is null or (f.sort_at, f.id) > (v_cursor_at, v_cursor_id)
      order by f.sort_at, f.id
      limit p_limit + 1
    ), visible as (
      select * from page limit p_limit
    ), last_visible as (
      select * from visible order by sort_at desc, id desc limit 1
    ), next_row as (
      select * from page offset p_limit limit 1
    )
    select
      c.total,
      coalesce((
        select pg_catalog.jsonb_agg(x.payload order by x.sort_at, x.id)
        from visible x
      ), '[]'::jsonb),
      case when exists (select 1 from next_row) then (
        select pg_catalog.jsonb_build_object(
          'scope', v_scope,
          'occurredAt', pg_catalog.to_char(x.sort_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"'),
          'id', x.id
        )
        from last_visible x
      ) else null end
    into v_total, v_rows, v_next
    from counted c;

    if v_total > 10000 then
      raise exception 'A exportação excede o limite de 10.000 registros.' using errcode = '22023';
    end if;
  else
    if p_cursor is not null then
      begin
        v_cursor_bucket := (p_cursor ->> 'bucket')::timestamp;
        v_cursor_niche := p_cursor ->> 'niche';
        v_cursor_city := p_cursor ->> 'city';
        v_cursor_service := p_cursor ->> 'service';
      exception when others then
        raise exception 'Cursor consolidado inválido.' using errcode = '22023';
      end;
      if v_cursor_bucket is null or v_cursor_niche is null or v_cursor_city is null or v_cursor_service is null then
        raise exception 'Cursor consolidado incompleto.' using errcode = '22023';
      end if;
    end if;

    with groups as (
      select * from public.report_consolidated_groups(p_start, p_end, v_niche, v_city, v_service)
    ), counted as (
      select count(*)::bigint as total from groups
    ), page as (
      select g.* from groups g
      where v_cursor_bucket is null
        or (g.bucket_start, g.niche, g.city, g.service) > (v_cursor_bucket, v_cursor_niche, v_cursor_city, v_cursor_service)
      order by g.bucket_start, g.niche, g.city, g.service
      limit p_limit + 1
    ), visible as (
      select p.*, pg_catalog.jsonb_build_object(
        'bucket', p.bucket_start, 'niche', p.niche, 'city', p.city, 'service', p.service,
        'leads', p.leads, 'clients', p.clients, 'projects', p.projects, 'movements', p.movements,
        'receipts_cents', public.financial_to_cents(p.receipts), 'refunds_cents', public.financial_to_cents(p.refunds),
        'paid_expenses_cents', public.financial_to_cents(p.expenses),
        'lead_estimated_cents', public.financial_to_cents(p.estimated),
        'lead_negotiated_cents', public.financial_to_cents(p.negotiated),
        'lead_contracted_cents', public.financial_to_cents(p.lead_contracted),
        'contract_contracted_cents', public.financial_to_cents(p.contract_contracted),
        'project_contracted_cents', public.financial_to_cents(p.project_contracted)
      ) as payload
      from page p limit p_limit
    ), last_visible as (
      select * from visible order by bucket_start desc, niche desc, city desc, service desc limit 1
    ), next_row as (
      select * from page offset p_limit limit 1
    )
    select
      c.total,
      coalesce((
        select pg_catalog.jsonb_agg(x.payload order by x.bucket_start, x.niche, x.city, x.service)
        from visible x
      ), '[]'::jsonb),
      case when exists (select 1 from next_row) then (
        select pg_catalog.jsonb_build_object(
          'scope', v_scope, 'bucket', x.bucket_start, 'niche', x.niche, 'city', x.city, 'service', x.service
        )
        from last_visible x
      ) else null end
    into v_total, v_rows, v_next
    from counted c;

    if v_total > 10000 then
      raise exception 'A exportação excede o limite de 10.000 registros.' using errcode = '22023';
    end if;
  end if;

  return pg_catalog.jsonb_build_object(
    'rows', v_rows, 'next_cursor', v_next, 'total', v_total, 'generated_at', pg_catalog.now()
  );
end;
$$;

revoke all on function public.report_consolidated_groups(timestamptz, timestamptz, text, text, text)
  from public, anon, authenticated, service_role;
revoke all on function public.get_report_consolidated(timestamptz, timestamptz, text, text, text, text)
  from public, anon, authenticated, service_role;
revoke all on function public.get_report_export(text, timestamptz, timestamptz, text, text, text, text, jsonb, integer)
  from public, anon, authenticated, service_role;
revoke all on public.report_export_detail from public, anon, authenticated, service_role;
grant select on public.report_export_detail to authenticated;
grant execute on function public.report_consolidated_groups(timestamptz, timestamptz, text, text, text)
  to authenticated;
grant execute on function public.get_report_consolidated(timestamptz, timestamptz, text, text, text, text)
  to authenticated;
grant execute on function public.get_report_export(text, timestamptz, timestamptz, text, text, text, text, jsonb, integer)
  to authenticated;

create or replace function public.get_report_filter_options()
returns jsonb
language plpgsql
stable
security invoker
set search_path = ''
as $$
begin
  perform public.report_require_session();
  return (
    with cities as (
      select nullif(pg_catalog.btrim(city), '') as city from public.leads where city is not null
      union
      select nullif(pg_catalog.btrim(city), '') from public.clients where city is not null
    ), services as (
      select nullif(pg_catalog.btrim(offered_service), '') as service from public.leads where offered_service is not null
      union
      select nullif(pg_catalog.btrim(service), '') from public.contracts where service is not null
      union
      select nullif(pg_catalog.btrim(service), '') from public.projects where service is not null
    )
    select pg_catalog.jsonb_build_object(
      'cities', coalesce((
        select jsonb_agg(city order by city) from (select city from cities where city is not null order by city limit 200) x
      ), '[]'::jsonb),
      'services', coalesce((
        select jsonb_agg(service order by service) from (select service from services where service is not null order by service limit 200) x
      ), '[]'::jsonb),
      'citiesTotal', (select count(*) from cities where city is not null),
      'servicesTotal', (select count(*) from services where service is not null),
      'citiesTruncated', (select count(*) from cities where city is not null) > 200,
      'servicesTruncated', (select count(*) from services where service is not null) > 200
    )
  );
end;
$$;

revoke all on function public.get_report_filter_options() from public, anon, authenticated, service_role;
grant execute on function public.get_report_filter_options() to authenticated;

commit;
