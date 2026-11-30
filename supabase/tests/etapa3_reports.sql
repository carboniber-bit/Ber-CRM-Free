-- supabase/tests/etapa3_reports.sql
begin;
savepoint etapa3_reports_schema;

-- Helpers temporários: ficam apenas nesta transação e são removidos pelo rollback final.
-- O banco local é descartável; divergência de identidade aborta o script para exigir reset.
create or replace function pg_temp.report_test_seed_owners()
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  owner_seed record;
begin
  for owner_seed in select * from (values
    ('00000000-0000-4000-8000-000000000001'::uuid, 'reports-owner-1@example.test'),
    ('00000000-0000-4000-8000-000000000002'::uuid, 'reports-owner-2@example.test')
  ) as seed(id, email) loop
    insert into auth.users (id, aud, role, email, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
    values (
      owner_seed.id, 'authenticated', 'authenticated', owner_seed.email,
      '2026-11-01T12:00:00Z', '2026-11-01T12:00:00Z',
      jsonb_build_object('provider', 'email'), '{}'::jsonb
    )
    on conflict (id) do nothing;
    if not exists (
      select 1 from auth.users u
      where u.id = owner_seed.id and u.email = owner_seed.email
        and u.aud = 'authenticated' and u.role = 'authenticated'
    ) then
      raise exception 'Owner sintético % divergente; faça reset do Supabase local descartável.', owner_seed.id;
    end if;
  end loop;
end;
$$;

-- RPCs canônicas usam now() para defaults. Congela apenas timestamps consumidos pelos relatórios.
create or replace function pg_temp.report_test_freeze_owner(p_owner uuid, p_reference timestamptz)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if p_owner is null or p_reference is null then
    raise exception 'Owner e referência temporal são obrigatórios para a fixture.';
  end if;
  update public.lead_client_links set converted_at = p_reference where owner_id = p_owner;
  update public.clients set created_at = p_reference, converted_at = p_reference where owner_id = p_owner;
  update public.contracts set created_at = p_reference where owner_id = p_owner;
  update public.projects set created_at = p_reference,
    completed_at = case when status in ('completed', 'delivered') then p_reference + interval '2 days' else null end,
    delivered_at = case when status = 'delivered' then p_reference + interval '3 days' else null end
    where owner_id = p_owner;
  update public.lead_activities set created_at = p_reference
    where owner_id = p_owner and type = 'conversao';
  update public.client_activities set created_at = p_reference where owner_id = p_owner;
end;
$$;

create or replace function pg_temp.report_test_assert(p_condition boolean, p_message text)
returns void
language plpgsql
security invoker
set search_path = ''
as $$
begin
  if p_condition is distinct from true then
    raise exception '%', p_message;
  end if;
end;
$$;

-- A fixture de limite precisa gravar atividades como authenticated, mas a tabela
-- pública concede apenas SELECT a essa role. O helper security definer mantém o
-- probe no papel autenticado sem ampliar privilégios de produção.
create or replace function pg_temp.report_test_add_client_activity(
  p_client_id uuid,
  p_description text,
  p_created_at timestamptz
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform pg_temp.report_test_assert(
    auth.uid() is not null,
    'Sessão autenticada necessária para a fixture de histórico.'
  );
  insert into public.client_activities (owner_id, client_id, type, description, created_at)
  values (auth.uid(), p_client_id, 'note', p_description, p_created_at);
end;
$$;
revoke all on function pg_temp.report_test_add_client_activity(uuid, text, timestamptz)
  from public, anon, authenticated;
grant execute on function pg_temp.report_test_add_client_activity(uuid, text, timestamptz)
  to authenticated;

select pg_temp.report_test_seed_owners();

set local role authenticated;
select pg_catalog.set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000001', true);

do $$
begin
  if (select count(*) from public.report_client_dimensions) <> 0 then
    raise exception 'A view de clientes vazou dados de outro owner.';
  end if;
  if (select count(*) from public.report_financial_entries) <> 0 then
    raise exception 'A view financeira vazou dados de outro owner.';
  end if;
  if (select count(*) from public.report_consolidated_facts) <> 0 then
    raise exception 'A view consolidada vazou dados de outro owner.';
  end if;
  if (select count(*) from public.report_buckets('2026-11-25T03:00:00Z'::timestamptz, '2026-11-28T03:00:00Z'::timestamptz)) <> 3 then
    raise exception 'Buckets diários incorretos.';
  end if;
  if public.report_bucket('2018-10-05T03:00:00Z'::timestamptz, '2018-11-05T02:00:00Z'::timestamptz) <> 'day' then
    raise exception 'Bucket de 31 dias locais divergiu por causa do horário de verão.';
  end if;
  if public.report_bucket('2018-10-05T03:00:00Z'::timestamptz, '2018-11-06T02:00:00Z'::timestamptz) <> 'week' then
    raise exception 'Bucket semanal não distinguido do diário na borda de 31 dias locais.';
  end if;
  if (select count(*) from public.report_buckets('2026-09-25T03:00:00Z'::timestamptz, '2026-11-20T03:00:00Z'::timestamptz)) <> 9 then
    raise exception 'Buckets semanais desalinhados da segunda-feira local.';
  end if;
  if (select count(*) from public.report_buckets('2026-01-01T03:00:00Z'::timestamptz, '2026-11-01T03:00:00Z'::timestamptz)) <> 10 then
    raise exception 'Buckets mensais incorretos.';
  end if;
  perform public.report_validate_period('2020-01-01T03:00:00Z'::timestamptz, '2022-12-31T03:00:00Z'::timestamptz);
  begin
    perform public.report_validate_period('2020-01-01T03:00:00Z'::timestamptz, '2023-01-01T03:00:00Z'::timestamptz);
    raise exception 'Período de 1096 dias foi aceito.';
  exception when sqlstate '22023' then null;
  end;
  begin
    perform public.report_validate_period('2026-11-25T03:00:00Z'::timestamptz, '2026-11-25T03:00:00Z'::timestamptz);
    raise exception 'Período vazio foi aceito.';
  exception when sqlstate '22023' then null;
  end;
  if public.report_normalize_niche(null) is not null
    or public.report_normalize_niche('   ') is not null
    or public.report_normalize_niche(' pizzaria ') <> 'pizzaria' then
    raise exception 'Normalização de nicho vazio ou canônico incorreta.';
  end if;
  begin
    perform public.report_normalize_niche('nicho inexistente');
    raise exception 'Nicho inválido foi aceito.';
  exception when sqlstate '22023' then null;
  end;
  if public.report_export_scope(
    'leads', '2026-11-20T03:00:00Z'::timestamptz, '2026-11-27T03:00:00Z'::timestamptz,
    null, 'a||b', null, 'c'
  ) = public.report_export_scope(
    'leads', '2026-11-20T03:00:00Z'::timestamptz, '2026-11-27T03:00:00Z'::timestamptz,
    null, 'a', null, 'b||c'
  ) then
    raise exception 'Escopo de exportação ambiguo com delimitadores nos filtros.';
  end if;
end;
$$;

reset role;

do $$
declare
  view_name text;
  function_name text;
  function_oid oid;
begin
  foreach view_name in array array[
    'report_client_dimensions', 'report_project_dimensions',
    'report_financial_entries', 'report_consolidated_facts'
  ] loop
    if not exists (
      select 1 from pg_catalog.pg_class c
      join pg_catalog.pg_namespace n on n.oid = c.relnamespace
      where n.nspname = 'public' and c.relname = view_name
        and coalesce(c.reloptions, array[]::text[]) @> array['security_invoker=true']
    ) then
      raise exception 'View % sem security_invoker.', view_name;
    end if;
    if pg_catalog.has_table_privilege('anon', format('public.%I', view_name), 'SELECT')
      or pg_catalog.has_table_privilege('authenticated', format('public.%I', view_name), 'SELECT') = false then
      raise exception 'Privilégio de SELECT inválido na view %.', view_name;
    end if;
    if exists (
      select 1 from pg_catalog.pg_class c
      join pg_catalog.pg_namespace n on n.oid = c.relnamespace
      cross join lateral pg_catalog.aclexplode(c.relacl) a
      where n.nspname = 'public' and c.relname = view_name and a.grantee = 0
        and a.privilege_type = 'SELECT'
    ) then
      raise exception 'View % concedida a PUBLIC.', view_name;
    end if;
  end loop;

  foreach function_name in array array[
    'report_require_session', 'report_validate_period', 'report_normalize_niche',
    'report_bucket', 'report_buckets', 'report_rate', 'report_export_scope'
  ] loop
    select p.oid into function_oid
    from pg_catalog.pg_proc p
    join pg_catalog.pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.proname = function_name
      and not p.prosecdef and exists (
        select 1 from pg_catalog.unnest(p.proconfig) as cfg(value)
        where cfg.value in ('search_path=', 'search_path=""')
      );
    if function_oid is null then
      raise exception 'Função % não é security invoker com search_path vazio.', function_name;
    end if;
    if pg_catalog.has_function_privilege('anon', function_oid, 'EXECUTE')
      or not pg_catalog.has_function_privilege('authenticated', function_oid, 'EXECUTE') then
      raise exception 'Privilégio de EXECUTE inválido na função %.', function_name;
    end if;
    if exists (
      select 1 from pg_catalog.pg_proc p
      cross join lateral pg_catalog.aclexplode(p.proacl) a
      where p.oid = function_oid and a.grantee = 0 and a.privilege_type = 'EXECUTE'
    ) then
      raise exception 'Função % concedida a PUBLIC.', function_name;
    end if;
    function_oid := null;
  end loop;

  if to_regclass('public.leads_owner_created_sp_idx') is null
    or to_regclass('public.lead_activities_owner_created_sp_idx') is null
    or to_regclass('public.clients_owner_created_sp_idx') is null
    or to_regclass('public.projects_owner_completed_sp_idx') is null
    or to_regclass('public.project_tasks_owner_due_status_idx') is null then
    raise exception 'Índice obrigatório de relatórios ausente.';
  end if;
end;
$$;

select pg_temp.report_test_seed_owners();
set local role authenticated;
select pg_catalog.set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000001', true);

insert into public.leads (owner_id, name, niche, city, state, status, offered_service,
  estimated_value, negotiated_value, contracted_value, needs, priority,
  has_instagram, has_website, created_at, updated_at)
values
  ('00000000-0000-4000-8000-000000000001', 'Lead Um', 'barbearia', 'São Paulo', 'SP', 'novo', 'Site',
    1000, 1200, 0, array['site'], 'alta', 'yes', 'no', '2026-11-21T12:00:00Z', '2026-11-21T12:00:00Z'),
  ('00000000-0000-4000-8000-000000000001', 'Lead Dois', 'pizzaria', 'Campinas', 'SP', 'contato_realizado', 'Cardápio',
    2000, 2200, 0, array['cardapio'], 'media', 'yes', 'yes', '2026-11-22T12:00:00Z', '2026-11-22T12:00:00Z'),
  ('00000000-0000-4000-8000-000000000001', 'Lead Três', 'barbearia', 'São Paulo', 'SP', 'interessado', 'Site',
    3000, 3200, 0, array['site', 'landing'], 'muito_alta', 'yes', 'unverified', '2026-11-23T12:00:00Z', '2026-11-23T12:00:00Z'),
  ('00000000-0000-4000-8000-000000000001', 'Lead Quatro', 'cafeteria', 'São Paulo', 'SP', 'negociando', 'Landing',
    4000, 4200, 0, array['landing'], 'alta', 'no', 'no', '2026-11-24T12:00:00Z', '2026-11-24T12:00:00Z'),
  ('00000000-0000-4000-8000-000000000001', 'Lead Cinco', 'pizzaria', 'Campinas', 'SP', 'aceitou', 'Site',
    5000, 5200, 5000, array['site'], 'media', 'yes', 'yes', '2026-11-25T12:00:00Z', '2026-11-25T12:00:00Z'),
  ('00000000-0000-4000-8000-000000000001', 'Lead Seis', null, null, null, 'novo', null,
    0, 0, 0, array[]::text[], 'baixa', 'unverified', 'unverified', '2026-11-26T12:00:00Z', '2026-11-26T12:00:00Z'),
  ('00000000-0000-4000-8000-000000000001', 'Lead Sete', 'barbearia', 'São Paulo', 'SP', 'novo', 'Site',
    7000, 0, 0, array['site'], 'media', 'yes', 'no', '2026-11-26T13:00:00Z', '2026-11-26T13:00:00Z');

insert into public.lead_activities (owner_id, lead_id, type, description, created_at)
select '00000000-0000-4000-8000-000000000001', id, activity.type, activity.description, activity.created_at
from (values
  ('Lead Um', 'primeiro_contato'::text, 'Primeiro contato', '2026-11-21T15:00:00Z'::timestamptz),
  ('Lead Um', 'mensagem', 'Mensagem', '2026-11-22T15:00:00Z'),
  ('Lead Um', 'resposta', 'Resposta um', '2026-11-22T16:00:00Z'),
  ('Lead Dois', 'ligacao', 'Ligação', '2026-11-23T15:00:00Z'),
  ('Lead Dois', 'resposta', 'Resposta dois', '2026-11-24T15:00:00Z'),
  ('Lead Três', 'mensagem', 'Mensagem três', '2026-11-24T16:00:00Z'),
  ('Lead Quatro', 'resposta', 'Resposta sem contato identificado', '2026-11-25T15:00:00Z')
) as activity(name, type, description, created_at)
join public.leads l on l.name = activity.name and l.owner_id = '00000000-0000-4000-8000-000000000001';

select public.convert_lead_to_client(
  (select id from public.leads where name = 'Lead Cinco' and owner_id = '00000000-0000-4000-8000-000000000001'),
  'Site', 5000, date '2026-11-25', 'pix', null, null, null, null, null
);
select pg_temp.report_test_freeze_owner('00000000-0000-4000-8000-000000000001', '2026-11-26T15:00:00Z');

do $$
declare
  result jsonb;
  opportunity_result jsonb;
  receipt_result jsonb;
  contract_id uuid;
  outside_cohort_id uuid;
begin
  result := public.get_report_prospecting(
    '2026-11-20T03:00:00Z', '2026-11-27T03:00:00Z', null, null, null, null
  );
  perform pg_temp.report_test_assert(
    not (
      (result -> 'cohort' ->> 'total')::int <> 7
      or (result -> 'events' ->> 'contacts')::int <> 4
      or (result -> 'events' ->> 'contactedLeads')::int <> 3
      or (result -> 'events' ->> 'responses')::int <> 3
      or (result -> 'events' ->> 'respondedLeads')::int <> 3
      or (result -> 'events' ->> 'conversions')::int <> 1
      or (result -> 'rates' -> 'response' ->> 'value')::numeric <> 1
      or abs((result -> 'rates' -> 'conversion' ->> 'value')::numeric - (1.0 / 7)) > 0.000001
      or pg_catalog.jsonb_array_length(result -> 'ranking') <> 4
      or exists (select 1 from pg_catalog.jsonb_array_elements(result -> 'ranking') item where item ->> 'rank' is null)
      or (select sum((item ->> 'count')::int) from pg_catalog.jsonb_array_elements(result -> 'ranking') item) <> 7
    ),
    'Prospecção ou ranking incorretos.'
  );

  perform pg_temp.report_test_assert(
    coalesce(pg_catalog.jsonb_array_length(result -> 'series'), 0) = 7
    and (select (item ->> 'count')::int from pg_catalog.jsonb_array_elements(result -> 'series') item where item ->> 'label' = '2026-11-25') = 1
    and (select (item ->> 'numerator')::int from pg_catalog.jsonb_array_elements(result -> 'series') item where item ->> 'label' = '2026-11-25') = 1
    and (select (item ->> 'denominator')::int from pg_catalog.jsonb_array_elements(result -> 'series') item where item ->> 'label' = '2026-11-25') = 1
    and (select (item -> 'rate' ->> 'value')::numeric from pg_catalog.jsonb_array_elements(result -> 'series') item where item ->> 'label' = '2026-11-25') = 1
    and (select (item ->> 'count')::int from pg_catalog.jsonb_array_elements(result -> 'series') item where item ->> 'label' = '2026-11-26') = 2
    and (select (item ->> 'numerator')::int from pg_catalog.jsonb_array_elements(result -> 'series') item where item ->> 'label' = '2026-11-26') = 0
    and (select (item ->> 'denominator')::int from pg_catalog.jsonb_array_elements(result -> 'series') item where item ->> 'label' = '2026-11-26') = 2
    and (select (item -> 'rate' ->> 'value')::numeric from pg_catalog.jsonb_array_elements(result -> 'series') item where item ->> 'label' = '2026-11-26') = 0,
    'Série de conversão não preserva o bucket de cadastro da coorte.'
  );

  perform pg_temp.report_test_assert(
    exists (
      select 1
      from pg_catalog.jsonb_array_elements_text(result -> 'meta' -> 'warnings') warning
      where warning = 'Há respostas sem contato identificado no período; a taxa pode superar 100%.'
    ),
    'Aviso obrigatório de resposta sem contato não foi emitido.'
  );

  result := public.get_report_prospecting(
    '2026-11-20T03:00:00Z', '2026-11-27T03:00:00Z', 'barbearia', null, null, null
  );
  perform pg_temp.report_test_assert(
    not (
      (result -> 'cohort' ->> 'total')::int <> 3
      or (result -> 'events' ->> 'contacts')::int <> 3
      or pg_catalog.jsonb_array_length(result -> 'ranking') <> 1
      or (result -> 'ranking' -> 0 ->> 'count')::int <> 3
      or (result -> 'ranking' -> 0 ->> 'rank')::int <> 1
    ),
    'Filtro de nicho ou ranking de grupo único não foi aplicado corretamente.'
  );

  select ct.id into contract_id
  from public.lead_client_links lc
  join public.leads l on l.id = lc.lead_id and l.owner_id = lc.owner_id
  join public.contracts ct
    on ct.source_link_id = lc.id
   and ct.owner_id = lc.owner_id
  where l.owner_id = '00000000-0000-4000-8000-000000000001'
    and l.name = 'Lead Cinco';
  perform pg_temp.report_test_assert(
    contract_id is not null,
    'Contrato da conversão do Lead Cinco não encontrado.'
  );

  receipt_result := public.record_payment(jsonb_build_object(
    'idempotency_key', '00000000-0000-4000-8000-000000000101',
    'contract_id', contract_id,
    'type', 'receipt',
    'amount', '2000.00',
    'received_at', '2026-11-26T18:00:00Z',
    'payment_method', 'pix'
  ));

  perform public.record_payment(jsonb_build_object(
    'idempotency_key', '00000000-0000-4000-8000-000000000102',
    'contract_id', contract_id,
    'related_payment_id', receipt_result ->> 'id',
    'type', 'refund',
    'amount', '500.00',
    'received_at', '2026-11-26T19:00:00Z',
    'payment_method', 'pix'
  ));

  opportunity_result := public.get_report_opportunities(
    '2026-11-20T03:00:00Z', '2026-11-27T03:00:00Z', null, null, null, null
  );
  perform pg_temp.report_test_assert(
    not (
      (opportunity_result ->> 'totalLeads')::int <> 7
      or (opportunity_result ->> 'qualified')::int <> 5
      or (opportunity_result ->> 'notProspected')::int <> 1
      or (opportunity_result ->> 'instagramWithoutSiteConfirmed')::int <> 2
      or (opportunity_result ->> 'instagramWithoutSiteUnverified')::int <> 1
      or (opportunity_result ->> 'estimatedCents')::int <> 1700000
      or (opportunity_result ->> 'negotiatedCents')::int <> 1080000
      or (opportunity_result ->> 'contractedSnapshotCents')::int <> 0
      or (opportunity_result ->> 'receivedLedgerCents')::int <> 150000
      or (opportunity_result -> 'conversionRate' ->> 'numerator')::int <> 1
      or (opportunity_result -> 'conversionRate' ->> 'denominator')::int <> 7
      or abs((opportunity_result -> 'conversionRate' ->> 'value')::numeric - (1.0 / 7)) > 0.000001
      or (opportunity_result -> 'conversionRate' ->> 'sufficient')::boolean <> true
      or pg_catalog.jsonb_array_length(opportunity_result -> 'ranking') <> 3
      or exists (select 1 from pg_catalog.jsonb_array_elements(opportunity_result -> 'ranking') item where item ->> 'rank' is null)
      or (select sum((item ->> 'count')::int) from pg_catalog.jsonb_array_elements(opportunity_result -> 'ranking') item) <> 5
    ),
    'Oportunidades ou ranking incorretos.'
  );

  <<prospecting_cohort_conversion_probe>>
  begin
  insert into public.leads (owner_id, name, niche, city, status, offered_service,
    estimated_value, negotiated_value, contracted_value, needs, priority,
    has_instagram, has_website, created_at, updated_at)
  values ('00000000-0000-4000-8000-000000000001', 'Lead anterior à coorte', 'barbearia', 'São Paulo',
    'aceitou', 'Site', 1000, 1000, 1000, array['site'], 'media', 'yes', 'no',
    '2026-11-19T12:00:00Z', '2026-11-19T12:00:00Z')
  returning id into outside_cohort_id;
  perform public.convert_lead_to_client(
    outside_cohort_id, 'Site', 1000, date '2026-11-26', 'pix', null, null, null, null, null
  );
  perform pg_temp.report_test_freeze_owner('00000000-0000-4000-8000-000000000001', '2026-11-25T15:00:00Z');
  result := public.get_report_prospecting(
    '2026-11-20T03:00:00Z', '2026-11-27T03:00:00Z', null, null, null, null
  );
  perform pg_temp.report_test_assert(
    not (
      (result -> 'cohort' ->> 'total')::int <> 7
      or (result -> 'events' ->> 'conversions')::int <> 2
      or (result -> 'rates' -> 'conversion' ->> 'numerator')::int <> 1
      or (result -> 'rates' -> 'conversion' ->> 'denominator')::int <> 7
      or abs((result -> 'rates' -> 'conversion' ->> 'value')::numeric - (1.0 / 7)) > 0.000001
    ),
    'Conversão de lead fora da coorte contaminou a taxa.'
  );
    raise sqlstate 'P9001';
  exception when sqlstate 'P9001' then null;
  end prospecting_cohort_conversion_probe;

  <<opportunity_overflow_probe>>
  begin
  insert into public.leads (
    owner_id, name, niche, city, state, status, offered_service,
    estimated_value, negotiated_value, contracted_value, needs, priority,
    has_instagram, has_website, created_at, updated_at
  )
  select
    '00000000-0000-4000-8000-000000000001'::uuid,
    'Lead overflow ' || n,
    'barbearia', 'São Paulo', 'SP', 'novo', 'Site',
    99999999999.99, 0, 0, array['site'], 'media',
    'no', 'no', '2026-11-26T12:00:00Z', '2026-11-26T12:00:00Z'
  from generate_series(1, 901) as n;

  begin
    perform public.get_report_opportunities(
      '2026-11-20T03:00:00Z', '2026-11-27T03:00:00Z', null, null, null, null
    );
    raise exception 'Somatório monetário acima do limite seguro foi aceito.';
  exception when sqlstate '22023' then null;
  end;

    raise sqlstate 'P9001';
  exception when sqlstate 'P9001' then null;
  end opportunity_overflow_probe;

  perform pg_catalog.set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000002', true);
  result := public.get_report_prospecting(
    '2026-11-20T03:00:00Z', '2026-11-27T03:00:00Z', null, null, null, null
  );
  perform pg_temp.report_test_assert(
    not ((result -> 'cohort' ->> 'total')::int <> 0),
    'Prospecção vazou dados entre owners.'
  );

  opportunity_result := public.get_report_opportunities(
    '2026-11-20T03:00:00Z', '2026-11-27T03:00:00Z', null, null, null, null
  );
  perform pg_temp.report_test_assert(
    not (
      (opportunity_result ->> 'totalLeads')::int <> 0
      or (opportunity_result ->> 'qualified')::int <> 0
      or (opportunity_result ->> 'estimatedCents')::int <> 0
      or (opportunity_result ->> 'negotiatedCents')::int <> 0
      or (opportunity_result ->> 'contractedSnapshotCents')::int <> 0
      or (opportunity_result ->> 'receivedLedgerCents')::int <> 0
      or (opportunity_result -> 'conversionRate' ->> 'numerator')::int <> 0
      or (opportunity_result -> 'conversionRate' ->> 'denominator')::int <> 0
      or (opportunity_result -> 'conversionRate' -> 'value') is distinct from 'null'::jsonb
    ),
    'Oportunidades vazou dados entre owners.'
  );
end;
$$;

reset role;

do $$
begin
  perform pg_temp.report_test_assert(
    not exists (
      select 1 from pg_catalog.pg_proc p
      join pg_catalog.pg_namespace n on n.oid = p.pronamespace
      where n.nspname = 'public' and p.proname in ('get_report_prospecting', 'get_report_opportunities')
        and p.prosecdef
    ),
    'RPC de relatório marcada security definer.'
  );
  perform pg_temp.report_test_assert(
    not pg_catalog.has_function_privilege('anon', 'public.get_report_prospecting(timestamptz,timestamptz,text,text,text,text)', 'EXECUTE'),
    'RPC de prospecção executável por anon.'
  );
  perform pg_temp.report_test_assert(
    not pg_catalog.has_function_privilege('anon', 'public.get_report_opportunities(timestamptz,timestamptz,text,text,text,text)', 'EXECUTE'),
    'RPC de oportunidades executável por anon.'
  );
  perform pg_temp.report_test_assert(
    not pg_catalog.has_function_privilege('anon', 'public.report_rate_json(bigint,bigint)', 'EXECUTE'),
    'Helper de taxa executável por anon.'
  );
  perform pg_temp.report_test_assert(
    pg_catalog.has_function_privilege('authenticated', 'public.get_report_opportunities(timestamptz,timestamptz,text,text,text,text)', 'EXECUTE'),
    'RPC de oportunidades não executável por authenticated.'
  );
  perform pg_temp.report_test_assert(
    pg_catalog.has_function_privilege('authenticated', 'public.report_rate_json(bigint,bigint)', 'EXECUTE'),
    'Helper de taxa não executável por authenticated.'
  );
end;
$$;

select pg_temp.report_test_seed_owners();
set local role authenticated;
select pg_catalog.set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000001', true);

do $$
declare
  manual jsonb;
  client_id uuid;
  v_timeline_client_id uuid;
  contract_id uuid;
  first_project jsonb;
  second_project jsonb;
  first_id uuid;
  second_id uuid;
  lead_five_id uuid;
  converted_client_id uuid;
  limit_client_id uuid;
  limit_contract_id uuid;
  attention_client_id uuid;
  attention_contract_id uuid;
  project_number integer;
  result jsonb;
  project_result jsonb;
begin
  manual := public.create_client(jsonb_build_object(
    'creation_key', gen_random_uuid(), 'name', 'Cliente manual de relatório',
    'city', 'Santos', 'state', 'SP', 'niche', 'manicure', 'status', 'active',
    'service', 'Consultoria', 'total_value', '750.50', 'contracted_at', date '2026-10-01',
    'due_date', date '2026-12-31', 'payment_method', 'pix'
  ));
  client_id := ((manual ->> 'client')::jsonb ->> 'id')::uuid;
  contract_id := ((manual ->> 'contract')::jsonb ->> 'id')::uuid;

  first_project := public.create_project(jsonb_build_object(
    'client_id', client_id, 'contract_id', contract_id, 'name', 'Projeto concluído',
    'service', 'Consultoria', 'contracted_value', '500.00',
    'start_date', date '2026-11-01', 'due_date', date '2026-11-10', 'priority', 'high'
  ));
  first_id := (first_project ->> 'id')::uuid;
  perform public.set_project_status(first_id, 'completed');

  second_project := public.create_project(jsonb_build_object(
    'client_id', client_id, 'contract_id', contract_id, 'name', 'Projeto em revisão',
    'service', 'Consultoria', 'contracted_value', '250.50',
    'start_date', date '2026-11-01', 'due_date', date '2026-11-20', 'priority', 'medium'
  ));
  second_id := (second_project ->> 'id')::uuid;
  perform public.set_project_status(second_id, 'in_review');

  insert into public.project_tasks (owner_id, project_id, title, status, due_date)
  values ('00000000-0000-4000-8000-000000000001', second_id, 'Tarefa vencida', 'pending', date '2026-11-20');
  insert into public.project_revisions (owner_id, project_id, description, status)
  values ('00000000-0000-4000-8000-000000000001', second_id, 'Revisão pendente', 'requested');

  perform pg_temp.report_test_freeze_owner('00000000-0000-4000-8000-000000000001', '2026-11-25T15:00:00Z');
  result := public.get_report_clients(
    '2026-10-01T03:00:00Z', '2027-01-01T03:00:00Z', null, null, null, null
  );
  perform pg_temp.report_test_assert(
    (result ->> 'total')::int = 2
      and (result ->> 'active')::int = 2
      and (result ->> 'inProject')::int = 1
      and (result ->> 'pendingPayment')::int = 2
      and (result ->> 'pendingCents')::int = 425050
      and (result ->> 'newInPeriod')::int = 2
      and (result ->> 'conversionsInPeriod')::int = 1
      and (
        select count(*) from pg_catalog.jsonb_array_elements(result -> 'history') h
        where h ->> 'type' in ('conversion', 'conversao')
      ) = 1,
    'Clientes incorretos: ' || result::text
  );
  perform pg_temp.report_test_assert(
    not exists (
      select 1 from jsonb_array_elements(result -> 'history') h
      where h ->> 'source' = 'contract'
        and h ->> 'description' like 'Contrato de % registrado.'
    ),
    'Contrato inicial duplicado no histórico.'
  );

  select l.id, lc.client_id into lead_five_id, converted_client_id
  from public.leads l
  join public.lead_client_links lc on lc.lead_id = l.id and lc.owner_id = l.owner_id
  where l.owner_id = '00000000-0000-4000-8000-000000000001'
    and l.name = 'Lead Cinco';
  perform pg_temp.report_test_assert(
    lead_five_id is not null and converted_client_id is not null,
    'Vínculo do Lead Cinco não encontrado para os probes de clientes.'
  );

  result := public.get_report_clients(
    '2026-10-01T03:00:00Z', '2027-01-01T03:00:00Z', null, 'Santos', null, null
  );
  perform pg_temp.report_test_assert(
    (result ->> 'total')::int = 1
      and (result ->> 'newInPeriod')::int = 1
      and (
        select coalesce(sum((item ->> 'count')::int), 0)
        from pg_catalog.jsonb_array_elements(result -> 'series') item
      ) = (result ->> 'newInPeriod')::int,
    'Filtro de cidade ou série de novos clientes incorretos: ' || result::text
  );

  result := public.get_report_clients(
    '2026-10-01T03:00:00Z', '2027-01-01T03:00:00Z', null, null, null, 'Consultoria'
  );
  perform pg_temp.report_test_assert(
    (result ->> 'total')::int = 1,
    'Filtro de serviço de clientes incorreto: ' || result::text
  );

  <<client_status_filter_probe>>
  begin
  set local role postgres;
  update public.clients set status = 'inactive' where id = client_id;
  set local role authenticated;
  result := public.get_report_clients(
    '2026-10-01T03:00:00Z', '2027-01-01T03:00:00Z', null, null, 'inactive', null
  );
  perform pg_temp.report_test_assert(
    (result ->> 'total')::int = 1
      and pg_catalog.jsonb_array_length(result -> 'byStatus') = 1
      and result -> 'byStatus' -> 0 ->> 'key' = 'inactive',
    'Filtro de status de cliente incorreto: ' || result::text
  );
    raise sqlstate 'P9001';
  exception when sqlstate 'P9001' then null;
  end client_status_filter_probe;
  set local role authenticated;

  <<client_series_event_probe>>
  begin
  set local role postgres;
  update public.clients set created_at = '2026-09-15T12:00:00Z'
  where owner_id = '00000000-0000-4000-8000-000000000001';
  update public.lead_client_links set converted_at = '2026-11-26T15:00:00Z'
  where lead_id = lead_five_id;
  set local role authenticated;
  result := public.get_report_clients(
    '2026-10-01T03:00:00Z', '2027-01-01T03:00:00Z', null, null, null, null
  );
  perform pg_temp.report_test_assert(
    (result ->> 'newInPeriod')::int = 0
      and (result ->> 'conversionsInPeriod')::int = 1
      and pg_catalog.jsonb_array_length(result -> 'series') > 0
      and not exists (
        select 1 from pg_catalog.jsonb_array_elements(result -> 'series') point
        where pg_catalog.jsonb_typeof(point -> 'count') is distinct from 'number'
           or (point ->> 'count')::int is distinct from 0
      ),
    'Série de clientes misturou coorte com evento de conversão: ' || result::text
  );
  perform pg_temp.report_test_assert(
    not exists (
      select 1
      from pg_catalog.jsonb_array_elements(result -> 'series') point
      where (select count(*) from pg_catalog.jsonb_object_keys(point) as point_key(key)) <> 3
        or (
          select count(*) from pg_catalog.jsonb_object_keys(point) as point_key(key)
          where point_key.key in ('bucket', 'label', 'count')
        ) <> 3
    ),
    'Ponto da série de clientes não possui exatamente bucket, label e count: ' || result::text
  );
    raise sqlstate 'P9001';
  exception when sqlstate 'P9001' then null;
  end client_series_event_probe;
  set local role authenticated;

  <<client_conversion_fallback_probe>>
  begin
  set local role postgres;
  delete from public.client_activities ca
  where ca.owner_id = '00000000-0000-4000-8000-000000000001'
    and ca.type = 'conversion'
    and ca.metadata ->> 'lead_id' = lead_five_id::text;
  set local role authenticated;
  result := public.get_report_clients(
    '2026-10-01T03:00:00Z', '2027-01-01T03:00:00Z', null, null, null, null
  );
  perform pg_temp.report_test_assert(
    (
      select count(*) from pg_catalog.jsonb_array_elements(result -> 'history') h
      where h ->> 'type' in ('conversion', 'conversao')
    ) = 1
      and exists (
        select 1 from pg_catalog.jsonb_array_elements(result -> 'history') h
        where h ->> 'source' = 'lead' and h ->> 'type' = 'conversao'
      ),
    'Fallback de conversão do lead ausente ou duplicado: ' || result::text
  );
    raise sqlstate 'P9001';
  exception when sqlstate 'P9001' then null;
  end client_conversion_fallback_probe;
  set local role authenticated;

  v_timeline_client_id := client_id;
  <<client_timeline_dedupe_probe>>
  begin
  set local role postgres;
  update public.lead_client_links set client_id = v_timeline_client_id
  where lead_id = lead_five_id;
  set local role authenticated;
  perform pg_temp.report_test_assert(
    v_timeline_client_id is not null
      and (select lcl.client_id from public.lead_client_links lcl where lcl.lead_id = lead_five_id) = v_timeline_client_id,
    'Probe de timeline não apontou o Lead Cinco para o cliente da atividade canônica.'
  );
  insert into public.lead_activities (owner_id, lead_id, type, description, created_at)
  select '00000000-0000-4000-8000-000000000001', lead_five_id, 'observacao', ca.description, ca.created_at
  from public.client_activities ca
  where ca.client_id = v_timeline_client_id
    and ca.description = 'Cliente e contrato inicial cadastrados.';
  perform pg_temp.report_test_assert(
    (
      select count(*) from public.lead_activities
      where lead_id = lead_five_id and type = 'observacao'
        and description = 'Cliente e contrato inicial cadastrados.'
    ) = 1,
    'Probe de timeline não inseriu a atividade lead duplicada.'
  );
  result := public.get_report_clients(
    '2026-10-01T03:00:00Z', '2027-01-01T03:00:00Z', null, 'Santos', null, null
  );
  perform pg_temp.report_test_assert(
    (
      select count(*) from pg_catalog.jsonb_array_elements(result -> 'history') h
      where h ->> 'description' = 'Cliente e contrato inicial cadastrados.'
    ) = 1,
    'Timeline lead/client duplicada no histórico: ' || result::text
  );
    raise sqlstate 'P9001';
  exception when sqlstate 'P9001' then null;
  end client_timeline_dedupe_probe;
  set local role authenticated;

  <<client_history_limit_probe>>
  begin
  manual := public.create_client(jsonb_build_object(
    'creation_key', gen_random_uuid(), 'name', 'Cliente do limite de histórico',
    'city', 'Limite', 'state', 'SP', 'niche', 'manicure', 'status', 'active',
    'service', 'Consultoria', 'total_value', '0.00', 'contracted_at', date '2026-10-01',
    'due_date', date '2026-12-31', 'payment_method', 'pix'
  ));
  limit_client_id := ((manual ->> 'client')::jsonb ->> 'id')::uuid;
  limit_contract_id := ((manual ->> 'contract')::jsonb ->> 'id')::uuid;
  set local role postgres;
  update public.client_activities as ca
  set created_at = '2026-11-20T12:00:00Z'
  where ca.client_id = limit_client_id
    and ca.contract_id = limit_contract_id
    and ca.description = 'Cliente e contrato inicial cadastrados.';
  set local role authenticated;
  for project_number in 1..99 loop
    perform pg_temp.report_test_add_client_activity(
      limit_client_id,
      'Evento de limite ' || project_number,
      '2026-11-20T12:00:00Z'::timestamptz + project_number * interval '1 minute'
    );
  end loop;
  result := public.get_report_clients(
    '2026-10-01T03:00:00Z', '2027-01-01T03:00:00Z', null, 'Limite', null, null
  );
  perform pg_temp.report_test_assert(
    pg_catalog.jsonb_array_length(result -> 'history') = 100
      and (result ->> 'historyTruncated')::boolean = false
      and not exists (
        select 1 from pg_catalog.jsonb_array_elements_text(result -> 'meta' -> 'warnings') warning
        where warning = 'O histórico está limitado aos 100 eventos mais recentes.'
      ),
    'Limite de 100 eventos do histórico não preservou o fixture completo: ' || result::text
  );
  perform pg_temp.report_test_add_client_activity(
    limit_client_id,
    'Evento de limite 100',
    '2026-11-20T13:40:00Z'
  );
  result := public.get_report_clients(
    '2026-10-01T03:00:00Z', '2027-01-01T03:00:00Z', null, 'Limite', null, null
  );
  perform pg_temp.report_test_assert(
    pg_catalog.jsonb_array_length(result -> 'history') = 100
      and (result ->> 'historyTruncated')::boolean = true
      and exists (
        select 1 from pg_catalog.jsonb_array_elements_text(result -> 'meta' -> 'warnings') warning
        where warning = 'O histórico está limitado aos 100 eventos mais recentes.'
      ),
    'Limite de 101 eventos do histórico não truncou ou não avisou: ' || result::text
  );
    raise sqlstate 'P9001';
  exception when sqlstate 'P9001' then null;
  end client_history_limit_probe;
  set local role authenticated;

  update public.leads l set niche = 'barbearia'
  where l.name = 'Lead Cinco'
    and l.owner_id = '00000000-0000-4000-8000-000000000001';

  result := public.get_report_clients(
    '2026-10-01T03:00:00Z', '2027-01-01T03:00:00Z', 'barbearia', null, null, null
  );
  perform pg_temp.report_test_assert(
    (result ->> 'total')::int = 1
      and not exists (
        select 1 from jsonb_array_elements(result -> 'byNiche') g
        where g ->> 'key' <> 'barbearia'
      ),
    'Nicho do cliente convertido não veio do lead vinculado: ' || result::text
  );

  result := public.get_report_clients(
    '2026-10-01T03:00:00Z', '2027-01-01T03:00:00Z', 'pizzaria', null, null, null
  );
  perform pg_temp.report_test_assert(
    (result ->> 'total')::int = 0,
    'Nicho manual substituiu o vínculo do lead convertido: ' || result::text
  );

  update public.leads l set niche = 'pizzaria'
  where l.name = 'Lead Cinco'
    and l.owner_id = '00000000-0000-4000-8000-000000000001';

  <<converted_client_null_niche_probe>>
  begin
  set local role postgres;
  update public.leads set niche = null where id = lead_five_id;
  update public.clients set niche = 'manicure' where id = converted_client_id;
  set local role authenticated;
  result := public.get_report_clients(
    '2026-10-01T03:00:00Z', '2027-01-01T03:00:00Z', null, 'Campinas', null, null
  );
  perform pg_temp.report_test_assert(
    (result ->> 'total')::int = 1
      and pg_catalog.jsonb_array_length(result -> 'byNiche') = 1
      and result -> 'byNiche' -> 0 ->> 'key' = 'Não informado',
    'Nicho nulo do lead convertido caiu no nicho manual: ' || result::text
  );
  result := public.get_report_clients(
    '2026-10-01T03:00:00Z', '2027-01-01T03:00:00Z', 'manicure', 'Campinas', null, null
  );
  perform pg_temp.report_test_assert(
    (result ->> 'total')::int = 0,
    'Filtro de nicho manual encontrou cliente convertido com nicho de lead nulo: ' || result::text
  );
    raise sqlstate 'P9001';
  exception when sqlstate 'P9001' then null;
  end converted_client_null_niche_probe;
  set local role authenticated;

  project_result := public.get_report_projects(
    '2026-10-01T03:00:00Z', '2027-01-01T03:00:00Z', null, null, null, null
  );
  perform pg_temp.report_test_assert(
    not (
      (project_result ->> 'total')::int <> 2
      or (project_result ->> 'delayed')::int <> 1
      or (project_result -> 'completionRate' ->> 'numerator')::int <> 1
      or (project_result -> 'completionRate' ->> 'denominator')::int <> 2
      or (project_result -> 'completionRate' ->> 'value')::numeric <> 0.5
      or (project_result -> 'completionRate' ->> 'sufficient')::boolean is distinct from false
      or (select count(*) from pg_catalog.jsonb_array_elements_text(project_result -> 'meta' -> 'warnings')) <> 1
      or not exists (
        select 1 from pg_catalog.jsonb_array_elements_text(project_result -> 'meta' -> 'warnings') warning
        where warning = 'Taxa de conclusão sem amostra mínima de 5 projetos.'
      )
      or (project_result -> 'attention' ->> 'total')::int <> 1
      or (project_result -> 'attention' ->> 'pendingReview')::int <> 1
      or (project_result -> 'attention' ->> 'pendingApproval')::int <> 0
      or (project_result -> 'attention' ->> 'overdueTasks')::int <> 1
      or (
        select item -> 'reasons'
        from pg_catalog.jsonb_array_elements(project_result -> 'attention' -> 'items') item
        where item ->> 'projectId' = second_id::text
      ) is distinct from '["Prazo vencido","Revisão pendente","Tarefa vencida"]'::jsonb
    ),
    'Projetos incorretos: ' || project_result::text
  );
  perform pg_temp.report_test_assert(
    (project_result ->> 'averageDurationDays')::numeric = 26.50,
    'Prazo médio de 26,50 dias divergiu: ' || project_result::text
  );
  perform pg_temp.report_test_assert(
    (
      select coalesce(sum((item ->> 'count')::int), 0)
      from pg_catalog.jsonb_array_elements(project_result -> 'productivity') item
    ) = 1
      and exists (
        select 1 from pg_catalog.jsonb_array_elements(project_result -> 'productivity') item
        where item ->> 'label' = '2026-11-23' and (item ->> 'count')::int = 1
      ),
    'Produtividade de projetos incorreta: ' || project_result::text
  );

  project_result := public.get_report_projects(
    '2026-10-01T03:00:00Z', '2027-01-01T03:00:00Z', null, 'Santos', null, null
  );
  perform pg_temp.report_test_assert(
    (project_result ->> 'total')::int = 2,
    'Filtro de cidade de projetos incorreto: ' || project_result::text
  );

  project_result := public.get_report_projects(
    '2026-10-01T03:00:00Z', '2027-01-01T03:00:00Z', null, null, null, 'Consultoria'
  );
  perform pg_temp.report_test_assert(
    (project_result ->> 'total')::int = 2,
    'Filtro de serviço de projetos incorreto: ' || project_result::text
  );

  project_result := public.get_report_projects(
    '2026-10-01T03:00:00Z', '2027-01-01T03:00:00Z', null, null, 'completed', null
  );
  perform pg_temp.report_test_assert(
    (project_result ->> 'total')::int = 1
      and (project_result -> 'completionRate' ->> 'numerator')::int = 1
      and (project_result -> 'completionRate' ->> 'denominator')::int = 1
      and (project_result -> 'completionRate' ->> 'value')::numeric = 1
      and (project_result -> 'completionRate' ->> 'sufficient')::boolean = false
      and exists (
        select 1 from pg_catalog.jsonb_array_elements_text(project_result -> 'meta' -> 'warnings') warning
        where warning = 'Taxa de conclusão sem amostra mínima de 5 projetos.'
      ),
    'Filtro de projetos concluídos ou taxa bruta incorretos: ' || project_result::text
  );

  project_result := public.get_report_projects(
    '2026-10-01T03:00:00Z', '2027-01-01T03:00:00Z', null, null, 'in_review', null
  );
  perform pg_temp.report_test_assert(
    (project_result ->> 'total')::int = 1
      and (project_result -> 'attention' ->> 'total')::int = 1,
    'Filtro de projetos em revisão incorreto: ' || project_result::text
  );

  <<project_pending_approval_probe>>
  begin
  perform public.set_project_status(second_id, 'awaiting_approval');
  project_result := public.get_report_projects(
    '2026-10-01T03:00:00Z', '2027-01-01T03:00:00Z', null, null, null, null
  );
  perform pg_temp.report_test_assert(
    (project_result -> 'attention' ->> 'pendingApproval')::int = 1
      and exists (
        select 1
        from pg_catalog.jsonb_array_elements(project_result -> 'attention' -> 'items') item
        cross join lateral pg_catalog.jsonb_array_elements_text(item -> 'reasons') reason(value)
        where item ->> 'projectId' = second_id::text and reason.value = 'Aprovação pendente'
      ),
    'Aprovação pendente não apareceu na atenção: ' || project_result::text
  );
    raise sqlstate 'P9001';
  exception when sqlstate 'P9001' then null;
  end project_pending_approval_probe;

  <<project_attention_limit_probe>>
  begin
  manual := public.create_client(jsonb_build_object(
    'creation_key', gen_random_uuid(), 'name', 'Cliente do limite de atenção',
    'city', 'Atencao', 'state', 'SP', 'niche', 'manicure', 'status', 'active',
    'service', 'Consultoria', 'total_value', '51.00', 'contracted_at', date '2026-10-01',
    'due_date', date '2026-12-31', 'payment_method', 'pix'
  ));
  attention_client_id := ((manual ->> 'client')::jsonb ->> 'id')::uuid;
  attention_contract_id := ((manual ->> 'contract')::jsonb ->> 'id')::uuid;
  for project_number in 1..50 loop
    perform public.create_project(jsonb_build_object(
      'client_id', attention_client_id, 'contract_id', attention_contract_id,
      'name', 'Atenção ' || project_number, 'service', 'Consultoria',
      'contracted_value', '1.00', 'start_date', date '2026-11-01',
      'due_date', date '2026-11-20', 'priority', 'medium'
    ));
  end loop;
  project_result := public.get_report_projects(
    '2026-10-01T03:00:00Z', '2027-01-01T03:00:00Z', null, 'Atencao', null, null
  );
  perform pg_temp.report_test_assert(
    (project_result -> 'attention' ->> 'total')::int = 50
      and pg_catalog.jsonb_array_length(project_result -> 'attention' -> 'items') = 50
      and (project_result -> 'attention' ->> 'truncated')::boolean = false
      and not exists (
        select 1 from pg_catalog.jsonb_array_elements_text(project_result -> 'meta' -> 'warnings') warning
        where warning = 'A lista de atenção está limitada aos 50 projetos mais recentes.'
      ),
    'Limite de 50 projetos de atenção não preservou o fixture completo: ' || project_result::text
  );
  perform public.create_project(jsonb_build_object(
    'client_id', attention_client_id, 'contract_id', attention_contract_id,
    'name', 'Atenção 51', 'service', 'Consultoria', 'contracted_value', '1.00',
    'start_date', date '2026-11-01', 'due_date', date '2026-11-20', 'priority', 'medium'
  ));
  project_result := public.get_report_projects(
    '2026-10-01T03:00:00Z', '2027-01-01T03:00:00Z', null, 'Atencao', null, null
  );
  perform pg_temp.report_test_assert(
    (project_result -> 'attention' ->> 'total')::int = 51
      and pg_catalog.jsonb_array_length(project_result -> 'attention' -> 'items') = 50
      and (project_result -> 'attention' ->> 'truncated')::boolean = true
      and exists (
        select 1 from pg_catalog.jsonb_array_elements_text(project_result -> 'meta' -> 'warnings') warning
        where warning = 'A lista de atenção está limitada aos 50 projetos mais recentes.'
      ),
    'Limite de 51 projetos de atenção não truncou ou não avisou: ' || project_result::text
  );
    raise sqlstate 'P9001';
  exception when sqlstate 'P9001' then null;
  end project_attention_limit_probe;

  perform pg_catalog.set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000002', true);
  result := public.get_report_clients(
    '2026-10-01T03:00:00Z', '2027-01-01T03:00:00Z', null, null, null, null
  );
  perform pg_temp.report_test_assert(
    not (
      (result ->> 'total')::int <> 0
      or (result ->> 'pendingPayment')::int <> 0
      or (result ->> 'pendingCents')::int <> 0
      or pg_catalog.jsonb_array_length(result -> 'history') <> 0
    ),
    'Clientes vazou dados entre owners: ' || result::text
  );

  project_result := public.get_report_projects(
    '2026-10-01T03:00:00Z', '2027-01-01T03:00:00Z', null, null, null, null
  );
  perform pg_temp.report_test_assert(
    not (
      (project_result ->> 'total')::int <> 0
      or (project_result -> 'attention' ->> 'total')::int <> 0
      or pg_catalog.jsonb_array_length(project_result -> 'attention' -> 'items') <> 0
    ),
    'Projetos vazou dados entre owners: ' || project_result::text
  );
end;
$$;

select pg_temp.report_test_seed_owners();
set local role authenticated;
select pg_catalog.set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000001', true);

do $$
declare
  converted_contract uuid;
  manual_contract uuid;
  overdue_contract uuid;
  receipt jsonb;
  receipt_id uuid;
  paid_expense jsonb;
  pending_expense jsonb;
  cancelled_expense jsonb;
  overdue_client jsonb;
  probe_contract jsonb;
  probe_installment uuid;
  probe_receipt jsonb;
  result jsonb;
begin
  select ct.id into converted_contract
  from public.contracts ct
  join public.lead_client_links lc on lc.id = ct.source_link_id
  join public.leads l on l.id = lc.lead_id
  where l.name = 'Lead Cinco' and l.owner_id = '00000000-0000-4000-8000-000000000001';
  perform pg_temp.report_test_assert(
    converted_contract is not null,
    'Contrato convertido do Lead Cinco ausente.'
  );

  select id into manual_contract from public.contracts
  where client_id in (select id from public.clients where name = 'Cliente manual de relatório')
    and owner_id = '00000000-0000-4000-8000-000000000001';
  perform pg_temp.report_test_assert(
    manual_contract is not null,
    'Contrato manual de relatório ausente.'
  );

  perform public.record_payment(pg_catalog.jsonb_build_object(
    'contract_id', manual_contract, 'type', 'receipt', 'amount', '100.00',
    'received_at', '2026-11-19T15:00:00Z', 'payment_method', 'pix',
    'idempotency_key', '00000000-0000-4000-8000-000000000906'
  ));

  receipt := public.record_payment(pg_catalog.jsonb_build_object(
    'contract_id', converted_contract, 'type', 'receipt', 'amount', '2000.00',
    'received_at', '2026-11-21T15:00:00Z', 'payment_method', 'pix',
    'idempotency_key', '00000000-0000-4000-8000-000000000901'
  ));
  receipt_id := (receipt ->> 'id')::uuid;
  perform public.record_payment(pg_catalog.jsonb_build_object(
    'contract_id', converted_contract, 'type', 'refund', 'amount', '500.00',
    'received_at', '2026-11-22T15:00:00Z', 'payment_method', 'pix',
    'related_payment_id', receipt_id, 'idempotency_key', '00000000-0000-4000-8000-000000000902'
  ));
  perform public.record_payment(pg_catalog.jsonb_build_object(
    'contract_id', manual_contract, 'type', 'receipt', 'amount', '250.00',
    'received_at', '2026-11-23T15:00:00Z', 'payment_method', 'transferencia',
    'idempotency_key', '00000000-0000-4000-8000-000000000903'
  ));

  paid_expense := public.create_expense(pg_catalog.jsonb_build_object(
    'description', 'Despesa paga de relatório', 'amount', '300.00', 'expense_date', '2026-11-10',
    'due_date', '2026-11-24', 'contract_id', manual_contract
  ));
  perform public.pay_expense((paid_expense ->> 'id')::uuid, pg_catalog.jsonb_build_object(
    'paid_at', '2026-11-24T15:00:00Z', 'payment_method', 'pix'
  ));

  pending_expense := public.create_expense(pg_catalog.jsonb_build_object(
    'description', 'Despesa pendente vencida', 'amount', '100.00', 'expense_date', '2026-11-20',
    'due_date', '2026-11-21', 'contract_id', manual_contract
  ));
  cancelled_expense := public.create_expense(pg_catalog.jsonb_build_object(
    'description', 'Despesa cancelada', 'amount', '999.00', 'expense_date', '2026-11-24',
    'contract_id', manual_contract
  ));
  perform public.cancel_expense((cancelled_expense ->> 'id')::uuid);

  overdue_client := public.create_client(pg_catalog.jsonb_build_object(
    'creation_key', gen_random_uuid(), 'name', 'Cliente vencido de relatório',
    'city', 'São Paulo', 'state', 'SP', 'niche', 'barbearia', 'status', 'active',
    'service', 'Site', 'total_value', '100.00', 'contracted_at', date '2026-10-01',
    'due_date', date '2026-11-21', 'payment_method', 'pix'
  ));
  select id into overdue_contract from public.contracts
  where client_id = ((overdue_client -> 'client') ->> 'id')::uuid
    and owner_id = '00000000-0000-4000-8000-000000000001';
  perform pg_temp.report_test_assert(
    overdue_contract is not null,
    'Contrato vencido de relatório ausente.'
  );

  perform pg_temp.report_test_freeze_owner('00000000-0000-4000-8000-000000000001', '2026-11-25T15:00:00Z');
  result := public.get_report_financial(
    '2026-11-20T03:00:00Z', '2026-11-27T03:00:00Z', null, null, null, null
  );
  perform pg_temp.report_test_assert(
    (result ->> 'contractedActiveCents')::bigint = 585050,
    'Contratado ativo incorreto.'
  );
  perform pg_temp.report_test_assert(
    (result ->> 'receivedHistoricalCents')::bigint = 335000,
    'Recebido histórico incorreto.'
  );
  perform pg_temp.report_test_assert(
    (result ->> 'pendingCents')::bigint = 250050,
    'Pendente incorreto.'
  );
  perform pg_temp.report_test_assert(
    (result ->> 'periodReceiptsCents')::bigint = 425000,
    'Recebimentos do período incorretos.'
  );
  perform pg_temp.report_test_assert(
    (result ->> 'periodRefundsCents')::bigint = 100000,
    'Estornos do período incorretos.'
  );
  perform pg_temp.report_test_assert(
    (result ->> 'periodNetReceiptsCents')::bigint = 325000,
    'Recebido líquido do período incorreto.'
  );
  perform pg_temp.report_test_assert(
    (result ->> 'periodPaidExpensesCents')::bigint = 30000,
    'Despesas pagas do período incorretas.'
  );
  perform pg_temp.report_test_assert(
    (result ->> 'pendingExpensesCents')::bigint = 10000,
    'Despesas pendentes incorretas.'
  );
  perform pg_temp.report_test_assert(
    (result ->> 'periodProfitCents')::bigint = 295000,
    'Lucro realizado incorreto.'
  );
  perform pg_temp.report_test_assert(
    (result ->> 'overdueCents')::bigint = 10000,
    'Recebíveis vencidos incorretos.'
  );
  perform pg_temp.report_test_assert(
    (result ->> 'overdueExpensesCents')::bigint = 10000,
    'Despesas vencidas incorretas.'
  );
  perform pg_temp.report_test_assert(
    pg_catalog.jsonb_array_length(result -> 'cashFlow') = 7,
    'Fluxo de caixa não possui os 7 buckets diários esperados.'
  );
  perform pg_temp.report_test_assert(
    (result -> 'cashFlow' -> (pg_catalog.jsonb_array_length(result -> 'cashFlow') - 1) ->> 'balanceCents')::bigint = 305000,
    'Saldo acumulado não inclui abertura de 100,00 e movimentos do período.'
  );
  perform pg_temp.report_test_assert(
    pg_catalog.jsonb_array_length(result -> 'categories') = 1,
    'Categorias de despesas pagas incorretas.'
  );
  perform pg_temp.report_test_assert(
    exists (
      select 1 from pg_catalog.jsonb_array_elements(result -> 'categories') item
      where item -> 'categoryId' = 'null'::jsonb
        and item ->> 'name' = 'Não informado'
        and (item ->> 'amountCents')::bigint = 30000
    ),
    'Categoria Não informado com 300,00 ausente.'
  );
  perform pg_temp.report_test_assert(
    pg_catalog.jsonb_array_length(result -> 'paymentMethods') = 2,
    'Formas de pagamento incorretas.'
  );
  perform pg_temp.report_test_assert(
    exists (
      select 1 from pg_catalog.jsonb_array_elements(result -> 'paymentMethods') item
      where item ->> 'method' = 'pix'
        and (item ->> 'receiptsCents')::bigint = 400000
        and (item ->> 'refundsCents')::bigint = 100000
    ),
    'Totais pix incorretos.'
  );
  perform pg_temp.report_test_assert(
    exists (
      select 1 from pg_catalog.jsonb_array_elements(result -> 'paymentMethods') item
      where item ->> 'method' = 'transferencia'
        and (item ->> 'receiptsCents')::bigint = 25000
        and (item ->> 'refundsCents')::bigint = 0
    ),
    'Totais de transferência incorretos.'
  );
  perform pg_temp.report_test_assert(
    exists (
      select 1 from pg_catalog.jsonb_array_elements(result -> 'overdue') item
      where item ->> 'contractId' = overdue_contract::text
        and (item ->> 'remainingCents')::bigint = 10000
    ),
    'Contrato vencido ausente da lista de atrasados.'
  );
  perform pg_temp.report_test_assert(
    (result ->> 'listsTruncated')::boolean = false,
    'Listas financeiras truncadas indevidamente.'
  );
  perform pg_temp.report_test_assert(
    result -> 'meta' -> 'filters' -> 'status' = 'null'::jsonb,
    'Status financeiro deveria ser null.'
  );

  result := public.get_report_financial(
    '2026-11-20T03:00:00Z', '2026-11-27T03:00:00Z', null, null, null, 'Consultoria'
  );
  perform pg_temp.report_test_assert(
    (result ->> 'periodReceiptsCents')::bigint = 25000,
    'Filtro de serviço financeiro incorreto nos recebimentos.'
  );
  perform pg_temp.report_test_assert(
    (result ->> 'periodPaidExpensesCents')::bigint = 30000,
    'Filtro de serviço financeiro incorreto nas despesas.'
  );
  perform pg_temp.report_test_assert(
    (result ->> 'periodProfitCents')::bigint = -5000,
    'Filtro de serviço financeiro incorreto no lucro.'
  );
  perform pg_temp.report_test_assert(
    exists (
      select 1 from pg_catalog.jsonb_array_elements_text(result -> 'meta' -> 'warnings') warning
      where warning = 'Despesas sem contrato/projeto não podem ser atribuídas aos filtros dimensionais.'
    ),
    'Aviso de despesas sem vínculo dimensional ausente.'
  );

  <<report_allocated_refund_probe>>
  begin
  probe_contract := public.create_contract(pg_catalog.jsonb_build_object(
    'creation_key', gen_random_uuid(), 'client_id', ((overdue_client -> 'client') ->> 'id')::uuid,
    'service', 'Consultoria de teste de estorno', 'total_value', '100.00',
    'contracted_at', date '2026-11-01', 'due_date', date '2026-11-20'
  ));
  perform public.replace_contract_installments(
    (probe_contract ->> 'id')::uuid,
    pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object('amount', '100.00', 'due_date', '2026-11-20'))
  );
  select id into probe_installment from public.contract_installments
  where contract_id = (probe_contract ->> 'id')::uuid
    and owner_id = '00000000-0000-4000-8000-000000000001';
  probe_receipt := public.record_payment(pg_catalog.jsonb_build_object(
    'contract_id', (probe_contract ->> 'id')::uuid, 'type', 'receipt', 'amount', '20.00',
    'received_at', '2026-11-21T15:00:00Z', 'payment_method', 'pix',
    'idempotency_key', '00000000-0000-4000-8000-000000000904',
    'allocations', pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object('installment_id', probe_installment, 'amount', '20.00'))
  ));
  perform public.record_payment(pg_catalog.jsonb_build_object(
    'contract_id', (probe_contract ->> 'id')::uuid, 'type', 'refund', 'amount', '5.00',
    'received_at', '2026-11-22T15:00:00Z', 'payment_method', 'pix',
    'related_payment_id', (probe_receipt ->> 'id')::uuid,
    'idempotency_key', '00000000-0000-4000-8000-000000000905',
    'allocations', pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object('installment_id', probe_installment, 'amount', '5.00'))
  ));
  result := public.get_report_financial(
    '2026-11-20T03:00:00Z', '2026-11-27T03:00:00Z', null, null, null,
    'Consultoria de teste de estorno'
  );
  perform pg_temp.report_test_assert(
    (result ->> 'pendingCents')::bigint = 8500,
    'Estorno alocado não reabriu o pendente da parcela.'
  );
  perform pg_temp.report_test_assert(
    (result ->> 'overdueCents')::bigint = 8500,
    'Estorno alocado não reabriu o vencido da parcela.'
  );
  perform pg_temp.report_test_assert(
    (result ->> 'periodNetReceiptsCents')::bigint = 1500,
    'Recebido líquido do probe de estorno incorreto.'
  );
  perform pg_temp.report_test_assert(
    exists (
      select 1 from pg_catalog.jsonb_array_elements(result -> 'overdue') item
      where item ->> 'contractId' = (probe_contract ->> 'id')::text
        and (item ->> 'remainingCents')::bigint = 8500
    ),
    'Parcela reaberta pelo estorno ausente da lista de atrasados.'
  );
    raise sqlstate 'P9001';
  exception when sqlstate 'P9001' then null;
  end report_allocated_refund_probe;

  begin
    perform public.get_report_financial(
      '2026-11-20T03:00:00Z', '2026-11-27T03:00:00Z', null, null, 'active', null
    );
    raise exception 'Status financeiro foi aceito.';
  exception when sqlstate '22023' then null;
  end;
end;
$$;

select pg_temp.report_test_seed_owners();
set local role authenticated;
select pg_catalog.set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000001', true);

do $$
declare
  result jsonb;
  page_one jsonb;
  page_two jsonb;
  cursor jsonb;
  next_cursor jsonb;
  seen uuid[] := array[]::uuid[];
  current_id uuid;
  inserted_id uuid;
  consolidated_page jsonb;
  consolidated_cursor jsonb;
  consolidated_next jsonb;
  consolidated_key text;
  consolidated_keys text[] := array[]::text[];
  consolidated_total bigint;
  consolidated_rows jsonb := '[]'::jsonb;
begin
  result := public.get_report_consolidated(
    '2026-11-20T03:00:00Z', '2026-11-27T03:00:00Z', null, null, null, null
  );
  perform pg_temp.report_test_assert(
    (result -> 'totals' ->> 'leads')::bigint = 7
      and (result -> 'totals' ->> 'clients')::bigint = 3
      and (result -> 'totals' ->> 'projects')::bigint = 2
      and (result -> 'totals' ->> 'movements')::bigint = 6
      and (result -> 'totals' ->> 'receiptsCents')::bigint = 425000
      and (result -> 'totals' ->> 'refundsCents')::bigint = 100000
      and (result -> 'totals' ->> 'paidExpensesCents')::bigint = 30000
      and (result -> 'totals' ->> 'netCents')::bigint = 295000,
    'Consolidado incorreto: ' || result::text
  );
  perform pg_temp.report_test_assert(
    pg_catalog.jsonb_array_length(result -> 'byPeriod') > 0
      and pg_catalog.jsonb_array_length(result -> 'byNiche') > 0
      and pg_catalog.jsonb_array_length(result -> 'byCity') > 0
      and pg_catalog.jsonb_array_length(result -> 'byService') > 0
      and pg_catalog.jsonb_array_length(result -> 'crossBuckets') > 0,
    'Consolidado sem payload não vazio para validação dos buckets: ' || result::text
  );
  perform pg_temp.report_test_assert(
    not exists (
      select 1 from pg_catalog.jsonb_array_elements_text(result -> 'meta' -> 'warnings') warning
      where warning = 'Nenhum fato no período e nos filtros selecionados.'
    ),
    'Consolidado com fatos emitiu aviso incorreto de ausência: ' || result::text
  );
  perform pg_temp.report_test_assert(
    not exists (
      select 1 from (
        select x from pg_catalog.jsonb_array_elements(result -> 'byPeriod') x
        union all select x from pg_catalog.jsonb_array_elements(result -> 'byNiche') x
        union all select x from pg_catalog.jsonb_array_elements(result -> 'byCity') x
        union all select x from pg_catalog.jsonb_array_elements(result -> 'byService') x
        union all select x from pg_catalog.jsonb_array_elements(result -> 'crossBuckets') x
      ) buckets
      where pg_catalog.jsonb_typeof(buckets.x -> 'bucket') is distinct from 'string'
        or buckets.x ->> 'bucket' = 'Todos'
        or buckets.x ->> 'bucket' !~ '^\d{4}-\d{2}-\d{2}(?:[T ]\d{2}:\d{2}:\d{2}(?:\.\d+)?)?$'
    ),
    'Consolidado emitiu bucket textual, ausente ou com fuso inválido: ' || result::text
  );
  perform pg_temp.report_test_assert(
    not exists (
      select 1 from (
        select x from pg_catalog.jsonb_array_elements(result -> 'byNiche') x
        union all select x from pg_catalog.jsonb_array_elements(result -> 'byCity') x
        union all select x from pg_catalog.jsonb_array_elements(result -> 'byService') x
      ) dimensions
      where (dimensions.x ->> 'bucket')::timestamp is distinct from
        ('2026-11-20T03:00:00Z'::timestamptz at time zone 'America/Sao_Paulo')
    ),
    'Buckets dimension-only não representam p_start: ' || result::text
  );
  perform pg_temp.report_test_assert(
    (select coalesce(sum((x ->> 'leads')::bigint), 0) from pg_catalog.jsonb_array_elements(result -> 'crossBuckets') x)
      = (result -> 'totals' ->> 'leads')::bigint
    and (select coalesce(sum((x ->> 'clients')::bigint), 0) from pg_catalog.jsonb_array_elements(result -> 'crossBuckets') x)
      = (result -> 'totals' ->> 'clients')::bigint
    and (select coalesce(sum((x ->> 'projects')::bigint), 0) from pg_catalog.jsonb_array_elements(result -> 'crossBuckets') x)
      = (result -> 'totals' ->> 'projects')::bigint
    and (select coalesce(sum((x ->> 'movements')::bigint), 0) from pg_catalog.jsonb_array_elements(result -> 'crossBuckets') x)
      = (result -> 'totals' ->> 'movements')::bigint
    and (select coalesce(sum((x ->> 'receiptsCents')::bigint), 0) from pg_catalog.jsonb_array_elements(result -> 'crossBuckets') x)
      = (result -> 'totals' ->> 'receiptsCents')::bigint
    and (select coalesce(sum((x ->> 'refundsCents')::bigint), 0) from pg_catalog.jsonb_array_elements(result -> 'crossBuckets') x)
      = (result -> 'totals' ->> 'refundsCents')::bigint
    and (select coalesce(sum((x ->> 'paidExpensesCents')::bigint), 0) from pg_catalog.jsonb_array_elements(result -> 'crossBuckets') x)
      = (result -> 'totals' ->> 'paidExpensesCents')::bigint
    and (select coalesce(sum((x ->> 'leadEstimatedCents')::bigint), 0) from pg_catalog.jsonb_array_elements(result -> 'crossBuckets') x)
      = (result -> 'totals' ->> 'leadEstimatedCents')::bigint
    and (select coalesce(sum((x ->> 'leadNegotiatedCents')::bigint), 0) from pg_catalog.jsonb_array_elements(result -> 'crossBuckets') x)
      = (result -> 'totals' ->> 'leadNegotiatedCents')::bigint
    and (select coalesce(sum((x ->> 'leadContractedSnapshotCents')::bigint), 0) from pg_catalog.jsonb_array_elements(result -> 'crossBuckets') x)
      = (result -> 'totals' ->> 'leadContractedSnapshotCents')::bigint
    and (select coalesce(sum((x ->> 'contractContractedCents')::bigint), 0) from pg_catalog.jsonb_array_elements(result -> 'crossBuckets') x)
      = (result -> 'totals' ->> 'contractContractedCents')::bigint
    and (select coalesce(sum((x ->> 'projectContractedCents')::bigint), 0) from pg_catalog.jsonb_array_elements(result -> 'crossBuckets') x)
      = (result -> 'totals' ->> 'projectContractedCents')::bigint,
    'CrossBuckets não fecha com os totais consolidados: ' || result::text
  );

  page_one := public.get_report_export(
    'leads', '2026-11-20T03:00:00Z', '2026-11-27T03:00:00Z',
    null, null, null, null, null, 2
  );
  perform pg_temp.report_test_assert(
    (page_one ->> 'total')::bigint = 7
      and pg_catalog.jsonb_array_length(page_one -> 'rows') = 2
      and pg_catalog.jsonb_typeof(page_one -> 'next_cursor') = 'object',
    'Primeira página de export incorreta: ' || page_one::text
  );
  cursor := page_one -> 'next_cursor';
  perform pg_temp.report_test_assert(
    cursor ->> 'id' is not distinct from page_one -> 'rows' -> 1 ->> 'id'
      and cursor ->> 'occurredAt' is not distinct from (
        select pg_catalog.to_char(d.sort_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"')
        from public.report_export_detail d
        where d.module = 'leads' and d.id = (page_one -> 'rows' -> 1 ->> 'id')::uuid
      ),
    'Cursor não representa a última linha retornada: ' || cursor::text
  );
  for current_id in select (row ->> 'id')::uuid from pg_catalog.jsonb_array_elements(page_one -> 'rows') row loop
    seen := pg_catalog.array_append(seen, current_id);
  end loop;

  <<report_export_mutation>>
  begin
  insert into public.leads (owner_id, name, niche, city, status, offered_service, needs, created_at, updated_at)
  values ('00000000-0000-4000-8000-000000000001', 'Lead inserido após cursor', 'barbearia', 'São Paulo',
    'novo', 'Site', array['site'], '2026-11-26T20:00:00Z', '2026-11-26T20:00:00Z')
  returning id into inserted_id;

  loop
    page_two := public.get_report_export(
      'leads', '2026-11-20T03:00:00Z', '2026-11-27T03:00:00Z',
      null, null, null, null, cursor, 2
    );
    for current_id in select (row ->> 'id')::uuid from pg_catalog.jsonb_array_elements(page_two -> 'rows') row loop
      perform pg_temp.report_test_assert(
        current_id <> all(seen),
        'Cursor duplicou o lead ' || current_id::text || '.'
      );
      seen := pg_catalog.array_append(seen, current_id);
    end loop;
    exit when page_two ->> 'next_cursor' is null;
    next_cursor := page_two -> 'next_cursor';
    perform pg_temp.report_test_assert(
      next_cursor is distinct from cursor,
      'Cursor repetido.'
    );
    cursor := next_cursor;
  end loop;
  perform pg_temp.report_test_assert(
    pg_catalog.jsonb_typeof(page_two -> 'next_cursor') = 'null',
    'Última página detalhada não retornou next_cursor JSON null: ' || page_two::text
  );
  perform pg_temp.report_test_assert(
    pg_catalog.cardinality(seen) = 8
      and inserted_id = any(seen)
      and (page_two ->> 'total')::bigint = pg_catalog.cardinality(seen),
    'Paginação não preservou os registros: ' || pg_catalog.array_to_string(seen, ',')
  );
    raise sqlstate 'P9001';
  exception when sqlstate 'P9001' then null;
  end report_export_mutation;

  begin
    perform public.get_report_export(
      'leads', '2026-11-20T03:00:00Z', '2026-11-27T03:00:00Z',
      null, null, null, 'Site', page_one -> 'next_cursor', 2
    );
    raise exception 'Cursor de outro escopo foi aceito.';
  exception when sqlstate '22023' then null;
  end;

  begin
    perform public.get_report_export(
      'leads', '2026-11-20T03:00:00Z', '2026-11-27T03:00:00Z',
      null, null, null, null, null, 1001
    );
    raise exception 'Página acima de 1000 foi aceita.';
  exception when sqlstate '22023' then null;
  end;

  begin
    perform public.get_report_export(
      'leads', '2026-11-20T03:00:00Z', '2026-11-27T03:00:00Z',
      null, null, 'status inexistente', null, null, 10
    );
    raise exception 'Status canônico inválido foi aceito no export.';
  exception when sqlstate '22023' then null;
  end;

  begin
    perform public.get_report_export(
      null, '2026-11-20T03:00:00Z', '2026-11-27T03:00:00Z',
      null, null, null, null, null, 10
    );
    raise exception 'Módulo de export nulo foi aceito.';
  exception when sqlstate '22023' then null;
  end;

  page_two := public.get_report_export(
    'opportunities', '2026-11-20T03:00:00Z', '2026-11-27T03:00:00Z',
    null, null, null, null, null, 10
  );
  perform pg_temp.report_test_assert(
    (page_two ->> 'total')::bigint = 5
      and pg_catalog.jsonb_array_length(page_two -> 'rows') = 5
      and not exists (
        select 1 from pg_catalog.jsonb_array_elements(page_two -> 'rows') row
        where pg_catalog.jsonb_typeof(row -> 'eligible') is distinct from 'number'
      ),
    'Elegível do export não usa o contrato numérico do parser.'
  );

  consolidated_cursor := null;
  loop
    consolidated_page := public.get_report_export(
      'consolidated', '2026-11-20T03:00:00Z', '2026-11-27T03:00:00Z',
      null, null, null, null, consolidated_cursor, 1
    );
    perform pg_temp.report_test_assert(
      pg_catalog.jsonb_array_length(consolidated_page -> 'rows') = 1
        and (consolidated_page -> 'rows' -> 0 ->> 'leads') is not null,
      'Export consolidado incorreto: ' || consolidated_page::text
    );
    consolidated_rows := consolidated_rows || (consolidated_page -> 'rows');
    for consolidated_key in
      select (row ->> 'bucket') || '|' || (row ->> 'niche') || '|' || (row ->> 'city') || '|' || (row ->> 'service')
      from pg_catalog.jsonb_array_elements(consolidated_page -> 'rows') row
    loop
      perform pg_temp.report_test_assert(
        consolidated_key <> all(consolidated_keys),
        'Cursor consolidado duplicou a chave ' || consolidated_key || '.'
      );
      consolidated_keys := pg_catalog.array_append(consolidated_keys, consolidated_key);
    end loop;
    exit when consolidated_page ->> 'next_cursor' is null;
    consolidated_next := consolidated_page -> 'next_cursor';
    perform pg_temp.report_test_assert(
      consolidated_next is distinct from consolidated_cursor,
      'Cursor consolidado repetido.'
    );
    consolidated_cursor := consolidated_next;
  end loop;
  perform pg_temp.report_test_assert(
    pg_catalog.jsonb_typeof(consolidated_page -> 'next_cursor') = 'null',
    'Última página consolidada não retornou next_cursor JSON null: ' || consolidated_page::text
  );
  consolidated_total := (consolidated_page ->> 'total')::bigint;
  perform pg_temp.report_test_assert(
    pg_catalog.cardinality(consolidated_keys) = consolidated_total,
    'Paginação consolidada perdeu registros: ' || pg_catalog.cardinality(consolidated_keys)::text
      || ' de ' || consolidated_total::text || '.'
  );
  perform pg_temp.report_test_assert(
    (select coalesce(sum((x ->> 'leads')::bigint), 0) from pg_catalog.jsonb_array_elements(consolidated_rows) x)
      = (result -> 'totals' ->> 'leads')::bigint
    and (select coalesce(sum((x ->> 'clients')::bigint), 0) from pg_catalog.jsonb_array_elements(consolidated_rows) x)
      = (result -> 'totals' ->> 'clients')::bigint
    and (select coalesce(sum((x ->> 'projects')::bigint), 0) from pg_catalog.jsonb_array_elements(consolidated_rows) x)
      = (result -> 'totals' ->> 'projects')::bigint
    and (select coalesce(sum((x ->> 'movements')::bigint), 0) from pg_catalog.jsonb_array_elements(consolidated_rows) x)
      = (result -> 'totals' ->> 'movements')::bigint
    and (select coalesce(sum((x ->> 'receipts_cents')::bigint), 0) from pg_catalog.jsonb_array_elements(consolidated_rows) x)
      = (result -> 'totals' ->> 'receiptsCents')::bigint
    and (select coalesce(sum((x ->> 'refunds_cents')::bigint), 0) from pg_catalog.jsonb_array_elements(consolidated_rows) x)
      = (result -> 'totals' ->> 'refundsCents')::bigint
    and (select coalesce(sum((x ->> 'paid_expenses_cents')::bigint), 0) from pg_catalog.jsonb_array_elements(consolidated_rows) x)
      = (result -> 'totals' ->> 'paidExpensesCents')::bigint
    and (select coalesce(sum((x ->> 'lead_estimated_cents')::bigint), 0) from pg_catalog.jsonb_array_elements(consolidated_rows) x)
      = (result -> 'totals' ->> 'leadEstimatedCents')::bigint
    and (select coalesce(sum((x ->> 'lead_negotiated_cents')::bigint), 0) from pg_catalog.jsonb_array_elements(consolidated_rows) x)
      = (result -> 'totals' ->> 'leadNegotiatedCents')::bigint
    and (select coalesce(sum((x ->> 'lead_contracted_cents')::bigint), 0) from pg_catalog.jsonb_array_elements(consolidated_rows) x)
      = (result -> 'totals' ->> 'leadContractedSnapshotCents')::bigint
    and (select coalesce(sum((x ->> 'contract_contracted_cents')::bigint), 0) from pg_catalog.jsonb_array_elements(consolidated_rows) x)
      = (result -> 'totals' ->> 'contractContractedCents')::bigint
    and (select coalesce(sum((x ->> 'project_contracted_cents')::bigint), 0) from pg_catalog.jsonb_array_elements(consolidated_rows) x)
      = (result -> 'totals' ->> 'projectContractedCents')::bigint,
    'Export consolidado divergiu da visão: ' || pg_catalog.jsonb_build_object(
      'export', pg_catalog.jsonb_build_object(
        'leads', (select coalesce(sum((x ->> 'leads')::bigint), 0) from pg_catalog.jsonb_array_elements(consolidated_rows) x),
        'clients', (select coalesce(sum((x ->> 'clients')::bigint), 0) from pg_catalog.jsonb_array_elements(consolidated_rows) x),
        'projects', (select coalesce(sum((x ->> 'projects')::bigint), 0) from pg_catalog.jsonb_array_elements(consolidated_rows) x),
        'movements', (select coalesce(sum((x ->> 'movements')::bigint), 0) from pg_catalog.jsonb_array_elements(consolidated_rows) x),
        'receiptsCents', (select coalesce(sum((x ->> 'receipts_cents')::bigint), 0) from pg_catalog.jsonb_array_elements(consolidated_rows) x),
        'refundsCents', (select coalesce(sum((x ->> 'refunds_cents')::bigint), 0) from pg_catalog.jsonb_array_elements(consolidated_rows) x),
        'paidExpensesCents', (select coalesce(sum((x ->> 'paid_expenses_cents')::bigint), 0) from pg_catalog.jsonb_array_elements(consolidated_rows) x),
        'leadEstimatedCents', (select coalesce(sum((x ->> 'lead_estimated_cents')::bigint), 0) from pg_catalog.jsonb_array_elements(consolidated_rows) x),
        'leadNegotiatedCents', (select coalesce(sum((x ->> 'lead_negotiated_cents')::bigint), 0) from pg_catalog.jsonb_array_elements(consolidated_rows) x),
        'leadContractedSnapshotCents', (select coalesce(sum((x ->> 'lead_contracted_cents')::bigint), 0) from pg_catalog.jsonb_array_elements(consolidated_rows) x),
        'contractContractedCents', (select coalesce(sum((x ->> 'contract_contracted_cents')::bigint), 0) from pg_catalog.jsonb_array_elements(consolidated_rows) x),
        'projectContractedCents', (select coalesce(sum((x ->> 'project_contracted_cents')::bigint), 0) from pg_catalog.jsonb_array_elements(consolidated_rows) x)
      ),
      'totals', result -> 'totals',
      'rowCount', pg_catalog.jsonb_array_length(consolidated_rows),
      'firstRow', consolidated_rows -> 0
    )::text || '.'
  );

  <<report_export_limit>>
  begin
  insert into public.leads (owner_id, name, status, needs, created_at, updated_at)
  select '00000000-0000-4000-8000-000000000001', 'Limite ' || n, 'novo', array['site'],
    '2026-11-26T21:00:00Z', '2026-11-26T21:00:00Z'
  from pg_catalog.generate_series(1, 10001) as n;
  begin
    perform public.get_report_export(
      'leads', '2026-11-20T03:00:00Z', '2026-11-27T03:00:00Z',
      null, null, null, null, null, 1000
    );
    raise exception 'Export acima de 10000 registros foi aceito.';
  exception when sqlstate '22023' then null;
  end;
    raise sqlstate 'P9001';
  exception when sqlstate 'P9001' then null;
  end report_export_limit;
end;
$$;

reset role;

do $$
declare
  expected_function record;
  report_function record;
  report_view record;
begin
  perform pg_temp.report_test_assert(
    pg_catalog.to_regprocedure('public.report_consolidated_groups(timestamp with time zone,timestamp with time zone,text,text,text)') is not null,
    'Identidade exata da agregação consolidada ausente.'
  );
  perform pg_temp.report_test_assert(
    pg_catalog.to_regprocedure('public.get_report_consolidated(timestamp with time zone,timestamp with time zone,text,text,text,text)') is not null,
    'Identidade exata da RPC consolidada ausente.'
  );
  perform pg_temp.report_test_assert(
    pg_catalog.to_regprocedure('public.get_report_export(text,timestamp with time zone,timestamp with time zone,text,text,text,text,jsonb,integer)') is not null,
    'Identidade exata da RPC de export ausente.'
  );

  for expected_function in
    select *
    from (values
      ('report_require_session', 'public.report_require_session()'),
      ('report_validate_period', 'public.report_validate_period(timestamptz,timestamptz)'),
      ('report_normalize_niche', 'public.report_normalize_niche(text)'),
      ('report_bucket', 'public.report_bucket(timestamptz,timestamptz)'),
      ('report_buckets', 'public.report_buckets(timestamptz,timestamptz)'),
      ('report_rate', 'public.report_rate(bigint,bigint)'),
      ('report_export_scope', 'public.report_export_scope(text,timestamptz,timestamptz,text,text,text,text)'),
      ('report_rate_json', 'public.report_rate_json(bigint,bigint)'),
      ('get_report_prospecting', 'public.get_report_prospecting(timestamptz,timestamptz,text,text,text,text)'),
      ('get_report_opportunities', 'public.get_report_opportunities(timestamptz,timestamptz,text,text,text,text)'),
      ('get_report_clients', 'public.get_report_clients(timestamptz,timestamptz,text,text,text,text)'),
      ('get_report_projects', 'public.get_report_projects(timestamptz,timestamptz,text,text,text,text)'),
      ('get_report_financial', 'public.get_report_financial(timestamptz,timestamptz,text,text,text,text)'),
      ('report_consolidated_groups', 'public.report_consolidated_groups(timestamptz,timestamptz,text,text,text)'),
      ('get_report_consolidated', 'public.get_report_consolidated(timestamptz,timestamptz,text,text,text,text)'),
      ('get_report_export', 'public.get_report_export(text,timestamptz,timestamptz,text,text,text,text,jsonb,integer)'),
      ('get_report_filter_options', 'public.get_report_filter_options()')
    ) as expected(function_name, function_identity)
  loop
    perform pg_temp.report_test_assert(
      (
        select count(*) from pg_catalog.pg_proc p
        join pg_catalog.pg_namespace n on n.oid = p.pronamespace
        where n.nspname = 'public' and p.proname = expected_function.function_name
      ) = 1,
      pg_catalog.format('Função %s ausente ou sobrecarregada.', expected_function.function_name)
    );
    perform pg_temp.report_test_assert(
      pg_catalog.to_regprocedure(expected_function.function_identity) is not null,
      pg_catalog.format('Identidade exata ausente: %s.', expected_function.function_identity)
    );

    select p.oid as function_oid, p.proname, p.prosecdef, p.proconfig, p.proacl, p.proowner
    into report_function
    from pg_catalog.pg_proc p
    where p.oid = pg_catalog.to_regprocedure(expected_function.function_identity);

    perform pg_temp.report_test_assert(
      report_function.prosecdef = false,
      pg_catalog.format('Função %s marcada security definer.', expected_function.function_name)
    );
    perform pg_temp.report_test_assert(
      exists (
        select 1 from pg_catalog.unnest(report_function.proconfig) as cfg(value)
        where cfg.value in ('search_path=', 'search_path=""')
      ),
      pg_catalog.format('Função %s sem search_path vazio.', expected_function.function_name)
    );
    perform pg_temp.report_test_assert(
      report_function.proacl is not null,
      pg_catalog.format('Função %s sem ACL explícito.', expected_function.function_name)
    );
    perform pg_temp.report_test_assert(
      not exists (
        select 1 from pg_catalog.aclexplode(report_function.proacl) a
        where a.grantee = 0 and a.privilege_type = 'EXECUTE'
      ),
      pg_catalog.format('Função %s concedida a PUBLIC.', expected_function.function_name)
    );
    perform pg_temp.report_test_assert(
      not exists (
        select 1 from pg_catalog.aclexplode(report_function.proacl) a
        where a.grantee = pg_catalog.to_regrole('anon') and a.privilege_type = 'EXECUTE'
      ),
      pg_catalog.format('Função %s executável por anon.', expected_function.function_name)
    );
    perform pg_temp.report_test_assert(
      not exists (
        select 1 from pg_catalog.aclexplode(report_function.proacl) a
        where a.grantee = pg_catalog.to_regrole('service_role') and a.privilege_type = 'EXECUTE'
      ),
      pg_catalog.format('Função %s executável por service_role.', expected_function.function_name)
    );
    perform pg_temp.report_test_assert(
      exists (
        select 1 from pg_catalog.aclexplode(report_function.proacl) a
        where a.grantee = pg_catalog.to_regrole('authenticated') and a.privilege_type = 'EXECUTE'
      ),
      pg_catalog.format('Função %s não executável por authenticated.', expected_function.function_name)
    );
    perform pg_temp.report_test_assert(
      not exists (
        select 1 from pg_catalog.aclexplode(report_function.proacl) a
        where a.privilege_type = 'EXECUTE'
          and a.grantee not in (report_function.proowner, pg_catalog.to_regrole('authenticated'))
      ),
      pg_catalog.format('Função %s retém EXECUTE para role fora da allowlist.', expected_function.function_name)
    );
  end loop;

  select c.oid as view_oid, c.relkind, c.reloptions, c.relacl, c.relowner
  into report_view
  from pg_catalog.pg_class c
  join pg_catalog.pg_namespace n on n.oid = c.relnamespace
  where n.nspname = 'public' and c.relname = 'report_export_detail';

  perform pg_temp.report_test_assert(
    report_view.view_oid is not null and report_view.relkind = 'v',
    'View report_export_detail ausente ou não é view.'
  );
  perform pg_temp.report_test_assert(
    exists (
      select 1 from pg_catalog.unnest(report_view.reloptions) as option(value)
      where option.value = 'security_invoker=true'
    ),
    'View report_export_detail sem security_invoker=true.'
  );
  perform pg_temp.report_test_assert(
    report_view.relacl is not null,
    'View report_export_detail sem ACL explícito.'
  );
  perform pg_temp.report_test_assert(
    not exists (
      select 1 from pg_catalog.aclexplode(report_view.relacl) a
      where a.grantee = 0 and a.privilege_type = 'SELECT'
    ),
    'View report_export_detail concedida a PUBLIC.'
  );
  perform pg_temp.report_test_assert(
    not exists (
      select 1 from pg_catalog.aclexplode(report_view.relacl) a
      where a.grantee in (pg_catalog.to_regrole('anon'), pg_catalog.to_regrole('service_role'))
        and a.privilege_type = 'SELECT'
    ),
    'View report_export_detail concedida a anon ou service_role.'
  );
  perform pg_temp.report_test_assert(
    exists (
      select 1 from pg_catalog.aclexplode(report_view.relacl) a
      where a.grantee = pg_catalog.to_regrole('authenticated') and a.privilege_type = 'SELECT'
    ),
    'View report_export_detail não concedida a authenticated.'
  );
  perform pg_temp.report_test_assert(
    not exists (
      select 1 from pg_catalog.aclexplode(report_view.relacl) a
      where a.privilege_type = 'SELECT'
        and a.grantee not in (report_view.relowner, pg_catalog.to_regrole('authenticated'))
    ),
    'View report_export_detail retém SELECT para role fora da allowlist.'
  );
end;
$$;

select pg_temp.report_test_seed_owners();
set local role authenticated;
select pg_catalog.set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000001', true);

do $$
declare
  result jsonb;
  function_name text;
begin
  result := public.get_report_filter_options();
  perform pg_temp.report_test_assert(
    (result -> 'cities') ? 'São Paulo'
      and (result -> 'cities') ? 'Campinas'
      and (result -> 'cities') ? 'Santos'
      and (result -> 'services') ? 'Site'
      and (result -> 'services') ? 'Consultoria'
      and (result -> 'services') ? 'Cardápio',
    'Opções de filtro não usam dados reais: ' || result::text
  );
  perform pg_temp.report_test_assert(
    (result ->> 'citiesTotal')::int >= 3
      and (result ->> 'servicesTotal')::int >= 3
      and not (result ->> 'citiesTruncated')::boolean
      and not (result ->> 'servicesTruncated')::boolean,
    'Totais ou flags de truncagem incorretos nas opções: ' || result::text
  );

  <<report_filter_options_limit>>
  begin
  insert into public.leads (owner_id, name, city, status, offered_service, needs, created_at, updated_at)
  select '00000000-0000-4000-8000-000000000001', 'Opção ' || n,
    'Cidade ' || pg_catalog.lpad(n::text, 3, '0'), 'novo',
    'Serviço ' || pg_catalog.lpad(n::text, 3, '0'), array['site'],
    '2026-11-26T21:00:00Z', '2026-11-26T21:00:00Z'
  from generate_series(1, 201) as n;
  result := public.get_report_filter_options();
  perform pg_temp.report_test_assert(
    pg_catalog.jsonb_array_length(result -> 'cities') = 200
      and pg_catalog.jsonb_array_length(result -> 'services') = 200
      and (result ->> 'citiesTotal')::int > 200
      and (result ->> 'servicesTotal')::int > 200
      and (result ->> 'citiesTruncated')::boolean
      and (result ->> 'servicesTruncated')::boolean
      and result -> 'cities' = (
        select jsonb_agg(value order by value) from jsonb_array_elements_text(result -> 'cities') value
      )
      and result -> 'services' = (
        select jsonb_agg(value order by value) from jsonb_array_elements_text(result -> 'services') value
      ),
    'Limite, ordenação, total ou truncagem das opções incorretos: ' || result::text
  );
    raise sqlstate 'P9001';
  exception when sqlstate 'P9001' then null;
  end report_filter_options_limit;

  for function_name in select unnest(array[
    'get_report_prospecting', 'get_report_opportunities', 'get_report_clients',
    'get_report_projects', 'get_report_financial', 'get_report_consolidated'
  ]) loop
    begin
      execute format(
        'select public.%I(%L::timestamptz, %L::timestamptz, %L::text, null, null, null)',
        function_name, '2026-11-20T03:00:00Z', '2026-11-27T03:00:00Z', 'nicho inexistente'
      );
      raise exception 'RPC % aceitou nicho inválido.', function_name;
    exception when sqlstate '22023' then null;
    end;
    execute format(
      'select public.%I(%L::timestamptz, %L::timestamptz, %L::text, null, null, null)',
      function_name, '2026-11-20T03:00:00Z', '2026-11-27T03:00:00Z', '   '
    ) into result;
    perform pg_temp.report_test_assert(
      result is not null,
      pg_catalog.format('RPC %s rejeitou nicho vazio.', function_name)
    );
  end loop;

  begin
    perform public.get_report_export(
      'leads', '2026-11-20T03:00:00Z'::timestamptz, '2026-11-27T03:00:00Z'::timestamptz,
      'nicho inexistente', null, null, null, null, 1000
    );
    raise exception 'Export aceitou nicho inválido.';
  exception when sqlstate '22023' then null;
  end;
  result := public.get_report_export(
    'leads', '2026-11-20T03:00:00Z'::timestamptz, '2026-11-27T03:00:00Z'::timestamptz,
    '   ', null, null, null, null, 1000
  );
  perform pg_temp.report_test_assert(
    result is not null,
    'Export rejeitou nicho vazio.'
  );
end;
$$;

reset role;

do $$
begin
  perform pg_temp.report_test_assert(
    pg_catalog.to_regprocedure('public.get_report_filter_options()') is not null,
    'Identidade exata da RPC de opções ausente.'
  );
end;
$$;

select pg_temp.report_test_seed_owners();
set local role authenticated;
select pg_catalog.set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000002', true);

do $$
begin
  perform pg_temp.report_test_assert(
    (select count(*) from public.report_client_dimensions) = 0
      and (select count(*) from public.report_project_dimensions) = 0
      and (select count(*) from public.report_financial_entries) = 0
      and (select count(*) from public.report_consolidated_facts) = 0
      and (select count(*) from public.report_export_detail) = 0,
    'Uma view de relatório vazou dados entre owners.'
  );
  perform pg_temp.report_test_assert(
    (public.get_report_filter_options() -> 'cities') = '[]'::jsonb
      and (public.get_report_filter_options() -> 'services') = '[]'::jsonb
      and (public.get_report_filter_options() ->> 'citiesTotal')::int = 0
      and (public.get_report_filter_options() ->> 'servicesTotal')::int = 0
      and not (public.get_report_filter_options() ->> 'citiesTruncated')::boolean
      and not (public.get_report_filter_options() ->> 'servicesTruncated')::boolean,
    'Opções de filtro vazaram dados entre owners.'
  );
end;
$$;

do $$
declare
  owner_two_lead uuid;
  owner_two_eligible uuid;
  conversion jsonb;
  owner_two_client uuid;
  owner_two_contract uuid;
  owner_two_project uuid;
  owner_two_receipt uuid;
  owner_two_expense uuid;
  owner_two_ids uuid[];
  expected_ids uuid[];
  module_name text;
  export_page jsonb;
  consolidated_page jsonb;
begin
  insert into public.leads (owner_id, name, niche, city, state, status, offered_service,
    estimated_value, negotiated_value, contracted_value, needs, priority,
    has_instagram, has_website, created_at, updated_at)
  values ('00000000-0000-4000-8000-000000000002', 'Lead convertido sintético owner 2',
    'clinica_estetica', 'Campinas', 'SP', 'novo', 'Consultoria isolamento owner 2',
    250, 250, 0, array['site'], 'media', 'yes', 'no',
    '2026-11-21T12:00:00Z', '2026-11-21T12:00:00Z')
  returning id into owner_two_lead;

  insert into public.leads (owner_id, name, niche, city, state, status, offered_service,
    estimated_value, negotiated_value, contracted_value, needs, priority,
    has_instagram, has_website, created_at, updated_at)
  values ('00000000-0000-4000-8000-000000000002', 'Lead elegível sintético owner 2',
    'clinica_estetica', 'Campinas', 'SP', 'novo', 'Consultoria isolamento owner 2',
    100, 100, 0, array['site'], 'baixa', 'yes', 'no',
    '2026-11-22T12:00:00Z', '2026-11-22T12:00:00Z')
  returning id into owner_two_eligible;

  conversion := public.convert_lead_to_client(
    owner_two_lead, 'Consultoria isolamento owner 2', 250.00, date '2026-11-23',
    'pix', null, null, 'Projeto sintético owner 2', date '2026-11-23', date '2026-12-01'
  );
  owner_two_client := (conversion ->> 'client_id')::uuid;
  owner_two_contract := (conversion ->> 'contract_id')::uuid;
  owner_two_project := (conversion ->> 'project_id')::uuid;
  perform pg_temp.report_test_freeze_owner('00000000-0000-4000-8000-000000000002', '2026-11-25T15:00:00Z');

  owner_two_receipt := (public.record_payment(pg_catalog.jsonb_build_object(
    'contract_id', owner_two_contract, 'type', 'receipt', 'amount', '50.00',
    'received_at', '2026-11-26T15:00:00Z', 'payment_method', 'pix',
    'idempotency_key', '00000000-0000-4000-8000-000000000911'
  )) ->> 'id')::uuid;

  owner_two_expense := (public.create_expense(pg_catalog.jsonb_build_object(
    'description', 'Despesa paga sintética owner 2', 'amount', '20.00',
    'expense_date', '2026-11-26', 'due_date', '2026-11-26',
    'contract_id', owner_two_contract, 'project_id', owner_two_project
  )) ->> 'id')::uuid;
  perform public.pay_expense(owner_two_expense, pg_catalog.jsonb_build_object(
    'paid_at', '2026-11-26T16:00:00Z', 'payment_method', 'pix'
  ));

  owner_two_ids := array[owner_two_lead, owner_two_eligible, owner_two_client,
    owner_two_contract, owner_two_project, owner_two_receipt, owner_two_expense];

  perform pg_temp.report_test_assert(
    (select count(*) from public.report_export_detail) = 7
      and not exists (
        select 1 from public.report_export_detail where id <> all(owner_two_ids)
      ),
    'report_export_detail não isolou integralmente o owner 2.'
  );
  perform pg_temp.report_test_assert(
    (public.get_report_filter_options() -> 'services') ? 'Consultoria isolamento owner 2',
    'Opções do owner 2 não incluem seu serviço sintético.'
  );

  foreach module_name in array array['leads', 'opportunities', 'clients', 'projects', 'receipts', 'expenses'] loop
    expected_ids := case module_name
      when 'leads' then array[owner_two_lead, owner_two_eligible]
      when 'opportunities' then array[owner_two_eligible]
      when 'clients' then array[owner_two_client]
      when 'projects' then array[owner_two_project]
      when 'receipts' then array[owner_two_receipt]
      when 'expenses' then array[owner_two_expense]
    end;
    export_page := public.get_report_export(
      module_name, '2026-11-20T03:00:00Z', '2026-11-27T03:00:00Z',
      null, null, null, null, null, 1000
    );
    perform pg_temp.report_test_assert(
      pg_catalog.jsonb_typeof(export_page -> 'next_cursor') = 'null'
        and (export_page ->> 'total')::int = pg_catalog.cardinality(expected_ids)
        and pg_catalog.cardinality(expected_ids) = pg_catalog.jsonb_array_length(export_page -> 'rows'),
      pg_catalog.format('Export do owner 2 incompleto em %s: %s', module_name, export_page)
    );
    perform pg_temp.report_test_assert(
      not exists (
        select 1 from pg_catalog.jsonb_array_elements(export_page -> 'rows') row
        where (row ->> 'id')::uuid <> all(expected_ids)
      ),
      pg_catalog.format('Export do owner 2 vazou outro registro em %s: %s', module_name, export_page)
    );
    perform pg_temp.report_test_assert(
      expected_ids <@ (
        select pg_catalog.array_agg((row ->> 'id')::uuid)
        from pg_catalog.jsonb_array_elements(export_page -> 'rows') row
      ),
      pg_catalog.format('Export do owner 2 omitiu seus registros em %s.', module_name)
    );
  end loop;

  consolidated_page := public.get_report_export(
    'consolidated', '2026-11-20T03:00:00Z', '2026-11-27T03:00:00Z',
    null, null, null, null, null, 1000
  );
  perform pg_temp.report_test_assert(
    pg_catalog.jsonb_typeof(consolidated_page -> 'next_cursor') = 'null'
      and (consolidated_page ->> 'total')::int = 5
      and pg_catalog.jsonb_array_length(consolidated_page -> 'rows') = 5
      and not exists (
        select 1 from pg_catalog.jsonb_array_elements(consolidated_page -> 'rows') row
        where row ->> 'niche' is distinct from 'clinica_estetica'
          or row ->> 'city' is distinct from 'Campinas'
          or row ->> 'service' is distinct from 'Consultoria isolamento owner 2'
      )
      and (
        select pg_catalog.jsonb_agg(
          pg_catalog.jsonb_build_object(
            'bucket', row ->> 'bucket',
            'leads', (row ->> 'leads')::int,
            'clients', (row ->> 'clients')::int,
            'projects', (row ->> 'projects')::int,
            'movements', (row ->> 'movements')::int
          ) order by row ->> 'bucket'
        )
        from pg_catalog.jsonb_array_elements(consolidated_page -> 'rows') row
      ) = pg_catalog.jsonb_build_array(
        pg_catalog.jsonb_build_object(
          'bucket', '2026-11-21T00:00:00', 'leads', 1, 'clients', 0, 'projects', 0, 'movements', 0
        ),
        pg_catalog.jsonb_build_object(
          'bucket', '2026-11-22T00:00:00', 'leads', 1, 'clients', 0, 'projects', 0, 'movements', 0
        ),
        pg_catalog.jsonb_build_object(
          'bucket', '2026-11-23T00:00:00', 'leads', 0, 'clients', 0, 'projects', 0, 'movements', 0
        ),
        pg_catalog.jsonb_build_object(
          'bucket', '2026-11-25T00:00:00', 'leads', 0, 'clients', 1, 'projects', 1, 'movements', 0
        ),
        pg_catalog.jsonb_build_object(
          'bucket', '2026-11-26T00:00:00', 'leads', 0, 'clients', 0, 'projects', 0, 'movements', 2
        )
      ),
    'Consolidado do owner 2 incorreto ou contaminado: ' || consolidated_page::text
  );

  -- A lista de IDs permanece na mesma transação variável; alternar o claim comprova a direção
  -- inversa sem tentar ler dados do owner 2 através de RLS.
  perform pg_catalog.set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000001', true);

  foreach module_name in array array['leads', 'opportunities', 'clients', 'projects', 'receipts', 'expenses'] loop
    export_page := public.get_report_export(
      module_name, '2026-11-20T03:00:00Z', '2026-11-27T03:00:00Z',
      null, null, null, null, null, 1000
    );
    perform pg_temp.report_test_assert(
      (export_page ->> 'total')::int > 0,
      pg_catalog.format('Fixture do owner 1 ausente na prova bidirecional de %s.', module_name)
    );
    perform pg_temp.report_test_assert(
      not exists (
        select 1 from pg_catalog.jsonb_array_elements(export_page -> 'rows') row
        where (row ->> 'id')::uuid = any(owner_two_ids)
      ),
      pg_catalog.format('Export do owner 1 vazou registro do owner 2 em %s.', module_name)
    );
  end loop;

  export_page := public.get_report_export(
    'consolidated', '2026-11-20T03:00:00Z', '2026-11-27T03:00:00Z',
    null, null, null, null, null, 1000
  );
  perform pg_temp.report_test_assert(
    not exists (
      select 1 from pg_catalog.jsonb_array_elements(export_page -> 'rows') row
      where row ->> 'niche' = 'clinica_estetica'
        and row ->> 'city' = 'Campinas'
        and row ->> 'service' = 'Consultoria isolamento owner 2'
    ),
    'Consolidado do owner 1 vazou dimensões do owner 2.'
  );
  perform pg_temp.report_test_assert(
    not ((public.get_report_filter_options() -> 'services') ? 'Consultoria isolamento owner 2')
      and not exists (
        select 1 from public.report_export_detail where id = any(owner_two_ids)
      ),
    'View ou opções do owner 1 vazaram dados do owner 2.'
  );
end;
$$;

reset role;

rollback;
