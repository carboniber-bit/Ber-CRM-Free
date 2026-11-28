-- supabase/tests/etapa3_finance.sql
begin;

do $$
begin
  insert into auth.users (
    id, instance_id, aud, role, email, encrypted_password, email_confirmed_at,
    raw_app_meta_data, raw_user_meta_data, created_at, updated_at
  ) values
    (
      '00000000-0000-4000-8000-000000000001',
      '00000000-0000-0000-0000-000000000000',
      'authenticated', 'authenticated', 'finance-owner@example.test', '', now(),
      '{"provider":"email","providers":["email"]}'::jsonb,
      '{"full_name":"Financeiro Owner"}'::jsonb, now(), now()
    ),
    (
      '00000000-0000-4000-8000-000000000002',
      '00000000-0000-0000-0000-000000000000',
      'authenticated', 'authenticated', 'finance-other@example.test', '', now(),
      '{"provider":"email","providers":["email"]}'::jsonb,
      '{"full_name":"Financeiro Other"}'::jsonb, now(), now()
    )
  on conflict (id) do nothing;
end
$$;

do $$
declare
  v_owner uuid;
  v_today date := (now() at time zone 'America/Sao_Paulo')::date;
  v_client jsonb;
  v_contract jsonb;
  v_contract_id uuid;
  v_repeat jsonb;
  v_project_contract_id uuid;
  v_empty_contract_id uuid;
  v_empty_installments jsonb;
  v_original_installment_id uuid;
  v_invalid_amount text;
  v_sum numeric;
  v_last_amount numeric;
  v_state text;
begin
  select id into v_owner from auth.users where id = '00000000-0000-4000-8000-000000000001';
  if v_owner is null then raise exception 'Fixture sintética do proprietário financeiro não foi criada.'; end if;
  perform set_config('request.jwt.claim.sub', v_owner::text, true);
  set local role authenticated;

  v_client := public.create_client(jsonb_build_object(
    'creation_key', gen_random_uuid(),
    'name', 'Cliente financeiro',
    'service', 'Site',
    'total_value', '1000.00',
    'contracted_at', v_today
  ));

  v_contract := public.create_contract(jsonb_build_object(
    'creation_key', gen_random_uuid(),
    'client_id', (v_client ->> 'client')::jsonb ->> 'id',
    'service', 'Consultoria',
    'total_value', '1000.00',
    'contracted_at', v_today,
    'due_date', v_today + 30,
    'payment_method', 'pix',
    'payment_terms', 'À vista',
    'notes', null
  ));
  v_contract_id := (v_contract ->> 'id')::uuid;

  if not has_table_privilege('authenticated', 'public.contracts', 'SELECT')
    or has_table_privilege('authenticated', 'public.contracts', 'UPDATE')
    or has_table_privilege('authenticated', 'public.contracts', 'INSERT')
    or has_table_privilege('authenticated', 'public.contracts', 'DELETE') then
    raise exception 'Privilégios de contracts não estão restritos a SELECT.';
  end if;
  begin
    update public.contracts
      set total_value = 1.00
      where id = v_contract_id and owner_id = v_owner;
    raise exception 'UPDATE direto em contracts.total_value foi aceito.';
  exception when others then
    get stacked diagnostics v_state = returned_sqlstate;
    if v_state <> '42501' then raise; end if;
  end;
  select total_value into v_sum from public.contracts where id = v_contract_id;
  if v_sum <> 1000.00 then raise exception 'UPDATE negado alterou o total do contrato.'; end if;

  v_repeat := public.create_contract(jsonb_build_object(
    'creation_key', v_contract ->> 'creation_key',
    'client_id', (v_client ->> 'client')::jsonb ->> 'id',
    'service', 'Outro serviço',
    'total_value', '9999.00',
    'contracted_at', v_today - 1
  ));
  if (v_contract ->> 'id') is distinct from (v_repeat ->> 'id') then
    raise exception 'create_contract repetido alterou o contrato.';
  end if;

  perform public.replace_contract_installments(v_contract_id, jsonb_build_array(
    jsonb_build_object('amount', '600.00', 'due_date', v_today + 7, 'notes', null),
    jsonb_build_object('amount', '400.00', 'due_date', v_today + 30, 'notes', null)
  ));
  select sum(amount) into v_sum
    from public.contract_installments
    where contract_id = v_contract_id;
  if v_sum <> 1000.00 then raise exception 'Soma das parcelas difere do contrato.'; end if;

  perform public.adjust_contract(v_contract_id, 900.00);
  select amount into v_last_amount
    from public.contract_installments
    where contract_id = v_contract_id
    order by position desc
    limit 1;
  if v_last_amount <> 300.00 then raise exception 'Ajuste não reduziu a última parcela corretamente.'; end if;

  v_project_contract_id := (public.create_contract(jsonb_build_object(
    'creation_key', gen_random_uuid(),
    'client_id', (v_client ->> 'client')::jsonb ->> 'id',
    'service', 'Projeto reservado',
    'total_value', '1000.00',
    'contracted_at', v_today,
    'due_date', v_today + 30
  )) ->> 'id')::uuid;
  perform public.create_project(jsonb_build_object(
    'client_id', (v_client ->> 'client')::jsonb ->> 'id',
    'contract_id', v_project_contract_id,
    'name', 'Projeto com valor alocado',
    'service', 'Site',
    'contracted_value', '800.00',
    'description', null,
    'start_date', v_today,
    'due_date', v_today + 7,
    'responsible_name', null,
    'priority', 'medium'
  ));

  begin
    perform public.adjust_contract(v_project_contract_id, 700.00);
    raise exception 'Total abaixo dos projetos foi aceito.';
  exception when others then
    get stacked diagnostics v_state = returned_sqlstate;
    if v_state <> '23514'
      or sqlerrm not like 'PROJECT_ALLOCATION_EXCEEDS_CONTRACT:%' then
      raise;
    end if;
  end;

  v_empty_contract_id := (public.create_contract(jsonb_build_object(
    'creation_key', gen_random_uuid(),
    'client_id', (v_client ->> 'client')::jsonb ->> 'id',
    'service', 'Contrato sem parcelas',
    'total_value', '250.00',
    'contracted_at', v_today,
    'due_date', v_today + 45
  )) ->> 'id')::uuid;
  perform public.replace_contract_installments(v_empty_contract_id, jsonb_build_array(
    jsonb_build_object('amount', '250.00', 'due_date', v_today + 45, 'notes', null)
  ));
  select id into v_original_installment_id
    from public.contract_installments
    where contract_id = v_empty_contract_id and owner_id = v_owner;
  if v_original_installment_id is null then
    raise exception 'Parcela original de 250.00 não foi criada.';
  end if;

  begin
    perform public.replace_contract_installments(v_empty_contract_id, null::jsonb);
    raise exception 'Parcelas NULL foram aceitas.';
  exception when others then
    if sqlerrm = 'Parcelas NULL foram aceitas.' then raise; end if;
    get stacked diagnostics v_state = returned_sqlstate;
    if v_state <> '22023'
      or sqlerrm <> 'Parcelas devem ser uma lista.' then
      raise;
    end if;
  end;
  if not exists (
    select 1 from public.contract_installments
    where id = v_original_installment_id
      and contract_id = v_empty_contract_id and owner_id = v_owner and amount = 250.00
  ) or (
    select count(*) from public.contract_installments
    where contract_id = v_empty_contract_id and owner_id = v_owner
  ) <> 1 then
    raise exception 'Parcelas NULL alteraram a parcela preexistente de 250.00.';
  end if;

  v_empty_installments := public.replace_contract_installments(v_empty_contract_id, '[]'::jsonb);
  if jsonb_array_length(v_empty_installments) <> 0
    or exists (
      select 1 from public.contract_installments
      where contract_id = v_empty_contract_id and owner_id = v_owner
    ) then
    raise exception 'Array vazio não removeu todas as parcelas.';
  end if;

  perform public.replace_contract_installments(v_empty_contract_id, jsonb_build_array(
    jsonb_build_object('amount', '250.00', 'due_date', v_today + 45, 'notes', null)
  ));
  select id into v_original_installment_id
    from public.contract_installments
    where contract_id = v_empty_contract_id and owner_id = v_owner;
  if v_original_installment_id is null then
    raise exception 'Parcela original de 250.00 não foi recriada.';
  end if;

  begin
    perform public.replace_contract_installments(v_empty_contract_id, jsonb_build_array(
      jsonb_build_object('amount', '250.00', 'due_date', v_today + 45, 'notes', null),
      jsonb_build_object('amount', 'abc', 'due_date', v_today + 45, 'notes', null)
    ));
    raise exception 'Lista com parcela válida seguida de inválida foi aceita.';
  exception when others then
    if sqlerrm = 'Lista com parcela válida seguida de inválida foi aceita.' then raise; end if;
    get stacked diagnostics v_state = returned_sqlstate;
    if v_state <> '22023'
      or sqlerrm <> 'Cada parcela exige valor positivo com duas casas e vencimento.' then
      raise;
    end if;
  end;
  if not exists (
    select 1 from public.contract_installments
    where id = v_original_installment_id
      and contract_id = v_empty_contract_id and owner_id = v_owner and amount = 250.00
  ) or (
    select count(*) from public.contract_installments
    where contract_id = v_empty_contract_id and owner_id = v_owner
  ) <> 1 then
    raise exception 'Lista parcialmente inválida alterou a parcela original de 250.00.';
  end if;

  foreach v_invalid_amount in array array[
    'abc', '1e3', 'NaN', 'Infinity', '1.234', '1000000000000.00'
  ] loop
    begin
      perform public.replace_contract_installments(v_empty_contract_id, jsonb_build_array(
        jsonb_build_object('amount', '250.00', 'due_date', v_today + 45, 'notes', null),
        jsonb_build_object('amount', v_invalid_amount, 'due_date', v_today + 45, 'notes', null)
      ));
      raise exception 'Parcela com amount textual inválido foi aceita: %.', v_invalid_amount;
    exception when others then
      if sqlerrm like 'Parcela com amount textual inválido foi aceita:%' then raise; end if;
      get stacked diagnostics v_state = returned_sqlstate;
      if v_state <> '22023'
        or sqlerrm <> 'Cada parcela exige valor positivo com duas casas e vencimento.' then
        raise;
      end if;
    end;
  end loop;
  if not exists (
    select 1 from public.contract_installments
    where id = v_original_installment_id
      and contract_id = v_empty_contract_id and owner_id = v_owner and amount = 250.00
  ) or (
    select count(*) from public.contract_installments
    where contract_id = v_empty_contract_id and owner_id = v_owner
  ) <> 1 then
    raise exception 'Uma parcela inválida alterou a parcela original de 250.00.';
  end if;

  perform public.cancel_contract(v_empty_contract_id);
  select total_value into v_sum from public.contracts where id = v_empty_contract_id;
  if v_sum <> 250.00 then
    raise exception 'Cancelamento alterou o total do contrato.';
  end if;

  begin
    perform public.replace_contract_installments(v_empty_contract_id, '[]'::jsonb);
    raise exception 'Parcelas de contrato cancelado foram alteradas.';
  exception when others then
    if sqlerrm = 'Parcelas de contrato cancelado foram alteradas.' then raise; end if;
    get stacked diagnostics v_state = returned_sqlstate;
    if v_state <> '23514'
      or sqlerrm <> 'Contrato cancelado não pode ter parcelas alteradas.' then
      raise;
    end if;
  end;

  begin
    perform public.adjust_contract(v_empty_contract_id, 200.00);
    raise exception 'Total de contrato cancelado foi ajustado.';
  exception when others then
    if sqlerrm = 'Total de contrato cancelado foi ajustado.' then raise; end if;
    get stacked diagnostics v_state = returned_sqlstate;
    if v_state <> '23514'
      or sqlerrm <> 'Contrato cancelado não pode ter o valor ajustado.' then
      raise;
    end if;
  end;

  select total_value into v_sum from public.contracts where id = v_empty_contract_id;
  if v_sum <> 250.00
    or not exists (
      select 1 from public.contract_installments
      where id = v_original_installment_id
        and contract_id = v_empty_contract_id and owner_id = v_owner and amount = 250.00
    )
    or (
      select count(*) from public.contract_installments
      where contract_id = v_empty_contract_id and owner_id = v_owner
    ) <> 1 then
    raise exception 'Mutações negadas alteraram o total ou a parcela do contrato cancelado.';
  end if;

  reset role;
  raise notice 'Contrato SQL de contratos, parcelas e validação textual aprovado.';
end
$$;

do $$
declare
  v_owner uuid;
  v_today date := (now() at time zone 'America/Sao_Paulo')::date;
  v_client jsonb;
  v_payment_client jsonb;
  v_updated jsonb;
  v_client_id uuid;
  v_contract_id uuid;
  v_payment_client_id uuid;
  v_payment_contract_id uuid;
  v_project_id uuid;
  v_payload jsonb;
  v_invalid_total text;
  v_state text;
  v_cancelled_client jsonb;
  v_cancelled_contract jsonb;
begin
  select id into v_owner from auth.users where id = '00000000-0000-4000-8000-000000000001';
  if v_owner is null then raise exception 'Fixture sintética do proprietário financeiro não foi criada.'; end if;
  perform set_config('request.jwt.claim.sub', v_owner::text, true);
  set local role authenticated;

  v_client := public.create_client(jsonb_build_object(
    'creation_key', gen_random_uuid(), 'name', 'Cliente editável',
    'service', 'Site', 'total_value', '1000.00', 'contracted_at', v_today
  ));
  v_client_id := ((v_client ->> 'client')::jsonb ->> 'id')::uuid;
  v_contract_id := ((v_client ->> 'contract')::jsonb ->> 'id')::uuid;

  -- Sem parcelas nem pagamentos, cliente e contrato inicial mudam atomicamente.
  v_payload := jsonb_build_object(
    'contract_id', v_contract_id, 'name', 'Cliente editável',
    'service', 'Consultoria', 'total_value', '1250.50',
    'contracted_at', v_today, 'due_date', v_today + 30
  );
  v_updated := public.update_client(v_client_id, v_payload);
  if (v_updated ->> 'client')::jsonb ->> 'name' <> 'Cliente editável'
    or ((v_updated ->> 'contract')::jsonb ->> 'total_value')::numeric <> 1250.50
    or (v_updated ->> 'contract')::jsonb ->> 'service' <> 'Consultoria' then
    raise exception 'update_client não alterou cliente e contrato antes das dependências.';
  end if;

  v_payload := jsonb_build_object(
    'client_id', v_client_id, 'contract_id', v_contract_id,
    'name', 'Projeto alocado', 'service', 'Site', 'contracted_value', '800.00',
    'description', null, 'start_date', v_today, 'due_date', v_today + 7,
    'responsible_name', null, 'priority', 'medium'
  );
  v_project_id := (public.create_project(v_payload) ->> 'id')::uuid;

  -- Projeto ativo não bloqueia um total válido que ainda cobre a alocação.
  v_updated := public.update_client(v_client_id, jsonb_build_object(
    'contract_id', v_contract_id, 'name', 'Cliente com projeto ativo',
    'service', 'Consultoria', 'total_value', '1000.00', 'contracted_at', v_today
  ));
  if (v_updated ->> 'client')::jsonb ->> 'name' <> 'Cliente com projeto ativo'
    or ((v_updated ->> 'contract')::jsonb ->> 'total_value')::numeric <> 1000.00 then
    raise exception 'update_client bloqueou um total válido com projeto ativo.';
  end if;

  begin
    perform public.update_client(v_client_id, jsonb_build_object(
      'contract_id', v_contract_id, 'name', 'Nome que não deve persistir',
      'service', 'Consultoria', 'total_value', '700.00', 'contracted_at', v_today
    ));
    raise exception 'update_client aceitou total abaixo dos projetos não cancelados.';
  exception when others then
    if sqlerrm = 'update_client aceitou total abaixo dos projetos não cancelados.' then raise; end if;
    get stacked diagnostics v_state = returned_sqlstate;
    if v_state <> '23514'
      or sqlerrm not like 'PROJECT_ALLOCATION_EXCEEDS_CONTRACT:%' then
      raise;
    end if;
  end;
  if (select name from public.clients where id = v_client_id) <> 'Cliente com projeto ativo'
    or (select total_value from public.contracts where id = v_contract_id) <> 1000.00 then
    raise exception 'A falha de alocação não reverteu cliente e contrato.';
  end if;

  -- Projeto cancelado não consome capacidade e não impede reduzir o total.
  perform public.set_project_status(v_project_id, 'cancelled');
  v_updated := public.update_client(v_client_id, jsonb_build_object(
    'contract_id', v_contract_id, 'name', 'Cliente sem projeto ativo',
    'service', 'Consultoria', 'total_value', '100.00', 'contracted_at', v_today
  ));
  if ((v_updated ->> 'contract')::jsonb ->> 'total_value')::numeric <> 100.00 then
    raise exception 'Projeto cancelado continuou bloqueando a redução do total.';
  end if;

  perform public.replace_contract_installments(v_contract_id, jsonb_build_array(
    jsonb_build_object('amount', '100.00', 'due_date', v_today + 30, 'notes', null)
  ));
  begin
    perform public.update_client(v_client_id, jsonb_build_object(
      'contract_id', v_contract_id, 'name', 'Nome com parcela que não deve persistir',
      'service', 'Consultoria', 'total_value', '90.00', 'contracted_at', v_today
    ));
    raise exception 'update_client alterou o total após a primeira parcela.';
  exception when others then
    if sqlerrm = 'update_client alterou o total após a primeira parcela.' then raise; end if;
    get stacked diagnostics v_state = returned_sqlstate;
    if v_state <> '23514' or sqlerrm not like 'CONTRACT_ADJUST_REQUIRED:%' then raise; end if;
  end;
  if (select name from public.clients where id = v_client_id) <> 'Cliente sem projeto ativo' then
    raise exception 'A falha por parcela não reverteu a edição do cliente.';
  end if;
  v_updated := public.update_client(v_client_id, jsonb_build_object(
    'contract_id', v_contract_id, 'name', 'Cliente com parcela',
    'service', 'Consultoria', 'total_value', '100.00', 'contracted_at', v_today
  ));
  if (v_updated ->> 'client')::jsonb ->> 'name' <> 'Cliente com parcela' then
    raise exception 'Total inalterado não permitiu editar cliente com parcela.';
  end if;

  v_payment_client := public.create_client(jsonb_build_object(
    'creation_key', gen_random_uuid(), 'name', 'Cliente com pagamento',
    'service', 'Site', 'total_value', '300.00', 'contracted_at', v_today
  ));
  v_payment_client_id := ((v_payment_client ->> 'client')::jsonb ->> 'id')::uuid;
  v_payment_contract_id := ((v_payment_client ->> 'contract')::jsonb ->> 'id')::uuid;
  reset role;
  insert into public.financial_payments (
    owner_id, contract_id, idempotency_key, type, amount, received_at
  ) values (
    v_owner, v_payment_contract_id, gen_random_uuid(), 'receipt', 50.00, now()
  );
  set local role authenticated;

  begin
    perform public.update_client(v_payment_client_id, jsonb_build_object(
      'contract_id', v_payment_contract_id, 'name', 'Nome com pagamento que não deve persistir',
      'service', 'Site', 'total_value', '250.00', 'contracted_at', v_today
    ));
    raise exception 'update_client alterou o total após o primeiro pagamento.';
  exception when others then
    if sqlerrm = 'update_client alterou o total após o primeiro pagamento.' then raise; end if;
    get stacked diagnostics v_state = returned_sqlstate;
    if v_state <> '23514' or sqlerrm not like 'CONTRACT_ADJUST_REQUIRED:%' then raise; end if;
  end;
  if (select name from public.clients where id = v_payment_client_id) <> 'Cliente com pagamento' then
    raise exception 'A falha por pagamento não reverteu a edição do cliente.';
  end if;
  v_updated := public.update_client(v_payment_client_id, jsonb_build_object(
    'contract_id', v_payment_contract_id, 'name', 'Cliente com pagamento editado',
    'service', 'Site', 'total_value', '300.00', 'contracted_at', v_today
  ));
  if (v_updated ->> 'client')::jsonb ->> 'name' <> 'Cliente com pagamento editado' then
    raise exception 'Total inalterado não permitiu editar cliente com pagamento.';
  end if;

  foreach v_invalid_total in array array[
    'abc', '1e3', 'NaN', 'Infinity', '750.501', '1000000000000.00'
  ] loop
    begin
      perform public.update_client(v_payment_client_id, jsonb_build_object(
        'contract_id', v_payment_contract_id, 'name', 'Nome com total inválido',
        'service', 'Site', 'total_value', v_invalid_total, 'contracted_at', v_today
      ));
      raise exception 'update_client aceitou total textual inválido: %.', v_invalid_total;
    exception when others then
      if sqlerrm like 'update_client aceitou total textual inválido:%' then raise; end if;
      get stacked diagnostics v_state = returned_sqlstate;
      if v_state <> '22023' then raise; end if;
    end;
  end loop;
  if (select name from public.clients where id = v_payment_client_id) <> 'Cliente com pagamento editado' then
    raise exception 'Uma falha monetária persistiu a edição do cliente.';
  end if;

  perform public.cancel_contract(v_payment_contract_id);
  select to_jsonb(c) into v_cancelled_client
    from public.clients c where c.id = v_payment_client_id;
  select to_jsonb(k) into v_cancelled_contract
    from public.contracts k where k.id = v_payment_contract_id;
  begin
    perform public.update_client(v_payment_client_id, jsonb_build_object(
      'contract_id', v_payment_contract_id, 'name', 'Nome cancelado que não deve persistir',
      'service', 'Consultoria', 'total_value', '250.00', 'contracted_at', v_today
    ));
    raise exception 'update_client alterou cliente ou contrato cancelado.';
  exception when others then
    if sqlerrm = 'update_client alterou cliente ou contrato cancelado.' then raise; end if;
    get stacked diagnostics v_state = returned_sqlstate;
    if v_state <> '23514'
      or sqlerrm <> 'Contrato cancelado não pode ser alterado.' then
      raise;
    end if;
  end;
  if (select to_jsonb(c) from public.clients c where c.id = v_payment_client_id) is distinct from v_cancelled_client
    or (select to_jsonb(k) from public.contracts k where k.id = v_payment_contract_id) is distinct from v_cancelled_contract then
    raise exception 'A rejeição de contrato cancelado alterou cliente ou contrato.';
  end if;
  if not exists (
    select 1 from public.financial_payments
    where contract_id = v_payment_contract_id and owner_id = v_owner
  ) then
    raise exception 'A rejeição de contrato cancelado removeu o pagamento histórico.';
  end if;

  reset role;
  raise notice 'update_client com dependências, alocação, cancelamento e validação textual aprovado.';
end
$$;

do $$
declare
  v_owner uuid;
  v_other uuid;
  v_owner_contract_count_before int;
  v_owner_payment_count_before int;
  v_today date := (now() at time zone 'America/Sao_Paulo')::date;
  v_client jsonb;
  v_other_client jsonb;
  v_contract_id uuid;
  v_other_contract_id uuid;
  v_installment_ids uuid[];
  v_payment jsonb;
  v_repeat jsonb;
  v_refund jsonb;
  v_count int;
  v_net numeric;
  v_total numeric;
  v_last_amount numeric;
  v_state text;
begin
  select id into v_owner from auth.users where id = '00000000-0000-4000-8000-000000000001';
  select id into v_other from auth.users where id = '00000000-0000-4000-8000-000000000002';
  if v_owner is null or v_other is null then raise exception 'Fixtures de auth.users não foram criadas.'; end if;
  perform set_config('request.jwt.claim.sub', v_owner::text, true);
  set local role authenticated;
  v_client := public.create_client(jsonb_build_object(
    'creation_key', gen_random_uuid(),
    'name', 'Cliente de pagamento',
    'service', 'Site',
    'total_value', '1000.00',
    'contracted_at', v_today
  ));
  v_contract_id := ((v_client ->> 'contract')::jsonb ->> 'id')::uuid;
  perform public.replace_contract_installments(v_contract_id, jsonb_build_array(
    jsonb_build_object('amount', '600.00', 'due_date', v_today + 7, 'notes', null),
    jsonb_build_object('amount', '400.00', 'due_date', v_today + 30, 'notes', null)
  ));
  select array_agg(id order by position) into v_installment_ids
    from public.contract_installments
    where contract_id = v_contract_id;

  v_payment := public.record_payment(jsonb_build_object(
    'contract_id', v_contract_id,
    'idempotency_key', gen_random_uuid(),
    'type', 'receipt',
    'amount', '300.00',
    'received_at', now(),
    'payment_method', 'pix',
    'notes', 'Entrada',
    'related_payment_id', null,
    'allocations', jsonb_build_array(
      jsonb_build_object('installment_id', v_installment_ids[1], 'amount', '200.00'),
      jsonb_build_object('installment_id', v_installment_ids[2], 'amount', '100.00')
    )
  ));
  v_repeat := public.record_payment(jsonb_build_object(
    'contract_id', v_contract_id,
    'idempotency_key', v_payment ->> 'idempotency_key',
    'type', 'receipt',
    'amount', '999.00',
    'received_at', now(),
    'payment_method', 'cartao',
    'notes', 'Different',
    'related_payment_id', null,
    'allocations', '[]'::jsonb
  ));
  if (v_payment ->> 'id') is distinct from (v_repeat ->> 'id')
    or (v_repeat ->> 'already_existed') is distinct from 'true' then
    raise exception 'Pagamento idempotente não retornou o existente.';
  end if;
  select count(*) into v_count
    from public.financial_payments
    where contract_id = v_contract_id;
  if v_count <> 1 then raise exception 'Pagamento duplicado.'; end if;

  begin
    perform public.record_payment(jsonb_build_object(
      'contract_id', v_contract_id,
      'idempotency_key', 'uuid-invalido',
      'type', 'receipt',
      'amount', '1.00',
      'received_at', now(),
      'related_payment_id', null,
      'allocations', '[]'::jsonb
    ));
    raise exception 'UUID inválido na chave de idempotência foi aceito.';
  exception when others then
    if sqlerrm = 'UUID inválido na chave de idempotência foi aceito.' then raise; end if;
    get stacked diagnostics v_state = returned_sqlstate;
    if v_state <> '22023' or sqlerrm <> 'Chave de idempotência inválida.' then
      raise;
    end if;
  end;

  begin
    perform public.record_payment(jsonb_build_object(
      'contract_id', 'uuid-invalido',
      'idempotency_key', gen_random_uuid(),
      'type', 'receipt',
      'amount', '1.00',
      'received_at', now(),
      'related_payment_id', null,
      'allocations', '[]'::jsonb
    ));
    raise exception 'UUID inválido no contrato foi aceito.';
  exception when others then
    if sqlerrm = 'UUID inválido no contrato foi aceito.' then raise; end if;
    get stacked diagnostics v_state = returned_sqlstate;
    if v_state <> '22023' or sqlerrm <> 'Dados do pagamento inválidos.' then
      raise;
    end if;
  end;

  begin
    perform public.record_payment(jsonb_build_object(
      'contract_id', v_contract_id,
      'idempotency_key', gen_random_uuid(),
      'type', 'refund',
      'amount', '1.00',
      'received_at', now(),
      'related_payment_id', 'uuid-invalido',
      'allocations', '[]'::jsonb
    ));
    raise exception 'UUID inválido no pagamento relacionado foi aceito.';
  exception when others then
    if sqlerrm = 'UUID inválido no pagamento relacionado foi aceito.' then raise; end if;
    get stacked diagnostics v_state = returned_sqlstate;
    if v_state <> '22023' or sqlerrm <> 'Dados do pagamento inválidos.' then
      raise;
    end if;
  end;

  begin
    perform public.record_payment(jsonb_build_object(
      'contract_id', v_contract_id,
      'idempotency_key', gen_random_uuid(),
      'type', 'receipt',
      'amount', '1.00',
      'received_at', now(),
      'related_payment_id', null,
      'allocations', jsonb_build_array(
        jsonb_build_object('installment_id', 'uuid-invalido', 'amount', '1.00')
      )
    ));
    raise exception 'UUID inválido na parcela alocada foi aceito.';
  exception when others then
    if sqlerrm = 'UUID inválido na parcela alocada foi aceito.' then raise; end if;
    get stacked diagnostics v_state = returned_sqlstate;
    if v_state <> '22023' or sqlerrm <> 'Alocação inválida.' then
      raise;
    end if;
  end;

  v_refund := public.record_payment(jsonb_build_object(
    'contract_id', v_contract_id,
    'idempotency_key', gen_random_uuid(),
    'type', 'refund',
    'amount', '50.00',
    'received_at', now(),
    'payment_method', 'pix',
    'notes', 'Estorno',
    'related_payment_id', (v_payment ->> 'id')::uuid,
    'allocations', jsonb_build_array(
      jsonb_build_object('installment_id', v_installment_ids[1], 'amount', '50.00')
    )
  ));
  select coalesce(sum(case when type = 'receipt' then amount else -amount end), 0)
    into v_net
    from public.financial_payments
    where contract_id = v_contract_id;
  if v_net <> 250.00 then raise exception 'Recebido líquido incorreto após estorno.'; end if;

  perform public.adjust_contract(v_contract_id, 900.00);
  select total_value into v_total from public.contracts where id = v_contract_id;
  if v_total <> 900.00 then raise exception 'Ajuste após pagamento falhou.'; end if;

  begin
    perform public.adjust_contract(v_contract_id, 200.00);
    raise exception 'Total abaixo do recebido foi aceito.';
  exception when others then
    get stacked diagnostics v_state = returned_sqlstate;
    if v_state <> '23514' or sqlerrm <> 'O novo total não pode ser menor que o recebido líquido.' then
      raise;
    end if;
  end;

  perform public.record_payment(jsonb_build_object(
    'contract_id', v_contract_id,
    'idempotency_key', gen_random_uuid(),
    'type', 'refund',
    'amount', '250.00',
    'received_at', now(),
    'payment_method', 'pix',
    'notes', 'Estorno integral do saldo restante',
    'related_payment_id', (v_payment ->> 'id')::uuid,
    'allocations', jsonb_build_array(
      jsonb_build_object('installment_id', v_installment_ids[1], 'amount', '150.00'),
      jsonb_build_object('installment_id', v_installment_ids[2], 'amount', '100.00')
    )
  ));
  select coalesce(sum(case when type = 'receipt' then amount else -amount end), 0)
    into v_net
    from public.financial_payments
    where contract_id = v_contract_id;
  if v_net <> 0 then raise exception 'Estorno integral não zerou o recebido líquido.'; end if;

  -- A última parcela possui alocações históricas e não pode ser excluída, embora seu
  -- saldo líquido seja zero; a redução deve recuar e reduzir a outra parcela.
  perform public.adjust_contract(v_contract_id, 400.00);
  select count(*) into v_count from public.contract_installments where contract_id = v_contract_id;
  if v_count <> 2 then raise exception 'Ajuste excluiu parcela com alocação histórica.'; end if;
  select amount into v_last_amount from public.contract_installments
    where contract_id = v_contract_id and position = 0;
  if v_last_amount <> 100.00 then raise exception 'Redução não preservou a parcela alocada.'; end if;
  select amount into v_last_amount from public.contract_installments
    where contract_id = v_contract_id and position = 1;
  if v_last_amount <> 300.00 then raise exception 'Redução eliminou a última parcela alocada.'; end if;
  select count(*) into v_count from public.financial_payment_allocations
    where contract_id = v_contract_id;
  if v_count <> 5 then raise exception 'Alocações históricas não foram preservadas.'; end if;

  begin
    perform public.adjust_contract(v_contract_id, 0);
    raise exception 'Ajuste eliminou todas as parcelas com alocações.';
  exception when others then
    get stacked diagnostics v_state = returned_sqlstate;
    if v_state <> '23514' or sqlerrm not like 'INSTALLMENT_HAS_ALLOCATIONS:%' then
      raise;
    end if;
  end;
  select total_value into v_total from public.contracts where id = v_contract_id;
  if v_total <> 400.00 then raise exception 'Falha de ajuste não preservou o total.'; end if;

  begin
    perform public.record_payment(jsonb_build_object(
      'contract_id', v_contract_id,
      'idempotency_key', gen_random_uuid(),
      'type', 'receipt',
      'amount', '100.00',
      'received_at', now(),
      'related_payment_id', null,
      'allocations', jsonb_build_array(
        jsonb_build_object('installment_id', v_installment_ids[1], 'amount', '50.00'),
        jsonb_build_object('installment_id', v_installment_ids[1], 'amount', '50.00')
      )
    ));
    raise exception 'Alocação duplicada foi aceita.';
  exception when others then
    get stacked diagnostics v_state = returned_sqlstate;
    if v_state <> '23514' or sqlerrm <> 'Há parcelas duplicadas nas alocações.' then
      raise;
    end if;
  end;

  begin
    perform public.record_payment(jsonb_build_object(
      'contract_id', v_contract_id,
      'idempotency_key', gen_random_uuid(),
      'type', 'receipt',
      'amount', '100.00',
      'received_at', now(),
      'related_payment_id', null,
      'allocations', jsonb_build_array(
        jsonb_build_object(
          'installment_id', lower(v_installment_ids[1]::text), 'amount', '50.00'
        ),
        jsonb_build_object(
          'installment_id', upper(v_installment_ids[1]::text), 'amount', '50.00'
        )
      )
    ));
    raise exception 'Parcela duplicada com UUID em caixas diferentes foi aceita.';
  exception when others then
    if sqlerrm = 'Parcela duplicada com UUID em caixas diferentes foi aceita.' then raise; end if;
    get stacked diagnostics v_state = returned_sqlstate;
    if v_state <> '23514' or sqlerrm <> 'Há parcelas duplicadas nas alocações.' then
      raise;
    end if;
  end;

  begin
    perform public.record_payment(jsonb_build_object(
      'contract_id', v_contract_id,
      'idempotency_key', gen_random_uuid(),
      'type', 'receipt',
      'amount', '800.00',
      'received_at', now(),
      'related_payment_id', null,
      'allocations', '[]'::jsonb
    ));
    raise exception 'Recebimento acima do saldo foi aceito.';
  exception when others then
    get stacked diagnostics v_state = returned_sqlstate;
    if v_state <> '23514' or sqlerrm <> 'O recebimento excede o saldo contratado.' then
      raise;
    end if;
  end;

  begin
    perform public.record_payment(jsonb_build_object(
      'contract_id', v_contract_id,
      'idempotency_key', gen_random_uuid(),
      'type', 'refund',
      'amount', '300.00',
      'received_at', now(),
      'related_payment_id', (v_payment ->> 'id')::uuid,
      'allocations', '[]'::jsonb
    ));
    raise exception 'Estorno excessivo foi aceito.';
  exception when others then
    get stacked diagnostics v_state = returned_sqlstate;
    if v_state <> '23514' or sqlerrm <> 'O estorno excede o recebimento original.' then
      raise;
    end if;
  end;

  -- O segundo proprietário é um usuário sintético de auth.users, não apenas um claim.
  select count(*) into v_owner_contract_count_before
    from public.contracts
    where owner_id = v_owner;
  select count(*) into v_owner_payment_count_before
    from public.financial_payments
    where owner_id = v_owner;
  perform set_config('request.jwt.claim.sub', v_other::text, true);
  v_other_client := public.create_client(jsonb_build_object(
    'creation_key', gen_random_uuid(),
    'name', 'Cliente do segundo proprietário',
    'service', 'Consultoria',
    'total_value', '500.00',
    'contracted_at', v_today
  ));
  v_other_contract_id := ((v_other_client ->> 'contract')::jsonb ->> 'id')::uuid;
  perform public.replace_contract_installments(v_other_contract_id, jsonb_build_array(
    jsonb_build_object('amount', '500.00', 'due_date', v_today + 30, 'notes', null)
  ));
  perform public.record_payment(jsonb_build_object(
    'contract_id', v_other_contract_id,
    'idempotency_key', gen_random_uuid(),
    'type', 'receipt',
    'amount', '100.00',
    'received_at', now(),
    'payment_method', 'pix',
    'notes', 'Recebimento do segundo proprietário',
    'related_payment_id', null,
    'allocations', jsonb_build_array(
      jsonb_build_object(
        'installment_id', (select id from public.contract_installments where contract_id = v_other_contract_id),
        'amount', '100.00'
      )
    )
  ));

  if exists (select 1 from public.clients where owner_id = v_owner)
    or exists (select 1 from public.contracts where owner_id = v_owner)
    or exists (select 1 from public.contract_installments where owner_id = v_owner)
    or exists (select 1 from public.financial_payments where owner_id = v_owner)
    or exists (select 1 from public.financial_payment_allocations where owner_id = v_owner) then
    raise exception 'O segundo proprietário conseguiu ler dados do primeiro.';
  end if;
  select count(*) into v_count from public.clients where owner_id = v_other;
  if v_count <> 1 then raise exception 'O segundo proprietário não lê o próprio cliente.'; end if;
  select count(*) into v_count from public.contracts where owner_id = v_other;
  if v_count <> 1 then raise exception 'O segundo proprietário não lê o próprio contrato.'; end if;
  select count(*) into v_count from public.contract_installments where owner_id = v_other;
  if v_count <> 1 then raise exception 'O segundo proprietário não lê a própria parcela.'; end if;
  select count(*) into v_count from public.financial_payments where owner_id = v_other;
  if v_count <> 1 then raise exception 'O segundo proprietário não lê o próprio pagamento.'; end if;
  select count(*) into v_count from public.financial_payment_allocations where owner_id = v_other;
  if v_count <> 1 then raise exception 'O segundo proprietário não lê a própria alocação.'; end if;

  begin
    perform public.create_contract(jsonb_build_object(
      'creation_key', gen_random_uuid(),
      'client_id', ((v_client ->> 'client')::jsonb ->> 'id')::uuid,
      'service', 'Acesso indevido',
      'total_value', '1.00',
      'contracted_at', v_today
    ));
    raise exception 'create_foreign_contract';
  exception when others then
    get stacked diagnostics v_state = returned_sqlstate;
    if v_state <> '42501' or sqlerrm <> 'Cliente não encontrado ou acesso negado.' then raise; end if;
  end;
  begin
    perform public.replace_contract_installments(v_contract_id, '[]'::jsonb);
    raise exception 'replace_foreign_installments';
  exception when others then
    get stacked diagnostics v_state = returned_sqlstate;
    if v_state <> '42501' or sqlerrm <> 'Contrato não encontrado ou acesso negado.' then raise; end if;
  end;
  begin
    perform public.adjust_contract(v_contract_id, 1.00);
    raise exception 'adjust_foreign_contract';
  exception when others then
    get stacked diagnostics v_state = returned_sqlstate;
    if v_state <> '42501' or sqlerrm <> 'Contrato não encontrado ou acesso negado.' then raise; end if;
  end;
  begin
    perform public.cancel_contract(v_contract_id);
    raise exception 'cancel_foreign_contract';
  exception when others then
    get stacked diagnostics v_state = returned_sqlstate;
    if v_state <> '42501' or sqlerrm <> 'Contrato não encontrado ou acesso negado.' then raise; end if;
  end;
  begin
    perform public.record_payment(jsonb_build_object(
      'contract_id', v_contract_id,
      'idempotency_key', gen_random_uuid(),
      'type', 'receipt',
      'amount', '1.00',
      'received_at', now(),
      'related_payment_id', null,
      'allocations', '[]'::jsonb
    ));
    raise exception 'pay_foreign_contract';
  exception when others then
    get stacked diagnostics v_state = returned_sqlstate;
    if v_state <> '42501' or sqlerrm <> 'Contrato não encontrado ou acesso negado.' then raise; end if;
  end;

  perform set_config('request.jwt.claim.sub', v_owner::text, true);
  if exists (select 1 from public.clients where owner_id = v_other)
    or exists (select 1 from public.contracts where owner_id = v_other)
    or exists (select 1 from public.contract_installments where owner_id = v_other)
    or exists (select 1 from public.financial_payments where owner_id = v_other)
    or exists (select 1 from public.financial_payment_allocations where owner_id = v_other) then
    raise exception 'O primeiro proprietário conseguiu ler dados do segundo.';
  end if;
  select count(*) into v_count from public.contracts where owner_id = v_owner;
  if v_count <> v_owner_contract_count_before then raise exception 'Chamadas cross-owner alteraram os contratos do proprietário.'; end if;
  select count(*) into v_count from public.financial_payments where owner_id = v_owner;
  if v_count <> v_owner_payment_count_before then raise exception 'Chamadas cross-owner alteraram os pagamentos do proprietário.'; end if;
  select total_value into v_total from public.contracts where id = v_contract_id;
  if v_total <> 400.00 then raise exception 'Chamadas cross-owner alteraram o total do contrato.'; end if;

  reset role;
  raise notice 'Contrato SQL de pagamentos, estornos e isolamento entre proprietários aprovado.';
end
$$;

do $$
declare
  v_owner uuid;
  v_today date := (now() at time zone 'America/Sao_Paulo')::date;
  v_client jsonb;
  v_other_client jsonb;
  v_contract_id uuid;
  v_other_contract_id uuid;
  v_project_id uuid;
  v_category jsonb;
  v_category_repeat jsonb;
  v_expense jsonb;
  v_linked_expense jsonb;
  v_pending_expense jsonb;
  v_paid jsonb;
  v_unlinked_paid jsonb;
  v_unlinked_offset jsonb;
  v_unlinked_cancelled jsonb;
  v_events int;
  v_state text;
begin
  select id into v_owner from auth.users where id = '00000000-0000-4000-8000-000000000001';
  if v_owner is null then raise exception 'Fixture sintética do proprietário financeiro não foi criada.'; end if;
  perform set_config('request.jwt.claim.sub', v_owner::text, true);
  v_client := public.create_client(jsonb_build_object(
    'creation_key', gen_random_uuid(),
    'name', 'Cliente de despesas',
    'service', 'Site',
    'total_value', '1000.00',
    'contracted_at', v_today
  ));
  v_contract_id := ((v_client ->> 'contract')::jsonb ->> 'id')::uuid;
  v_other_client := public.create_client(jsonb_build_object(
    'creation_key', gen_random_uuid(),
    'name', 'Outro cliente de despesas',
    'service', 'Site',
    'total_value', '1000.00',
    'contracted_at', v_today
  ));
  v_other_contract_id := ((v_other_client ->> 'contract')::jsonb ->> 'id')::uuid;
  v_project_id := (public.create_project(jsonb_build_object(
    'client_id', (v_client ->> 'client')::jsonb ->> 'id',
    'contract_id', v_contract_id,
    'name', 'Projeto da despesa',
    'service', 'Site',
    'contracted_value', '1000.00',
    'description', null,
    'start_date', v_today,
    'due_date', v_today + 7,
    'responsible_name', null,
    'priority', 'medium'
  )) ->> 'id')::uuid;

  v_category := public.create_expense_category('Hospedagem');
  v_category_repeat := public.create_expense_category('  hospedagem  ');
  if (v_category ->> 'id') is distinct from (v_category_repeat ->> 'id') then
    raise exception 'Categoria duplicada foi criada.';
  end if;

  v_expense := public.create_expense(jsonb_build_object(
    'description', 'Hospedagem do site',
    'category_id', (v_category ->> 'id')::uuid,
    'amount', '120.00',
    'expense_date', v_today,
    'due_date', v_today + 5,
    'project_id', null,
    'contract_id', null,
    'notes', null
  ));
  select count(*) into v_events
    from public.client_activities
    where metadata ->> 'expense_id' = v_expense ->> 'id';
  if v_events <> 0 then raise exception 'Despesa sem vínculo criou atividade.'; end if;

  v_linked_expense := public.create_expense(jsonb_build_object(
    'description', 'Despesa vinculada',
    'category_id', (v_category ->> 'id')::uuid,
    'amount', '100.00',
    'expense_date', v_today,
    'due_date', v_today + 5,
    'project_id', v_project_id,
    'contract_id', v_contract_id,
    'notes', null
  ));
  select count(*) into v_events
    from public.client_activities
    where metadata ->> 'expense_id' = v_linked_expense ->> 'id';
  if v_events <> 1 then raise exception 'Despesa vinculada não registrou atividade.'; end if;

  begin
    perform public.create_expense(jsonb_build_object(
      'description', 'Vínculos incompatíveis',
      'amount', '10.00',
      'expense_date', v_today,
      'project_id', v_project_id,
      'contract_id', v_other_contract_id
    ));
    raise exception 'Projeto e contrato de clientes diferentes foram aceitos.';
  exception when others then
    get stacked diagnostics v_state = returned_sqlstate;
    if v_state <> '22023' or sqlerrm <> 'Projeto e contrato pertencem a clientes diferentes.' then
      raise;
    end if;
  end;

  v_paid := public.pay_expense((v_linked_expense ->> 'id')::uuid, jsonb_build_object(
    'paid_at', now(),
    'payment_method', 'pix'
  ));
  if (v_paid ->> 'status') <> 'paid' or (v_paid ->> 'paid_at') is null then
    raise exception 'Despesa não foi marcada como paga.';
  end if;
  v_paid := public.update_expense((v_linked_expense ->> 'id')::uuid, jsonb_build_object(
    'notes', 'Nota complementar'
  ));
  if (v_paid ->> 'notes') <> 'Nota complementar' then raise exception 'Nota da despesa paga não foi salva.'; end if;
  v_paid := public.update_expense((v_linked_expense ->> 'id')::uuid, '{}'::jsonb);
  if (v_paid ->> 'notes') <> 'Nota complementar' then
    raise exception 'update_expense({}) apagou notas de despesa paga.';
  end if;

  begin
    perform public.update_expense((v_linked_expense ->> 'id')::uuid, jsonb_build_object(
      'description', 'Alterar paga',
      'category_id', (v_category ->> 'id')::uuid,
      'amount', '999.00',
      'expense_date', v_today,
      'due_date', v_today + 5,
      'project_id', v_project_id,
      'contract_id', v_contract_id,
      'notes', 'Alteração indevida'
    ));
    raise exception 'Despesa paga foi alterada.';
  exception when others then
    get stacked diagnostics v_state = returned_sqlstate;
    if v_state <> '23514' or sqlerrm <> 'Despesa paga ou cancelada só permite atualizar notas.' then
      raise;
    end if;
  end;

  v_pending_expense := public.create_expense(jsonb_build_object(
    'description', 'Despesa pendente vinculada',
    'category_id', (v_category ->> 'id')::uuid,
    'amount', '100.00',
    'expense_date', v_today,
    'due_date', v_today + 5,
    'project_id', v_project_id,
    'contract_id', v_contract_id,
    'notes', null
  ));
  select count(*) into v_events
    from public.client_activities
    where metadata ->> 'expense_id' = v_pending_expense ->> 'id';
  perform public.update_expense((v_pending_expense ->> 'id')::uuid, jsonb_build_object(
    'description', 'Despesa pendente vinculada',
    'category_id', (v_category ->> 'id')::uuid,
    'amount', '150.00',
    'expense_date', v_today + 1,
    'due_date', v_today + 6,
    'project_id', v_project_id,
    'contract_id', v_contract_id,
    'notes', null
  ));
  select count(*) into v_events
    from public.client_activities
    where metadata ->> 'expense_id' = v_pending_expense ->> 'id';
  if v_events <> 2 then raise exception 'Alteração financeira da despesa não registrou evento.'; end if;

  perform public.archive_expense_category((v_category ->> 'id')::uuid);
  begin
    perform public.create_expense(jsonb_build_object(
      'description', 'Despesa com categoria arquivada',
      'category_id', (v_category ->> 'id')::uuid,
      'amount', '10.00',
      'expense_date', v_today
    ));
    raise exception 'Categoria arquivada foi aceita na criação.';
  exception when others then
    get stacked diagnostics v_state = returned_sqlstate;
    if v_state <> '42501' or sqlerrm <> 'Categoria inválida ou arquivada.' then
      raise;
    end if;
  end;
  begin
    perform public.update_expense((v_pending_expense ->> 'id')::uuid, jsonb_build_object(
      'description', 'Despesa pendente vinculada',
      'category_id', (v_category ->> 'id')::uuid,
      'amount', '150.00',
      'expense_date', v_today + 1,
      'due_date', v_today + 6,
      'project_id', v_project_id,
      'contract_id', v_contract_id,
      'notes', null
    ));
    raise exception 'Categoria arquivada foi aceita na edição.';
  exception when others then
    get stacked diagnostics v_state = returned_sqlstate;
    if v_state <> '42501' or sqlerrm <> 'Categoria inválida ou arquivada.' then
      raise;
    end if;
  end;

  v_unlinked_paid := public.create_expense(jsonb_build_object(
    'description', 'Despesa paga sem cliente',
    'amount', '20.00',
    'expense_date', v_today,
    'due_date', v_today + 1,
    'notes', null
  ));
  set local timezone = 'Pacific/Kiritimati';
  perform public.pay_expense((v_unlinked_paid ->> 'id')::uuid, jsonb_build_object(
    'paid_at', v_today::text,
    'payment_method', 'pix'
  ));
  if (select (paid_at at time zone 'America/Sao_Paulo')::date
      from public.financial_expenses where id = (v_unlinked_paid ->> 'id')::uuid) <> v_today
    or (select (paid_at at time zone 'America/Sao_Paulo')::time
      from public.financial_expenses where id = (v_unlinked_paid ->> 'id')::uuid) <> '00:00:00'::time then
    raise exception 'paid_at sem offset não foi normalizado em America/Sao_Paulo.';
  end if;

  set local timezone = 'UTC';
  v_unlinked_offset := public.create_expense(jsonb_build_object(
    'description', 'Despesa paga com offset',
    'amount', '25.00',
    'expense_date', v_today,
    'due_date', v_today + 1,
    'notes', null
  ));
  perform public.pay_expense((v_unlinked_offset ->> 'id')::uuid, jsonb_build_object(
    'paid_at', v_today::text || 'T12:00:00-03:00',
    'payment_method', 'pix'
  ));
  if (select paid_at from public.financial_expenses where id = (v_unlinked_offset ->> 'id')::uuid)
      <> (v_today::text || 'T15:00:00Z')::timestamptz then
    raise exception 'paid_at com ISO offset foi reinterpretado no fuso da sessão.';
  end if;

  v_unlinked_cancelled := public.create_expense(jsonb_build_object(
    'description', 'Despesa cancelada sem cliente',
    'amount', '30.00',
    'expense_date', v_today,
    'due_date', v_today + 1,
    'notes', null
  ));
  perform public.cancel_expense((v_unlinked_cancelled ->> 'id')::uuid);
  perform public.update_expense((v_unlinked_cancelled ->> 'id')::uuid, jsonb_build_object(
    'notes', 'Cancelada com observação'
  ));
  v_unlinked_cancelled := public.update_expense(
    (v_unlinked_cancelled ->> 'id')::uuid, '{}'::jsonb
  );
  if (v_unlinked_cancelled ->> 'notes') <> 'Cancelada com observação' then
    raise exception 'update_expense({}) apagou notas de despesa cancelada.';
  end if;
  if (select count(*) from public.client_activities
      where metadata ->> 'expense_id' in (
        v_unlinked_paid ->> 'id', v_unlinked_offset ->> 'id', v_unlinked_cancelled ->> 'id'
      )) <> 0 then
    raise exception 'Despesa sem vínculo registrou atividade ao pagar/cancelar.';
  end if;

  begin
    perform public.cancel_expense((v_linked_expense ->> 'id')::uuid);
    raise exception 'Despesa paga foi cancelada.';
  exception when others then
    get stacked diagnostics v_state = returned_sqlstate;
    if v_state <> '23514' or sqlerrm <> 'Somente despesas pendentes podem ser canceladas.' then
      raise;
    end if;
  end;

  raise notice 'Contrato SQL de despesas e categorias aprovado.';
end
$$;

do $$
declare
  v_owner uuid := '00000000-0000-4000-8000-000000000003';
  v_other uuid;
  v_today date := (now() at time zone 'America/Sao_Paulo')::date;
  v_client jsonb;
  v_client_id uuid;
  v_contract_id uuid;
  v_future_contract_id uuid;
  v_due_c_contract_id uuid;
  v_due_e_contract_id uuid;
  v_due_b_contract_id uuid;
  v_due_d_contract_id uuid;
  v_installment_1 uuid;
  v_installment_2 uuid;
  v_installment_3 uuid;
  v_installment_e uuid;
  v_installment_b uuid;
  v_payment jsonb;
  v_expense_id uuid;
  v_paid_at timestamptz;
  v_i integer;
  v_invalid_amount text;
  v_other_baseline jsonb;
  v_other_baseline_flow jsonb;
  v_other_baseline_categories jsonb;
  v_categories jsonb;
  v_summary jsonb;
  v_flow jsonb;
  v_movement record;
  v_period record;
  v_count integer;
  v_state text;
begin
  reset role;
  insert into auth.users (
    id, instance_id, aud, role, email, encrypted_password, email_confirmed_at,
    raw_app_meta_data, raw_user_meta_data, created_at, updated_at
  ) values (
    '00000000-0000-4000-8000-000000000003',
    '00000000-0000-0000-0000-000000000000',
    'authenticated', 'authenticated', 'finance-aggregation@example.test', '', now(),
    '{"provider":"email","providers":["email"]}'::jsonb,
    '{"full_name":"Financeiro Aggregation"}'::jsonb, now(), now()
  )
  on conflict (id) do nothing;
  if not exists (select 1 from auth.users where id = v_owner) then
    raise exception 'Proprietário sintético dedicado não foi criado.';
  end if;
  if exists (select 1 from public.clients where owner_id = v_owner)
    or exists (select 1 from public.contracts where owner_id = v_owner)
    or exists (select 1 from public.contract_installments where owner_id = v_owner)
    or exists (select 1 from public.financial_payments where owner_id = v_owner)
    or exists (select 1 from public.financial_payment_allocations where owner_id = v_owner)
    or exists (select 1 from public.financial_expenses where owner_id = v_owner) then
    raise exception 'Proprietário sintético dedicado já possui dados financeiros.';
  end if;

  select id into v_other from auth.users where id = '00000000-0000-4000-8000-000000000002';
  if v_other is null then
    raise exception 'Segundo proprietário sintético não está disponível para o isolamento.';
  end if;
  perform set_config('request.jwt.claim.sub', v_other::text, true);
  set local role authenticated;
  v_other_baseline := public.get_financial_summary(v_today, v_today + 1);
  v_other_baseline_flow := public.get_cash_flow(v_today, v_today + 1, 'day');
  v_other_baseline_categories := public.get_expense_category_totals(v_today, v_today + 1);

  perform set_config('request.jwt.claim.sub', v_owner::text, true);
  savepoint aggregation_case;

  savepoint summary_case;
  v_client := public.create_client(jsonb_build_object(
    'creation_key', gen_random_uuid(),
    'name', 'Cliente do resumo absoluto',
    'service', 'Site',
    'total_value', '1000.00',
    'contracted_at', v_today
  ));
  v_contract_id := ((v_client ->> 'contract')::jsonb ->> 'id')::uuid;
  v_future_contract_id := (public.create_contract(jsonb_build_object(
    'creation_key', gen_random_uuid(),
    'client_id', (v_client ->> 'client')::jsonb ->> 'id',
    'service', 'Vencimento após 45 dias',
    'total_value', '75.00',
    'contracted_at', v_today,
    'due_date', v_today + 45
  )) ->> 'id')::uuid;
  v_paid_at := (v_today + interval '12 hours') at time zone 'America/Sao_Paulo';
  v_payment := public.record_payment(jsonb_build_object(
    'contract_id', v_contract_id,
    'idempotency_key', gen_random_uuid(),
    'type', 'receipt',
    'amount', '300.00',
    'received_at', v_paid_at,
    'payment_method', 'pix',
    'notes', null,
    'related_payment_id', null,
    'allocations', '[]'::jsonb
  ));

  v_summary := public.get_financial_summary(v_today, v_today + 1);
  if (v_summary ->> 'contracted_cents')::bigint is distinct from 107500
    or (v_summary ->> 'received_historical_cents')::bigint is distinct from 30000
    or (v_summary ->> 'pending_cents')::bigint is distinct from 77500
    or (v_summary ->> 'period_receipts_cents')::bigint is distinct from 30000 then
    raise exception 'Resumo absoluto após recebimento incorreto.';
  end if;

  perform public.record_payment(jsonb_build_object(
    'contract_id', v_contract_id,
    'idempotency_key', gen_random_uuid(),
    'type', 'refund',
    'amount', '40.00',
    'received_at', v_paid_at,
    'payment_method', 'pix',
    'notes', null,
    'related_payment_id', v_payment ->> 'id',
    'allocations', '[]'::jsonb
  ));
  v_summary := public.get_financial_summary(v_today, v_today + 1);
  if (v_summary ->> 'received_historical_cents')::bigint is distinct from 26000
    or (v_summary ->> 'pending_cents')::bigint is distinct from 81500
    or (v_summary ->> 'period_receipts_cents')::bigint is distinct from 26000 then
    raise exception 'Resumo absoluto após estorno incorreto.';
  end if;

  v_expense_id := (public.create_expense(jsonb_build_object(
    'description', 'Despesa paga do resumo',
    'amount', '120.00',
    'expense_date', v_today,
    'due_date', v_today + 5,
    'notes', null
  )) ->> 'id')::uuid;
  perform public.pay_expense(v_expense_id, jsonb_build_object(
    'paid_at', v_paid_at,
    'payment_method', 'pix'
  ));
  perform public.create_expense(jsonb_build_object(
    'description', 'Despesa pendente do resumo',
    'amount', '900.00',
    'expense_date', v_today,
    'due_date', v_today + 5,
    'notes', null
  ));
  v_expense_id := (public.create_expense(jsonb_build_object(
    'description', 'Despesa cancelada do resumo',
    'amount', '800.00',
    'expense_date', v_today,
    'due_date', v_today + 5,
    'notes', null
  )) ->> 'id')::uuid;
  perform public.cancel_expense(v_expense_id);

  v_summary := public.get_financial_summary(v_today, v_today + 1);
  if (v_summary ->> 'period_expenses_cents')::bigint is distinct from 12000
    or (v_summary ->> 'period_profit_cents')::bigint is distinct from 14000 then
    raise exception 'Despesas pagas/pendentes/canceladas afetaram o resumo incorretamente.';
  end if;

  perform public.cancel_contract(v_contract_id);
  v_summary := public.get_financial_summary(v_today, v_today + 1);
  if (v_summary ->> 'contracted_cents')::bigint is distinct from 7500
    or (v_summary ->> 'received_historical_cents')::bigint is distinct from 26000
    or (v_summary ->> 'pending_cents')::bigint is distinct from 7500
    or (v_summary ->> 'period_receipts_cents')::bigint is distinct from 26000
    or (v_summary ->> 'period_expenses_cents')::bigint is distinct from 12000
    or (v_summary ->> 'period_profit_cents')::bigint is distinct from 14000
    or (v_summary ->> 'overdue_cents')::bigint is distinct from 0
    or (v_summary -> 'overdue') is distinct from '[]'::jsonb then
    raise exception 'Resumo absoluto após cancelamento de contrato incorreto.';
  end if;
  if jsonb_array_length(v_summary -> 'upcoming') <> 1
    or not exists (
      select 1 from jsonb_array_elements(v_summary -> 'upcoming') as item(value)
      where value ->> 'contract_id' = v_future_contract_id::text
        and (value ->> 'due_date')::date = v_today + 45
        and (value ->> 'amount_cents')::bigint = 7500
    ) then
    raise exception 'Upcoming após cancelamento não contém somente o contrato futuro esperado.';
  end if;

  v_categories := public.get_expense_category_totals(v_today, v_today + 1);
  if v_categories is distinct from jsonb_build_array(jsonb_build_object(
    'category_id', null,
    'name', 'Sem categoria',
    'amount_cents', 12000
  )) then
    raise exception 'Categorias absolutas não contêm somente a despesa paga sem categoria.';
  end if;

  v_flow := public.get_cash_flow(v_today, v_today + 1, 'day');
  if v_flow is distinct from jsonb_build_array(jsonb_build_object(
    'label', v_today::text,
    'receipts_cents', 26000,
    'expenses_cents', 12000,
    'net_cents', 14000,
    'balance_cents', 14000
  )) then
    raise exception 'Caixa absoluto do resumo não corresponde ao período liquidado.';
  end if;

  rollback to savepoint summary_case;
  release savepoint summary_case;

  savepoint cash_case;
  v_client := public.create_client(jsonb_build_object(
    'creation_key', gen_random_uuid(),
    'name', 'Cliente do caixa determinístico',
    'service', 'Site',
    'total_value', '1000.00',
    'contracted_at', date '2025-12-01'
  ));
  v_contract_id := ((v_client ->> 'contract')::jsonb ->> 'id')::uuid;
  for v_movement in
    select *
    from (values
      ('before', timestamptz '2026-01-27 21:00:00-03', '100.00', '10.00'),
      ('start', timestamptz '2026-01-28 00:00:00-03', '20.00', '2.00'),
      ('inside', timestamptz '2026-01-28 15:00:00-03', '300.00', '120.00'),
      ('next_day', timestamptz '2026-01-29 00:00:00-03', '40.00', '4.00'),
      ('day_end', timestamptz '2026-01-30 00:00:00-03', '80.00', '8.00'),
      ('next_week', timestamptz '2026-02-02 00:00:00-03', '50.00', '5.00'),
      ('last_partial', timestamptz '2026-02-09 00:00:00-03', '60.00', '6.00'),
      ('final_end', timestamptz '2026-02-10 00:00:00-03', '160.00', '16.00')
    ) as movement(case_name, occurred_at, receipt_amount, expense_amount)
  loop
    perform public.record_payment(jsonb_build_object(
      'contract_id', v_contract_id,
      'idempotency_key', gen_random_uuid(),
      'type', 'receipt',
      'amount', v_movement.receipt_amount,
      'received_at', v_movement.occurred_at,
      'payment_method', 'pix',
      'notes', v_movement.case_name,
      'related_payment_id', null,
      'allocations', '[]'::jsonb
    ));
    v_expense_id := (public.create_expense(jsonb_build_object(
      'description', 'Despesa paga ' || v_movement.case_name,
      'amount', v_movement.expense_amount,
      'expense_date', (v_movement.occurred_at at time zone 'America/Sao_Paulo')::date,
      'due_date', null,
      'notes', null
    )) ->> 'id')::uuid;
    perform public.pay_expense(v_expense_id, jsonb_build_object(
      'paid_at', v_movement.occurred_at,
      'payment_method', 'pix'
    ));
  end loop;

  v_flow := public.get_cash_flow(date '2026-01-28', date '2026-01-30', 'day');
  if v_flow is distinct from jsonb_build_array(
    jsonb_build_object(
      'label', '2026-01-28', 'receipts_cents', 32000, 'expenses_cents', 12200,
      'net_cents', 19800, 'balance_cents', 28800
    ),
    jsonb_build_object(
      'label', '2026-01-29', 'receipts_cents', 4000, 'expenses_cents', 400,
      'net_cents', 3600, 'balance_cents', 32400
    )
  ) then
    raise exception 'Caixa diário não respeitou saldo inicial, fronteiras ou acumulação.';
  end if;

  v_flow := public.get_cash_flow(date '2026-01-28', date '2026-02-10', 'week');
  if v_flow is distinct from jsonb_build_array(
    jsonb_build_object(
      'label', '2026-01-26', 'receipts_cents', 44000, 'expenses_cents', 13400,
      'net_cents', 30600, 'balance_cents', 39600
    ),
    jsonb_build_object(
      'label', '2026-02-02', 'receipts_cents', 5000, 'expenses_cents', 500,
      'net_cents', 4500, 'balance_cents', 44100
    ),
    jsonb_build_object(
      'label', '2026-02-09', 'receipts_cents', 6000, 'expenses_cents', 600,
      'net_cents', 5400, 'balance_cents', 49500
    )
  ) then
    raise exception 'Caixa semanal não respeitou buckets parciais ou saldo acumulado.';
  end if;

  v_flow := public.get_cash_flow(date '2026-01-28', date '2026-02-10', 'month');
  if v_flow is distinct from jsonb_build_array(
    jsonb_build_object(
      'label', '2026-01-01', 'receipts_cents', 44000, 'expenses_cents', 13400,
      'net_cents', 30600, 'balance_cents', 39600
    ),
    jsonb_build_object(
      'label', '2026-02-01', 'receipts_cents', 11000, 'expenses_cents', 1100,
      'net_cents', 9900, 'balance_cents', 49500
    )
  ) then
    raise exception 'Caixa mensal não respeitou buckets parciais ou saldo acumulado.';
  end if;

  perform public.record_payment(jsonb_build_object(
    'contract_id', v_contract_id,
    'idempotency_key', gen_random_uuid(),
    'type', 'receipt',
    'amount', '70.00',
    'received_at', timestamptz '2025-12-29 12:00:00-03',
    'payment_method', 'pix',
    'notes', 'year_boundary',
    'related_payment_id', null,
    'allocations', '[]'::jsonb
  ));
  v_expense_id := (public.create_expense(jsonb_build_object(
    'description', 'Despesa paga year_boundary',
    'amount', '7.00',
    'expense_date', date '2025-12-29',
    'due_date', null,
    'notes', null
  )) ->> 'id')::uuid;
  perform public.pay_expense(v_expense_id, jsonb_build_object(
    'paid_at', timestamptz '2025-12-29 12:00:00-03',
    'payment_method', 'pix'
  ));

  v_flow := public.get_cash_flow(date '2025-12-28', date '2026-02-10', 'year');
  if v_flow is distinct from jsonb_build_array(
    jsonb_build_object(
      'label', '2025-01-01', 'receipts_cents', 7000, 'expenses_cents', 700,
      'net_cents', 6300, 'balance_cents', 6300
    ),
    jsonb_build_object(
      'label', '2026-01-01', 'receipts_cents', 65000, 'expenses_cents', 15500,
      'net_cents', 49500, 'balance_cents', 55800
    )
  ) then
    raise exception 'Caixa anual não respeitou fronteira de ano ou fim exclusivo.';
  end if;

  rollback to savepoint cash_case;
  release savepoint cash_case;

  savepoint due_case;
  v_paid_at := (v_today + interval '12 hours') at time zone 'America/Sao_Paulo';
  v_client := public.create_client(jsonb_build_object(
    'creation_key', gen_random_uuid(),
    'name', 'Cliente dos vencimentos',
    'service', 'Consultoria',
    'total_value', '50.00',
    'contracted_at', v_today
  ));
  v_client_id := ((v_client ->> 'client')::jsonb ->> 'id')::uuid;
  v_due_c_contract_id := ((v_client ->> 'contract')::jsonb ->> 'id')::uuid;
  v_contract_id := (public.create_contract(jsonb_build_object(
    'creation_key', gen_random_uuid(),
    'client_id', v_client_id,
    'service', 'Contrato A parcelado',
    'total_value', '600.00',
    'contracted_at', v_today
  )) ->> 'id')::uuid;
  perform public.replace_contract_installments(v_contract_id, jsonb_build_array(
    jsonb_build_object('amount', '100.00', 'due_date', v_today - 1, 'notes', null),
    jsonb_build_object('amount', '200.00', 'due_date', v_today, 'notes', null),
    jsonb_build_object('amount', '300.00', 'due_date', v_today + 45, 'notes', null)
  ));
  select id into v_installment_1 from public.contract_installments
    where contract_id = v_contract_id and position = 0;
  select id into v_installment_2 from public.contract_installments
    where contract_id = v_contract_id and position = 1;
  select id into v_installment_3 from public.contract_installments
    where contract_id = v_contract_id and position = 2;
  if v_installment_1 is null or v_installment_2 is null or v_installment_3 is null then
    raise exception 'Parcelas do contrato A não foram criadas integralmente.';
  end if;
  v_payment := public.record_payment(jsonb_build_object(
    'contract_id', v_contract_id,
    'idempotency_key', gen_random_uuid(),
    'type', 'receipt',
    'amount', '150.00',
    'received_at', v_paid_at,
    'payment_method', 'pix',
    'notes', null,
    'related_payment_id', null,
    'allocations', jsonb_build_array(
      jsonb_build_object('installment_id', v_installment_1, 'amount', '100.00'),
      jsonb_build_object('installment_id', v_installment_2, 'amount', '50.00')
    )
  ));
  perform public.record_payment(jsonb_build_object(
    'contract_id', v_contract_id,
    'idempotency_key', gen_random_uuid(),
    'type', 'refund',
    'amount', '40.00',
    'received_at', v_paid_at,
    'payment_method', 'pix',
    'notes', null,
    'related_payment_id', v_payment ->> 'id',
    'allocations', jsonb_build_array(
      jsonb_build_object('installment_id', v_installment_1, 'amount', '40.00')
    )
  ));

  v_due_e_contract_id := (public.create_contract(jsonb_build_object(
    'creation_key', gen_random_uuid(),
    'client_id', v_client_id,
    'service', 'Contrato E quitado',
    'total_value', '80.00',
    'contracted_at', v_today
  )) ->> 'id')::uuid;
  perform public.replace_contract_installments(v_due_e_contract_id, jsonb_build_array(
    jsonb_build_object('amount', '80.00', 'due_date', v_today - 2, 'notes', null)
  ));
  select id into v_installment_e from public.contract_installments
    where contract_id = v_due_e_contract_id and position = 0;
  perform public.record_payment(jsonb_build_object(
    'contract_id', v_due_e_contract_id,
    'idempotency_key', gen_random_uuid(),
    'type', 'receipt',
    'amount', '80.00',
    'received_at', v_paid_at,
    'payment_method', 'pix',
    'notes', null,
    'related_payment_id', null,
    'allocations', jsonb_build_array(
      jsonb_build_object('installment_id', v_installment_e, 'amount', '80.00')
    )
  ));

  v_due_b_contract_id := (public.create_contract(jsonb_build_object(
    'creation_key', gen_random_uuid(),
    'client_id', v_client_id,
    'service', 'Contrato B cancelado',
    'total_value', '90.00',
    'contracted_at', v_today
  )) ->> 'id')::uuid;
  perform public.replace_contract_installments(v_due_b_contract_id, jsonb_build_array(
    jsonb_build_object('amount', '90.00', 'due_date', v_today + 45, 'notes', null)
  ));
  select id into v_installment_b from public.contract_installments
    where contract_id = v_due_b_contract_id and position = 0;
  if v_installment_b is null then
    raise exception 'Parcela futura do contrato B cancelado não foi criada.';
  end if;
  perform public.cancel_contract(v_due_b_contract_id);

  v_due_d_contract_id := (public.create_contract(jsonb_build_object(
    'creation_key', gen_random_uuid(),
    'client_id', v_client_id,
    'service', 'Contrato D sem parcelas',
    'total_value', '75.00',
    'contracted_at', v_today,
    'due_date', v_today + 45
  )) ->> 'id')::uuid;

  v_summary := public.get_financial_summary(v_today, v_today + 1);
  if (v_summary ->> 'contracted_cents')::bigint is distinct from 80500
    or (v_summary ->> 'received_historical_cents')::bigint is distinct from 19000
    or (v_summary ->> 'pending_cents')::bigint is distinct from 61500
    or (v_summary ->> 'period_receipts_cents')::bigint is distinct from 19000
    or (v_summary ->> 'period_expenses_cents')::bigint is distinct from 0
    or (v_summary ->> 'period_profit_cents')::bigint is distinct from 19000
    or (v_summary ->> 'overdue_cents')::bigint is distinct from 4000 then
    raise exception 'Totais absolutos de vencimentos e alocações incorretos.';
  end if;
  if jsonb_array_length(v_summary -> 'overdue') <> 1
    or not exists (
      select 1 from jsonb_array_elements(v_summary -> 'overdue') as item(value)
      where value ->> 'contract_id' = v_contract_id::text
        and (value ->> 'due_date')::date = v_today - 1
        and (value ->> 'amount_cents')::bigint = 4000
    ) then
    raise exception 'Overdue não contém somente o saldo líquido da primeira parcela.';
  end if;
  if jsonb_array_length(v_summary -> 'upcoming') <> 3
    or not exists (
      select 1 from jsonb_array_elements(v_summary -> 'upcoming') as item(value)
      where value ->> 'contract_id' = v_contract_id::text
        and (value ->> 'due_date')::date = v_today
        and (value ->> 'amount_cents')::bigint = 15000
    )
    or not exists (
      select 1 from jsonb_array_elements(v_summary -> 'upcoming') as item(value)
      where value ->> 'contract_id' = v_contract_id::text
        and (value ->> 'due_date')::date = v_today + 45
        and (value ->> 'amount_cents')::bigint = 30000
    )
    or not exists (
      select 1 from jsonb_array_elements(v_summary -> 'upcoming') as item(value)
      where value ->> 'contract_id' = v_due_d_contract_id::text
        and (value ->> 'due_date')::date = v_today + 45
        and (value ->> 'amount_cents')::bigint = 7500
    ) then
    raise exception 'Upcoming não contém os três saldos absolutos esperados.';
  end if;
  if exists (
    select 1 from jsonb_array_elements(v_summary -> 'upcoming') as item(value)
    where value ->> 'contract_id' = v_contract_id::text
      and (value ->> 'due_date')::date = v_today - 1
  ) or exists (
    select 1 from jsonb_array_elements(v_summary -> 'overdue') as item(value)
    where value ->> 'contract_id' = v_contract_id::text
      and (value ->> 'due_date')::date = v_today
  ) or exists (
    select 1
    from jsonb_array_elements(v_summary -> 'overdue') as overdue(value)
    full join jsonb_array_elements(v_summary -> 'upcoming') as upcoming(value)
      on false
    where coalesce(overdue.value ->> 'contract_id', upcoming.value ->> 'contract_id')
      in (v_due_e_contract_id::text, v_due_b_contract_id::text, v_due_c_contract_id::text)
  ) then
    raise exception 'Vencimento excluído apareceu em overdue/upcoming.';
  end if;

  rollback to savepoint due_case;
  release savepoint due_case;

  savepoint limits_case;
  v_client := public.create_client(jsonb_build_object(
    'creation_key', gen_random_uuid(),
    'name', 'Cliente dos limites monetários',
    'service', 'Site',
    'total_value', '1000.00',
    'contracted_at', v_today
  ));
  v_client_id := ((v_client ->> 'client')::jsonb ->> 'id')::uuid;

  perform set_config('request.jwt.claim.sub', '', true);
  begin
    perform public.get_financial_summary(v_today, v_today + 1);
    raise exception 'Resumo sem sessão foi aceito.';
  exception when others then
    get stacked diagnostics v_state = returned_sqlstate;
    if v_state <> '42501' or sqlerrm <> 'Sessão autenticada necessária.' then raise; end if;
  end;
  begin
    perform public.get_cash_flow(v_today, v_today + 1, 'day');
    raise exception 'Caixa sem sessão foi aceito.';
  exception when others then
    get stacked diagnostics v_state = returned_sqlstate;
    if v_state <> '42501' or sqlerrm <> 'Sessão autenticada necessária.' then raise; end if;
  end;
  begin
    perform public.get_expense_category_totals(v_today, v_today + 1);
    raise exception 'Categorias sem sessão foram aceitas.';
  exception when others then
    get stacked diagnostics v_state = returned_sqlstate;
    if v_state <> '42501' or sqlerrm <> 'Sessão autenticada necessária.' then raise; end if;
  end;
  perform set_config('request.jwt.claim.sub', v_owner::text, true);

  for v_period in
    select *
    from (values
      (null::date, v_today + 1),
      (v_today, null::date),
      (v_today, v_today),
      (v_today + 1, v_today)
    ) as invalid_period(start_date, end_date)
  loop
    begin
      perform public.get_financial_summary(v_period.start_date, v_period.end_date);
      raise exception 'Período inválido do resumo foi aceito.';
    exception when others then
      get stacked diagnostics v_state = returned_sqlstate;
      if v_state <> '22023' or sqlerrm <> 'Período inválido.' then raise; end if;
    end;
    begin
      perform public.get_cash_flow(v_period.start_date, v_period.end_date, 'day');
      raise exception 'Período inválido do caixa foi aceito.';
    exception when others then
      get stacked diagnostics v_state = returned_sqlstate;
      if v_state <> '22023' or sqlerrm <> 'Período inválido.' then raise; end if;
    end;
    begin
      perform public.get_expense_category_totals(v_period.start_date, v_period.end_date);
      raise exception 'Período inválido das categorias foi aceito.';
    exception when others then
      get stacked diagnostics v_state = returned_sqlstate;
      if v_state <> '22023' or sqlerrm <> 'Período inválido.' then raise; end if;
    end;
  end loop;

  begin
    perform public.get_cash_flow(v_today, v_today + 1096, 'day');
    raise exception 'Duração excessiva foi aceita.';
  exception when others then
    get stacked diagnostics v_state = returned_sqlstate;
    if v_state <> '22023' or sqlerrm <> 'O período do fluxo de caixa não pode exceder 1095 dias.' then
      raise;
    end if;
  end;

  begin
    perform public.get_cash_flow(v_today, v_today + 1, 'invalid');
    raise exception 'Agrupamento inválido foi aceito.';
  exception when others then
    get stacked diagnostics v_state = returned_sqlstate;
    if v_state <> '22023' or sqlerrm <> 'Agrupamento inválido.' then
      raise;
    end if;
  end;

  begin
    perform public.get_cash_flow(v_today, v_today + 1, null);
    raise exception 'Bucket NULL foi aceito.';
  exception when others then
    get stacked diagnostics v_state = returned_sqlstate;
    if v_state <> '22023' or sqlerrm <> 'Agrupamento inválido.' then
      raise;
    end if;
  end;

  begin
    perform public.financial_to_cents(0.001);
    raise exception 'Conversão com três casas foi aceita.';
  exception when others then
    get stacked diagnostics v_state = returned_sqlstate;
    if v_state <> '22023' or sqlerrm <> 'Valor financeiro não pode ser convertido em centavos inteiros.' then
      raise;
    end if;
  end;
  if public.financial_to_cents(999999999999.99) <> 99999999999999
    or public.financial_to_cents(90071992547409.91) <> 9007199254740991 then
    raise exception 'Limite por registro ou MAX_SAFE_INTEGER foi convertido incorretamente.';
  end if;
  begin
    perform public.financial_to_cents(90071992547409.92);
    raise exception 'Agregação acima de MAX_SAFE_INTEGER foi aceita.';
  exception when others then
    get stacked diagnostics v_state = returned_sqlstate;
    if v_state <> '22023' or sqlerrm <> 'Valor financeiro excede o limite seguro de centavos.' then
      raise;
    end if;
  end;

  -- Limite por registro: numeric(14,2) = 999999999999.99.
  v_contract_id := (public.create_contract(jsonb_build_object(
    'creation_key', gen_random_uuid(),
    'client_id', (v_client ->> 'client')::jsonb ->> 'id',
    'service', 'Contrato no limite',
    'total_value', '999999999999.99',
    'contracted_at', v_today,
    'due_date', v_today + 1
  )) ->> 'id')::uuid;
  begin
    perform public.create_contract(jsonb_build_object(
      'creation_key', gen_random_uuid(),
      'client_id', (v_client ->> 'client')::jsonb ->> 'id',
      'service', 'Contrato acima do limite',
      'total_value', '1000000000000.00',
      'contracted_at', v_today
    ));
    raise exception 'Contrato acima do limite por registro foi aceito.';
  exception when others then
    get stacked diagnostics v_state = returned_sqlstate;
    if v_state <> '22023' or sqlerrm <> 'Informe cliente, serviço, valor e data da contratação.' then raise; end if;
  end;
  for v_invalid_amount in select unnest(array[
    'abc', '1e3', 'NaN', 'Infinity', '1,23', '750.501', '-1.00'
  ]) loop
    begin
      perform public.create_contract(jsonb_build_object(
        'creation_key', gen_random_uuid(),
        'client_id', (v_client ->> 'client')::jsonb ->> 'id',
        'service', 'Contrato com valor textual inválido',
        'total_value', v_invalid_amount,
        'contracted_at', v_today
      ));
      raise exception 'Contrato com formato monetário inválido foi aceito.';
    exception when others then
      get stacked diagnostics v_state = returned_sqlstate;
      if v_state <> '22023' or sqlerrm <> 'Informe cliente, serviço, valor e data da contratação.' then raise; end if;
    end;
    begin
      perform public.record_payment(jsonb_build_object(
        'contract_id', v_contract_id, 'idempotency_key', gen_random_uuid(),
        'type', 'receipt', 'amount', v_invalid_amount, 'received_at', now(),
        'related_payment_id', null, 'allocations', '[]'::jsonb
      ));
      raise exception 'Pagamento com formato monetário inválido foi aceito.';
    exception when others then
      get stacked diagnostics v_state = returned_sqlstate;
      if v_state <> '22023' or sqlerrm <> 'Dados do pagamento inválidos.' then raise; end if;
    end;
    begin
      perform public.record_payment(jsonb_build_object(
        'contract_id', v_contract_id, 'idempotency_key', gen_random_uuid(),
        'type', 'receipt', 'amount', '1.00', 'received_at', now(),
        'related_payment_id', null,
        'allocations', jsonb_build_array(jsonb_build_object(
          'installment_id', gen_random_uuid(), 'amount', v_invalid_amount
        ))
      ));
      raise exception 'Alocação com formato monetário inválido foi aceita.';
    exception when others then
      get stacked diagnostics v_state = returned_sqlstate;
      if v_state <> '22023' or sqlerrm <> 'Alocação inválida.' then raise; end if;
    end;
    begin
      perform public.create_expense(jsonb_build_object(
        'description', 'Despesa com valor textual inválido',
        'amount', v_invalid_amount,
        'expense_date', v_today
      ));
      raise exception 'Despesa com formato monetário inválido foi aceita.';
    exception when others then
      get stacked diagnostics v_state = returned_sqlstate;
      if v_state <> '22023' or sqlerrm <> 'Informe descrição, valor e data da despesa.' then raise; end if;
    end;
  end loop;
  begin
    perform public.replace_contract_installments(v_contract_id, jsonb_build_array(
      jsonb_build_object('amount', '1000000000000.00', 'due_date', v_today + 1, 'notes', null)
    ));
    raise exception 'Parcela acima do limite por registro foi aceita.';
  exception when others then
    get stacked diagnostics v_state = returned_sqlstate;
    if v_state <> '22023' or sqlerrm <> 'Cada parcela exige valor positivo com duas casas e vencimento.' then raise; end if;
  end;
  perform public.replace_contract_installments(v_contract_id, jsonb_build_array(
    jsonb_build_object('amount', '999999999999.99', 'due_date', v_today + 1, 'notes', null)
  ));
  begin
    perform public.record_payment(jsonb_build_object(
      'contract_id', v_contract_id, 'idempotency_key', gen_random_uuid(),
      'type', 'receipt', 'amount', '1000000000000.00', 'received_at', now(),
      'related_payment_id', null, 'allocations', '[]'::jsonb
    ));
    raise exception 'Pagamento acima do limite por registro foi aceito.';
  exception when others then
    get stacked diagnostics v_state = returned_sqlstate;
    if v_state <> '22023' or sqlerrm <> 'Dados do pagamento inválidos.' then raise; end if;
  end;
  begin
    perform public.record_payment(jsonb_build_object(
      'contract_id', v_contract_id, 'idempotency_key', gen_random_uuid(),
      'type', 'receipt', 'amount', '999999999999.99', 'received_at', now(),
      'related_payment_id', null,
      'allocations', jsonb_build_array(jsonb_build_object(
        'installment_id', (select id from public.contract_installments where contract_id = v_contract_id),
        'amount', '1000000000000.00'
      ))
    ));
    raise exception 'Alocação acima do limite por registro foi aceita.';
  exception when others then
    get stacked diagnostics v_state = returned_sqlstate;
    if v_state <> '22023' or sqlerrm <> 'Alocação inválida.' then raise; end if;
  end;
  perform public.record_payment(jsonb_build_object(
    'contract_id', v_contract_id, 'idempotency_key', gen_random_uuid(),
    'type', 'receipt', 'amount', '999999999999.99', 'received_at', now(),
    'related_payment_id', null,
    'allocations', jsonb_build_array(jsonb_build_object(
      'installment_id', (select id from public.contract_installments where contract_id = v_contract_id),
      'amount', '999999999999.99'
    ))
  ));
  perform public.adjust_contract(v_contract_id, 999999999999.99);
  begin
    perform public.adjust_contract(v_contract_id, 1000000000000.00);
    raise exception 'Ajuste acima do limite por registro foi aceito.';
  exception when others then
    get stacked diagnostics v_state = returned_sqlstate;
    if v_state <> '22023' or sqlerrm <> 'Novo total inválido.' then raise; end if;
  end;

  v_expense_id := (public.create_expense(jsonb_build_object(
    'description', 'Despesa no limite',
    'category_id', null,
    'amount', '999999999999.99',
    'expense_date', v_today,
    'due_date', v_today + 1,
    'project_id', null,
    'contract_id', null,
    'notes', null
  )) ->> 'id')::uuid;
  perform public.update_expense(v_expense_id, jsonb_build_object(
    'description', 'Despesa no limite',
    'category_id', null,
    'amount', '999999999999.99',
    'expense_date', v_today,
    'due_date', v_today + 1,
    'project_id', null,
    'contract_id', null,
    'notes', null
  ));
  for v_invalid_amount in select unnest(array[
    'abc', '1e3', 'NaN', 'Infinity', '1,23', '750.501', '-1.00'
  ]) loop
    begin
      perform public.update_expense(v_expense_id, jsonb_build_object(
        'description', 'Despesa com valor textual inválido',
        'category_id', null,
        'amount', v_invalid_amount,
        'expense_date', v_today,
        'due_date', v_today + 1,
        'project_id', null,
        'contract_id', null,
        'notes', null
      ));
      raise exception 'Edição de despesa com formato monetário inválido foi aceita.';
    exception when others then
      get stacked diagnostics v_state = returned_sqlstate;
      if v_state <> '22023' or sqlerrm <> 'Informe descrição e valor válidos.' then raise; end if;
    end;
  end loop;
  begin
    perform public.create_expense(jsonb_build_object(
      'description', 'Despesa acima do limite',
      'amount', '1000000000000.00',
      'expense_date', v_today
    ));
    raise exception 'Despesa acima do limite por registro foi aceita.';
  exception when others then
    get stacked diagnostics v_state = returned_sqlstate;
    if v_state <> '22023' or sqlerrm <> 'Informe descrição, valor e data da despesa.' then raise; end if;
  end;
  begin
    perform public.update_expense(v_expense_id, jsonb_build_object(
      'description', 'Despesa acima do limite',
      'category_id', null,
      'amount', '1000000000000.00',
      'expense_date', v_today,
      'due_date', v_today + 1,
      'project_id', null,
      'contract_id', null,
      'notes', null
    ));
    raise exception 'Edição de despesa acima do limite por registro foi aceita.';
  exception when others then
    get stacked diagnostics v_state = returned_sqlstate;
    if v_state <> '22023' or sqlerrm <> 'Informe descrição e valor válidos.' then raise; end if;
  end;

  -- Noventa e um registros no limite excedem MAX_SAFE_INTEGER em centavos.
  for v_i in 2..91 loop
    v_contract_id := (public.create_contract(jsonb_build_object(
      'creation_key', gen_random_uuid(),
      'client_id', (v_client ->> 'client')::jsonb ->> 'id',
      'service', 'Contrato de agregação ' || v_i,
      'total_value', '999999999999.99',
      'contracted_at', v_today
    )) ->> 'id')::uuid;
    perform public.record_payment(jsonb_build_object(
      'contract_id', v_contract_id, 'idempotency_key', gen_random_uuid(),
      'type', 'receipt', 'amount', '999999999999.99', 'received_at', now(),
      'related_payment_id', null, 'allocations', '[]'::jsonb
    ));
  end loop;
  begin
    perform public.get_financial_summary(v_today, v_today + 1);
    raise exception 'Agregação real acima de MAX_SAFE_INTEGER foi aceita.';
  exception when others then
    get stacked diagnostics v_state = returned_sqlstate;
    if v_state <> '22023' or sqlerrm <> 'Valor financeiro excede o limite seguro de centavos.' then raise; end if;
  end;

  rollback to savepoint limits_case;
  release savepoint limits_case;

  rollback to savepoint aggregation_case;
  release savepoint aggregation_case;

  perform set_config('request.jwt.claim.sub', v_other::text, true);
  v_summary := public.get_financial_summary(v_today, v_today + 1);
  v_flow := public.get_cash_flow(v_today, v_today + 1, 'day');
  v_categories := public.get_expense_category_totals(v_today, v_today + 1);
  if v_summary is distinct from v_other_baseline then
    raise exception 'Resumo do segundo proprietário mudou após mutações do primeiro.';
  end if;
  if v_flow is distinct from v_other_baseline_flow then
    raise exception 'Fluxo de caixa do segundo proprietário mudou após mutações do primeiro.';
  end if;
  if v_categories is distinct from v_other_baseline_categories then
    raise exception 'Despesas por categoria do segundo proprietário mudaram após mutações do primeiro.';
  end if;
  reset role;

  select count(*) into v_count
  from pg_catalog.pg_proc p
  where p.oid in (
    'public.financial_to_cents(numeric)'::regprocedure,
    'public.get_financial_summary(date,date)'::regprocedure,
    'public.get_cash_flow(date,date,text)'::regprocedure,
    'public.get_expense_category_totals(date,date)'::regprocedure
  );
  if v_count <> 4 then
    raise exception 'Uma ou mais funções financeiras não estão presentes no catálogo.';
  end if;
  if exists (
    select 1
    from pg_catalog.pg_proc p
    where p.oid in (
      'public.financial_to_cents(numeric)'::regprocedure,
      'public.get_financial_summary(date,date)'::regprocedure,
      'public.get_cash_flow(date,date,text)'::regprocedure,
      'public.get_expense_category_totals(date,date)'::regprocedure
    ) and (
      p.prosecdef
      or p.proconfig is null
      or not exists (
        select 1 from unnest(p.proconfig) as config(value)
        where config.value in ('search_path=', 'search_path=""')
      )
      or not pg_catalog.has_function_privilege('authenticated', p.oid, 'EXECUTE')
      or pg_catalog.has_function_privilege('anon', p.oid, 'EXECUTE')
      or exists (
        select 1
        from pg_catalog.aclexplode(
          coalesce(p.proacl, pg_catalog.acldefault('f', p.proowner))
        ) as acl
        where acl.grantee = 0 and acl.privilege_type = 'EXECUTE'
      )
    )
  ) then
    raise exception 'ACL/search_path/security invoker das funções financeiras não corresponde ao contrato.';
  end if;

  select count(*) into v_count
  from pg_catalog.pg_class c
  where c.oid in (
    'public.contracts'::regclass,
    'public.contract_installments'::regclass,
    'public.financial_payments'::regclass,
    'public.financial_payment_allocations'::regclass,
    'public.financial_expenses'::regclass,
    'public.expense_categories'::regclass
  ) and c.relrowsecurity
    and exists (
      select 1
      from pg_catalog.pg_policy policy
      where policy.polrelid = c.oid
        and policy.polcmd in ('r', '*')
        and policy.polpermissive
        and policy.polqual is not null
        and lower(pg_catalog.pg_get_expr(policy.polqual, policy.polrelid)) like '%owner_id%'
        and lower(pg_catalog.pg_get_expr(policy.polqual, policy.polrelid)) like '%auth.uid()%'
        and (
          policy.polroles = '{0}'::oid[]
          or exists (
            select 1 from unnest(policy.polroles) as policy_role(role_oid)
            where pg_catalog.pg_has_role(current_user, policy_role.role_oid, 'USAGE')
          )
        )
    );
  if v_count <> 6 then
    raise exception 'RLS ou policy de leitura por proprietário está ausente em uma tabela financeira.';
  end if;

  select count(*) into v_count
  from pg_catalog.pg_index i
  where i.indisvalid
    and not i.indisunique
    and i.indnkeyatts = 2
    and (
      (
        i.indexrelid = 'public.financial_payments_owner_received_sp_idx'::regclass
        and i.indrelid = 'public.financial_payments'::regclass
        and i.indpred is null
        and regexp_replace(
          lower(pg_catalog.pg_get_indexdef(i.indexrelid)), '[[:space:]]+', ' ', 'g'
        ) ~ '^create index (public\.)?financial_payments_owner_received_sp_idx on public\.financial_payments using btree \(owner_id,[[:space:]]+\(+received_at at time zone ''america/sao_paulo''(::text)?\)+\)$'
      )
      or (
        i.indexrelid = 'public.financial_expenses_owner_paid_sp_idx'::regclass
        and i.indrelid = 'public.financial_expenses'::regclass
        and regexp_replace(
          lower(pg_catalog.pg_get_indexdef(i.indexrelid)), '[[:space:]]+', ' ', 'g'
        ) ~ '^create index (public\.)?financial_expenses_owner_paid_sp_idx on public\.financial_expenses using btree \(owner_id,[[:space:]]+\(+paid_at at time zone ''america/sao_paulo''(::text)?\)+\)[[:space:]]+where[[:space:]]+\(?status = ''paid''(::text)?\)?$'
      )
    );
  if v_count <> 2 then
    raise exception 'Definição completa de um índice financeiro de São Paulo está incorreta.';
  end if;

  raise notice 'Contrato SQL de resumo, caixa, vencimentos, limites e catálogo aprovado.';
end
$$;

create extension if not exists dblink;

do $$
declare
  v_conn text := 'finance_concurrency';
  v_owner uuid;
  v_today date := (now() at time zone 'America/Sao_Paulo')::date;
  v_client_id uuid;
  v_lead_id uuid;
  v_contract_id uuid;
  v_created_contract_id uuid;
  v_payment_contract_id uuid;
  v_adjust_contract_id uuid;
  v_adjust_payment_contract_id uuid;
  v_cancel_contract_id uuid;
  v_cancel_adjust_contract_id uuid;
  v_create_project_contract_id uuid;
  v_update_project_contract_id uuid;
  v_status_contract_id uuid;
  v_adjust_project_id uuid;
  v_update_project_id uuid;
  v_status_project_id uuid;
  v_installment_id uuid;
  v_creation_key uuid := gen_random_uuid();
  v_payment_key uuid := gen_random_uuid();
  v_base_payload jsonb;
  v_payload jsonb;
  v_client jsonb;
  v_project jsonb;
  v_created jsonb;
  v_repeat jsonb;
  v_payment jsonb;
  v_payment_repeat jsonb;
  v_result text;
  v_cleanup_sql text;
  v_user_cleanup_sql text := $cleanup$
    delete from auth.users where id = '00000000-0000-4000-8000-000000000101'::uuid;
  $cleanup$;
  v_setup_committed boolean := false;
  v_state text;
begin
  begin
    v_owner := '00000000-0000-4000-8000-000000000101'::uuid;
    perform dblink_connect(v_conn, format('dbname=%L user=%L', current_database(), current_user));
  perform dblink_exec(v_conn, $user$
    insert into auth.users (
      id, instance_id, aud, role, email, encrypted_password, email_confirmed_at,
      raw_app_meta_data, raw_user_meta_data, created_at, updated_at
    ) values (
      '00000000-0000-4000-8000-000000000101',
      '00000000-0000-0000-0000-000000000000',
      'authenticated', 'authenticated', 'finance-concurrency@example.test', '', now(),
      '{"provider":"email","providers":["email"]}'::jsonb,
      '{"full_name":"Finance Concurrency Synthetic"}'::jsonb, now(), now()
    ) on conflict (id) do nothing;
  $user$);

  -- Fixtures visíveis às duas sessões; a transação de locks abaixo não os cria.
    perform dblink_exec(v_conn, 'begin');
    perform dblink_exec(v_conn, 'set local role authenticated');
    perform dblink_exec(v_conn, format('select set_config(''request.jwt.claim.sub'', %L, true)', v_owner::text));
    v_payload := jsonb_build_object(
      'creation_key', gen_random_uuid(), 'name', 'Fixture de concorrência financeira',
      'service', 'Site', 'total_value', '1000.00', 'contracted_at', v_today
    );
    select dblink_eval(v_conn, 'select public.create_client(' || quote_literal(v_payload::text) || '::jsonb)') into v_result;
    v_client := v_result::jsonb;
    v_client_id := ((v_client ->> 'client')::jsonb ->> 'id')::uuid;
    v_contract_id := ((v_client ->> 'contract')::jsonb ->> 'id')::uuid;
    select dblink_eval(v_conn, format(
      'insert into public.leads (owner_id, name, status) values (%L::uuid, %L, %L) returning id',
      v_owner::text, 'Lead de concorrência de cliente', 'novo'
    )) into v_result;
    v_lead_id := v_result::uuid;
    v_base_payload := jsonb_build_object(
      'client_id', v_client_id, 'total_value', '1000.00', 'contracted_at', v_today
    );

    v_payload := v_base_payload || jsonb_build_object('creation_key', gen_random_uuid(), 'service', 'Contrato de pagamento');
    select dblink_eval(v_conn, 'select public.create_contract(' || quote_literal(v_payload::text) || '::jsonb)') into v_result;
    v_payment_contract_id := (v_result::jsonb ->> 'id')::uuid;
    v_payload := v_base_payload || jsonb_build_object('creation_key', gen_random_uuid(), 'service', 'Contrato de ajuste');
    select dblink_eval(v_conn, 'select public.create_contract(' || quote_literal(v_payload::text) || '::jsonb)') into v_result;
    v_adjust_contract_id := (v_result::jsonb ->> 'id')::uuid;
    v_payload := v_base_payload || jsonb_build_object('creation_key', gen_random_uuid(), 'service', 'Contrato de pagamento e ajuste');
    select dblink_eval(v_conn, 'select public.create_contract(' || quote_literal(v_payload::text) || '::jsonb)') into v_result;
    v_adjust_payment_contract_id := (v_result::jsonb ->> 'id')::uuid;
    v_payload := v_base_payload || jsonb_build_object('creation_key', gen_random_uuid(), 'service', 'Contrato do probe cancelamento');
    select dblink_eval(v_conn, 'select public.create_contract(' || quote_literal(v_payload::text) || '::jsonb)') into v_result;
    v_cancel_contract_id := (v_result::jsonb ->> 'id')::uuid;
    v_payload := v_base_payload || jsonb_build_object('creation_key', gen_random_uuid(), 'service', 'Contrato do probe ajuste sob cancelamento');
    select dblink_eval(v_conn, 'select public.create_contract(' || quote_literal(v_payload::text) || '::jsonb)') into v_result;
    v_cancel_adjust_contract_id := (v_result::jsonb ->> 'id')::uuid;

    v_payload := v_base_payload || jsonb_build_object('creation_key', gen_random_uuid(), 'service', 'Contrato do probe create_project');
    select dblink_eval(v_conn, 'select public.create_contract(' || quote_literal(v_payload::text) || '::jsonb)') into v_result;
    v_create_project_contract_id := (v_result::jsonb ->> 'id')::uuid;
    v_payload := v_base_payload || jsonb_build_object('creation_key', gen_random_uuid(), 'service', 'Contrato do probe update_project');
    select dblink_eval(v_conn, 'select public.create_contract(' || quote_literal(v_payload::text) || '::jsonb)') into v_result;
    v_update_project_contract_id := (v_result::jsonb ->> 'id')::uuid;
    v_payload := v_base_payload || jsonb_build_object('creation_key', gen_random_uuid(), 'service', 'Contrato do probe set_project_status');
    select dblink_eval(v_conn, 'select public.create_contract(' || quote_literal(v_payload::text) || '::jsonb)') into v_result;
    v_status_contract_id := (v_result::jsonb ->> 'id')::uuid;

    v_payload := jsonb_build_object(
      'client_id', v_client_id, 'contract_id', v_adjust_contract_id,
      'name', 'Projeto sob ajuste', 'service', 'Site', 'contracted_value', '100.00',
      'description', null, 'start_date', v_today, 'due_date', v_today + 7,
      'responsible_name', null, 'priority', 'medium'
    );
    select dblink_eval(v_conn, 'select public.create_project(' || quote_literal(v_payload::text) || '::jsonb)') into v_result;
    v_project := v_result::jsonb;
    v_adjust_project_id := (v_project ->> 'id')::uuid;

    v_payload := jsonb_build_object(
      'client_id', v_client_id, 'contract_id', v_update_project_contract_id,
      'name', 'Projeto editável sob lock', 'service', 'Site', 'contracted_value', '100.00',
      'description', null, 'start_date', v_today, 'due_date', v_today + 7,
      'responsible_name', null, 'priority', 'medium'
    );
    select dblink_eval(v_conn, 'select public.create_project(' || quote_literal(v_payload::text) || '::jsonb)') into v_result;
    v_project := v_result::jsonb;
    v_update_project_id := (v_project ->> 'id')::uuid;

    v_payload := jsonb_build_object(
      'client_id', v_client_id, 'contract_id', v_status_contract_id,
      'name', 'Projeto de status sob lock', 'service', 'Site', 'contracted_value', '100.00',
      'description', null, 'start_date', v_today, 'due_date', v_today + 7,
      'responsible_name', null, 'priority', 'medium'
    );
    select dblink_eval(v_conn, 'select public.create_project(' || quote_literal(v_payload::text) || '::jsonb)') into v_result;
    v_project := v_result::jsonb;
    v_status_project_id := (v_project ->> 'id')::uuid;

    v_payload := jsonb_build_array(
      jsonb_build_object('amount', '600.00', 'due_date', v_today + 7, 'notes', null),
      jsonb_build_object('amount', '400.00', 'due_date', v_today + 30, 'notes', null)
    );
    perform dblink_exec(v_conn, 'select public.replace_contract_installments('
      || quote_literal(v_contract_id::text) || '::uuid, ' || quote_literal(v_payload::text) || '::jsonb)');
    select dblink_eval(v_conn, 'select id from public.contract_installments where contract_id = '
      || quote_literal(v_contract_id::text) || '::uuid order by position limit 1') into v_result;
    v_installment_id := v_result::uuid;

    v_cleanup_sql := format($cleanup$
      begin;
      delete from public.financial_payment_allocations a
        using public.financial_payments p, public.contracts c
        where a.payment_id = p.id and p.contract_id = c.id and c.client_id = %1$L::uuid;
      delete from public.financial_payments p
        using public.contracts c
        where p.contract_id = c.id and c.client_id = %1$L::uuid;
      delete from public.client_activities where client_id = %1$L::uuid;
      delete from public.project_revisions where project_id in (select id from public.projects where client_id = %1$L::uuid);
      delete from public.project_tasks where project_id in (select id from public.projects where client_id = %1$L::uuid);
      delete from public.projects where client_id = %1$L::uuid;
      delete from public.leads where id = %2$L::uuid;
      delete from public.contract_installments i
        using public.contracts c
        where i.contract_id = c.id and c.client_id = %1$L::uuid;
      delete from public.contracts where client_id = %1$L::uuid;
      delete from public.clients where id = %1$L::uuid;
      commit;
    $cleanup$, v_client_id::text, v_lead_id::text);
    perform dblink_exec(v_conn, 'commit');
    v_setup_committed := true;

    -- Uma transação remota mantém todos os locks conflitantes até o fim dos probes.
    perform dblink_exec(v_conn, 'begin');
    perform dblink_exec(v_conn, 'set local role authenticated');
    perform dblink_exec(v_conn, format('select set_config(''request.jwt.claim.sub'', %L, true)', v_owner::text));
    v_payload := jsonb_build_object(
      'creation_key', gen_random_uuid(), 'name', 'Cliente que mantém a advisory',
      'service', 'Site', 'total_value', '100.00', 'contracted_at', v_today
    );
    perform dblink_exec(v_conn, 'select public.create_client(' || quote_literal(v_payload::text) || '::jsonb)');
    v_payload := v_base_payload || jsonb_build_object('creation_key', v_creation_key, 'service', 'Contrato idempotente');
    select dblink_eval(v_conn, 'select public.create_contract(' || quote_literal(v_payload::text) || '::jsonb)') into v_result;
    v_created := v_result::jsonb;
    v_created_contract_id := (v_created ->> 'id')::uuid;

    v_payload := jsonb_build_object(
      'contract_id', v_payment_contract_id, 'idempotency_key', v_payment_key,
      'type', 'receipt', 'amount', '100.00', 'received_at', now(),
      'payment_method', 'pix', 'notes', 'Primeiro payload', 'related_payment_id', null,
      'allocations', '[]'::jsonb
    );
    select dblink_eval(v_conn, 'select public.record_payment(' || quote_literal(v_payload::text) || '::jsonb)') into v_result;
    v_payment := v_result::jsonb;
    v_payload := jsonb_build_array(
      jsonb_build_object('amount', '600.00', 'due_date', v_today + 7, 'notes', null),
      jsonb_build_object('amount', '400.00', 'due_date', v_today + 30, 'notes', null)
    );
    perform dblink_exec(v_conn, 'select public.replace_contract_installments('
      || quote_literal(v_contract_id::text) || '::uuid, ' || quote_literal(v_payload::text) || '::jsonb)');
    perform dblink_exec(v_conn, format('select public.adjust_contract(%L::uuid, 900.00)', v_adjust_contract_id::text));

    -- Cada RPC de projeto mantém a advisory do seu contrato na transação remota.
    v_payload := jsonb_build_object(
      'client_id', v_client_id, 'contract_id', v_create_project_contract_id,
      'name', 'Projeto criado sob lock', 'service', 'Site', 'contracted_value', '100.00',
      'description', null, 'start_date', v_today, 'due_date', v_today + 7,
      'responsible_name', null, 'priority', 'medium'
    );
    perform dblink_exec(v_conn, 'select public.create_project(' || quote_literal(v_payload::text) || '::jsonb)');
    v_payload := jsonb_build_object(
      'name', 'Projeto atualizado sob lock', 'service', 'Consultoria', 'contracted_value', '100.00',
      'description', null, 'start_date', v_today, 'due_date', v_today + 7,
      'responsible_name', null, 'priority', 'high'
    );
    perform dblink_exec(v_conn, 'select public.update_project('
      || quote_literal(v_update_project_id::text) || '::uuid, '
      || quote_literal(v_payload::text) || '::jsonb)');
    perform dblink_exec(v_conn, format(
      'select public.set_project_status(%L::uuid, ''cancelled'')', v_status_project_id::text
    ));

    v_payload := jsonb_build_object(
      'contract_id', v_adjust_payment_contract_id, 'idempotency_key', gen_random_uuid(),
      'type', 'receipt', 'amount', '100.00', 'received_at', now(),
      'payment_method', 'pix', 'notes', null, 'related_payment_id', null,
      'allocations', '[]'::jsonb
    );
    perform dblink_exec(v_conn, 'select public.record_payment(' || quote_literal(v_payload::text) || '::jsonb)');

    perform set_config('request.jwt.claim.sub', v_owner::text, true);
    set local role authenticated;
    set local lock_timeout = '1s';

    begin
      perform public.create_client(jsonb_build_object(
        'creation_key', gen_random_uuid(), 'name', 'Probe de create_client',
        'service', 'Site', 'total_value', '100.00', 'contracted_at', v_today
      ));
      raise exception 'create_client ignorou a advisory :clients.';
    exception when others then
      get stacked diagnostics v_state = returned_sqlstate;
      if v_state <> '55P03' then raise; end if;
    end;

    begin
      perform public.update_client(v_client_id, jsonb_build_object(
        'contract_id', v_contract_id, 'name', 'Probe de update_client',
        'service', 'Site', 'total_value', '1000.00', 'contracted_at', v_today
      ));
      raise exception 'update_client ignorou a advisory :clients.';
    exception when others then
      get stacked diagnostics v_state = returned_sqlstate;
      if v_state <> '55P03' then raise; end if;
    end;

    begin
      perform public.record_payment(jsonb_build_object(
        'contract_id', v_payment_contract_id, 'idempotency_key', gen_random_uuid(),
        'type', 'receipt', 'amount', '100.00', 'received_at', now(),
        'payment_method', 'pix', 'notes', null, 'related_payment_id', null,
        'allocations', '[]'::jsonb
      ));
      raise exception 'record_payment ignorou a advisory :clients.';
    exception when others then
      get stacked diagnostics v_state = returned_sqlstate;
      if v_state <> '55P03' then raise; end if;
    end;

    begin
      perform public.archive_client(v_client_id);
      raise exception 'archive_client ignorou a advisory :clients.';
    exception when others then
      get stacked diagnostics v_state = returned_sqlstate;
      if v_state <> '55P03' then raise; end if;
    end;

    begin
      perform public.convert_lead_to_client(v_lead_id, 'Site', 100.00, v_today);
      raise exception 'convert_lead_to_client ignorou a advisory :clients.';
    exception when others then
      get stacked diagnostics v_state = returned_sqlstate;
      if v_state <> '55P03' then raise; end if;
    end;

    begin
      perform public.create_contract(v_base_payload || jsonb_build_object(
        'creation_key', v_creation_key, 'service', 'Payload concorrente', 'total_value', '2000.00'
      ));
      raise exception 'create_contract com a mesma creation_key não serializou.';
    exception when others then
      get stacked diagnostics v_state = returned_sqlstate;
      if v_state <> '55P03' then raise; end if;
    end;

    begin
      perform public.record_payment(jsonb_build_object(
        'contract_id', v_payment_contract_id, 'idempotency_key', v_payment_key,
        'type', 'receipt', 'amount', '200.00', 'received_at', now(),
        'payment_method', 'cartao', 'notes', 'Segundo payload', 'related_payment_id', null,
        'allocations', '[]'::jsonb
      ));
      raise exception 'record_payment com a mesma idempotency_key não serializou.';
    exception when others then
      get stacked diagnostics v_state = returned_sqlstate;
      if v_state <> '55P03' then raise; end if;
    end;

    begin
      perform public.replace_contract_installments(v_payment_contract_id, jsonb_build_array(
        jsonb_build_object('amount', '1000.00', 'due_date', v_today + 30, 'notes', null)
      ));
      raise exception 'replace_contract_installments ignorou o lock de record_payment.';
    exception when others then
      get stacked diagnostics v_state = returned_sqlstate;
      if v_state <> '55P03' then raise; end if;
    end;

    begin
      perform public.adjust_contract(v_adjust_payment_contract_id, 900.00);
      raise exception 'adjust_contract ignorou o lock de record_payment.';
    exception when others then
      get stacked diagnostics v_state = returned_sqlstate;
      if v_state <> '55P03' then raise; end if;
    end;

    -- Probes bidirecionais: 55P03 é o resultado esperado; 40P01 é falha.
    begin
      perform public.create_project(jsonb_build_object(
        'client_id', v_client_id, 'contract_id', v_adjust_contract_id,
        'name', 'Probe create_project sob adjust_contract', 'service', 'Site',
        'contracted_value', '100.00', 'description', null,
        'start_date', v_today, 'due_date', v_today + 7,
        'responsible_name', null, 'priority', 'medium'
      ));
      raise exception 'create_project ignorou a advisory de adjust_contract.';
    exception when others then
      get stacked diagnostics v_state = returned_sqlstate;
      if v_state <> '55P03' then raise; end if;
    end;

    begin
      perform public.adjust_contract(v_create_project_contract_id, 900.00);
      raise exception 'adjust_contract ignorou a advisory de create_project.';
    exception when others then
      get stacked diagnostics v_state = returned_sqlstate;
      if v_state <> '55P03' then raise; end if;
    end;

    begin
      perform public.update_project(v_adjust_project_id, jsonb_build_object(
        'name', 'Probe update_project sob adjust_contract', 'service', 'Site',
        'contracted_value', '100.00', 'description', null,
        'start_date', v_today, 'due_date', v_today + 7,
        'responsible_name', null, 'priority', 'medium'
      ));
      raise exception 'update_project ignorou a advisory de adjust_contract.';
    exception when others then
      get stacked diagnostics v_state = returned_sqlstate;
      if v_state <> '55P03' then raise; end if;
    end;

    begin
      perform public.adjust_contract(v_update_project_contract_id, 900.00);
      raise exception 'adjust_contract ignorou a advisory de update_project.';
    exception when others then
      get stacked diagnostics v_state = returned_sqlstate;
      if v_state <> '55P03' then raise; end if;
    end;

    begin
      perform public.set_project_status(v_adjust_project_id, 'cancelled');
      raise exception 'set_project_status ignorou a advisory de adjust_contract.';
    exception when others then
      get stacked diagnostics v_state = returned_sqlstate;
      if v_state <> '55P03' then raise; end if;
    end;

    begin
      perform public.adjust_contract(v_status_contract_id, 900.00);
      raise exception 'adjust_contract ignorou a advisory de set_project_status.';
    exception when others then
      get stacked diagnostics v_state = returned_sqlstate;
      if v_state <> '55P03' then raise; end if;
    end;

    reset role;
    set local lock_timeout = 0;

    -- Repetições na sessão vencedora devem devolver o mesmo registro, sem duplicar evento.
    v_payload := v_base_payload || jsonb_build_object('creation_key', v_creation_key, 'service', 'Payload repetido');
    select dblink_eval(v_conn, 'select public.create_contract(' || quote_literal(v_payload::text) || '::jsonb)') into v_result;
    v_repeat := v_result::jsonb;
    if (v_repeat ->> 'id') is distinct from (v_created ->> 'id')
      or (v_repeat ->> 'service') is distinct from (v_created ->> 'service') then
      raise exception 'create_contract não preservou o vencedor da mesma creation_key.';
    end if;
    v_payload := jsonb_build_object(
      'contract_id', v_payment_contract_id, 'idempotency_key', v_payment_key,
      'type', 'receipt', 'amount', '200.00', 'received_at', now(),
      'payment_method', 'cartao', 'notes', 'Payload repetido', 'related_payment_id', null,
      'allocations', '[]'::jsonb
    );
    select dblink_eval(v_conn, 'select public.record_payment(' || quote_literal(v_payload::text) || '::jsonb)') into v_result;
    v_payment_repeat := v_result::jsonb;
    if (v_payment_repeat ->> 'id') is distinct from (v_payment ->> 'id')
      or (v_payment_repeat ->> 'already_existed') is distinct from 'true'
      or (v_payment_repeat ->> 'amount') is distinct from (v_payment ->> 'amount') then
      raise exception 'record_payment não preservou o vencedor da mesma idempotency_key.';
    end if;
    select dblink_eval(v_conn, format(
      'select count(*) from public.financial_payments where contract_id = %L::uuid and idempotency_key = %L::uuid',
      v_payment_contract_id::text, v_payment_key::text
    )) into v_result;
    if v_result <> '1' then raise exception 'Pagamento duplicado na sessão vencedora.'; end if;
    select dblink_eval(v_conn, format(
      'select count(*) from public.client_activities where contract_id = %L::uuid and metadata ->> ''payment_id'' = %L',
      v_payment_contract_id::text, (v_payment ->> 'id')
    )) into v_result;
    if v_result <> '1' then raise exception 'Evento financeiro duplicado na sessão vencedora.'; end if;

    -- O primeiro rollback encerra a transação longa; cada sessão seguinte isola um lock.
    -- O lock de linha é obtido pelo usuário do harness antes de assumir authenticated,
    -- pois a role possui apenas SELECT; o probe local sempre executa como authenticated.
    perform dblink_exec(v_conn, 'rollback');
    perform dblink_exec(v_conn, 'begin');
    -- FOR NO KEY UPDATE não conflita com KEY SHARE das FKs; assim não mascara o lock da RPC.
    perform dblink_exec(v_conn, format(
      'select id from public.contract_installments where id = %L::uuid for no key update',
      v_installment_id::text
    ));
    perform dblink_exec(v_conn, 'set local role authenticated');
    perform dblink_exec(v_conn, format('select set_config(''request.jwt.claim.sub'', %L, true)', v_owner::text));
    select dblink_eval(v_conn, 'select count(*) from pg_catalog.pg_locks'
      || ' where pid = pg_catalog.pg_backend_pid() and locktype = ''advisory'' and granted') into v_result;
    if v_result <> '0' then
      raise exception 'O probe isolado de parcela mantém advisories além de zero.';
    end if;

    perform set_config('request.jwt.claim.sub', v_owner::text, true);
    set local role authenticated;
    set local lock_timeout = '1s';
    begin
      perform public.record_payment(jsonb_build_object(
        'contract_id', v_contract_id, 'idempotency_key', gen_random_uuid(),
        'type', 'receipt', 'amount', '100.00', 'received_at', now(),
        'payment_method', 'pix', 'notes', null, 'related_payment_id', null,
        'allocations', jsonb_build_array(
          jsonb_build_object('installment_id', v_installment_id, 'amount', '100.00')
        )
      ));
      raise exception 'record_payment ignorou o lock isolado da parcela.';
    exception when others then
      get stacked diagnostics v_state = returned_sqlstate;
      if v_state <> '55P03' then raise; end if;
    end;
    reset role;
    set local lock_timeout = 0;

    perform dblink_exec(v_conn, 'rollback');
    perform dblink_exec(v_conn, 'begin');
    perform dblink_exec(v_conn, 'set local role authenticated');
    perform dblink_exec(v_conn, format('select set_config(''request.jwt.claim.sub'', %L, true)', v_owner::text));
    perform dblink_exec(v_conn, 'select pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('
      || quote_literal(v_owner::text || ':contract:' || v_adjust_contract_id::text) || ', 0))');
    select dblink_eval(v_conn, 'select count(*) from pg_catalog.pg_locks'
      || ' where pid = pg_catalog.pg_backend_pid() and locktype = ''advisory'' and granted') into v_result;
    if v_result <> '1' then
      raise exception 'O probe isolado de adjust_contract mantém advisories além de :contract:<id>.';
    end if;

    perform set_config('request.jwt.claim.sub', v_owner::text, true);
    set local role authenticated;
    set local lock_timeout = '1s';
    begin
      perform public.record_payment(jsonb_build_object(
        'contract_id', v_adjust_contract_id, 'idempotency_key', gen_random_uuid(),
        'type', 'receipt', 'amount', '100.00', 'received_at', now(),
        'payment_method', 'pix', 'notes', null, 'related_payment_id', null,
        'allocations', '[]'::jsonb
      ));
      raise exception 'record_payment ignorou a advisory isolada de adjust_contract.';
    exception when others then
      get stacked diagnostics v_state = returned_sqlstate;
      if v_state <> '55P03' then raise; end if;
    end;
    reset role;
    set local lock_timeout = 0;

    perform dblink_exec(v_conn, 'rollback');
    perform dblink_exec(v_conn, 'begin');
    -- FOR NO KEY UPDATE não conflita com KEY SHARE das FKs; assim não mascara o lock da RPC.
    perform dblink_exec(v_conn, format(
      'select id from public.contracts where id = %L::uuid for no key update',
      v_contract_id::text
    ));
    perform dblink_exec(v_conn, 'set local role authenticated');
    perform dblink_exec(v_conn, format('select set_config(''request.jwt.claim.sub'', %L, true)', v_owner::text));
    select dblink_eval(v_conn, 'select count(*) from pg_catalog.pg_locks'
      || ' where pid = pg_catalog.pg_backend_pid() and locktype = ''advisory'' and granted') into v_result;
    if v_result <> '0' then
      raise exception 'O probe isolado de contrato mantém advisories além de zero.';
    end if;

    perform set_config('request.jwt.claim.sub', v_owner::text, true);
    set local role authenticated;
    set local lock_timeout = '1s';
    begin
      perform public.record_payment(jsonb_build_object(
        'contract_id', v_contract_id, 'idempotency_key', gen_random_uuid(),
        'type', 'receipt', 'amount', '100.00', 'received_at', now(),
        'payment_method', 'pix', 'notes', null, 'related_payment_id', null,
        'allocations', jsonb_build_array(
          jsonb_build_object('installment_id', v_installment_id, 'amount', '100.00')
        )
      ));
      raise exception 'record_payment ignorou o lock isolado do contrato.';
    exception when others then
      get stacked diagnostics v_state = returned_sqlstate;
      if v_state <> '55P03' then raise; end if;
    end;
    reset role;
    set local lock_timeout = 0;

    -- Encerra a transação anterior e isola uma única advisory :contract:<id>.
    -- Não há :clients nem lock de linha nesta sessão remota.
    perform dblink_exec(v_conn, 'rollback');
    perform dblink_exec(v_conn, 'begin');
    perform dblink_exec(v_conn, 'set local role authenticated');
    perform dblink_exec(v_conn, format('select set_config(''request.jwt.claim.sub'', %L, true)', v_owner::text));
    perform dblink_exec(v_conn, 'select pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('
      || quote_literal(v_owner::text || ':contract:' || v_contract_id::text) || ', 0))');
    select dblink_eval(v_conn, 'select count(*) from pg_catalog.pg_locks'
      || ' where pid = pg_catalog.pg_backend_pid() and locktype = ''advisory'' and granted') into v_result;
    if v_result <> '1' then
      raise exception 'O probe isolado de update_client mantém advisories além de :contract:<id>.';
    end if;

    perform set_config('request.jwt.claim.sub', v_owner::text, true);
    set local role authenticated;
    set local lock_timeout = '1s';
    begin
      perform public.update_client(v_client_id, jsonb_build_object(
        'contract_id', v_contract_id, 'name', 'Probe isolado de update_client',
        'service', 'Site', 'total_value', '1000.00', 'contracted_at', v_today
      ));
      raise exception 'update_client ignorou a advisory isolada :contract:<id>.';
    exception when others then
      get stacked diagnostics v_state = returned_sqlstate;
      if v_state <> '55P03' then raise; end if;
    end;
    reset role;
    set local lock_timeout = 0;

    -- Cancelamento ↔ ajuste: cada sessão remota mantém somente a advisory do contrato.
    perform dblink_exec(v_conn, 'rollback');
    perform dblink_exec(v_conn, 'begin');
    perform dblink_exec(v_conn, 'set local role authenticated');
    perform dblink_exec(v_conn, format('select set_config(''request.jwt.claim.sub'', %L, true)', v_owner::text));
    perform dblink_exec(v_conn, 'select pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('
      || quote_literal(v_owner::text || ':contract:' || v_cancel_contract_id::text) || ', 0))');
    select dblink_eval(v_conn, 'select count(*) from pg_catalog.pg_locks'
      || ' where pid = pg_catalog.pg_backend_pid() and locktype = ''advisory'' and granted') into v_result;
    if v_result <> '1' then raise exception 'O probe de ajuste sob cancelamento mantém locks extras.'; end if;
    perform set_config('request.jwt.claim.sub', v_owner::text, true);
    set local role authenticated;
    set local lock_timeout = '1s';
    begin
      perform public.adjust_contract(v_cancel_contract_id, 900.00);
      raise exception 'adjust_contract ignorou a advisory isolada de cancel_contract.';
    exception when others then
      get stacked diagnostics v_state = returned_sqlstate;
      if v_state <> '55P03' then raise; end if;
    end;
    reset role;
    set local lock_timeout = 0;

    perform dblink_exec(v_conn, 'rollback');
    perform dblink_exec(v_conn, 'begin');
    perform dblink_exec(v_conn, 'set local role authenticated');
    perform dblink_exec(v_conn, format('select set_config(''request.jwt.claim.sub'', %L, true)', v_owner::text));
    perform dblink_exec(v_conn, 'select pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('
      || quote_literal(v_owner::text || ':contract:' || v_cancel_adjust_contract_id::text) || ', 0))');
    select dblink_eval(v_conn, 'select count(*) from pg_catalog.pg_locks'
      || ' where pid = pg_catalog.pg_backend_pid() and locktype = ''advisory'' and granted') into v_result;
    if v_result <> '1' then raise exception 'O probe de cancelamento sob ajuste mantém locks extras.'; end if;
    perform set_config('request.jwt.claim.sub', v_owner::text, true);
    set local role authenticated;
    set local lock_timeout = '1s';
    begin
      perform public.cancel_contract(v_cancel_adjust_contract_id);
      raise exception 'cancel_contract ignorou a advisory isolada de adjust_contract.';
    exception when others then
      get stacked diagnostics v_state = returned_sqlstate;
      if v_state <> '55P03' then raise; end if;
    end;
    reset role;
    set local lock_timeout = 0;
    perform dblink_exec(v_conn, 'rollback');
  exception when others then
    if v_conn = any(dblink_get_connections()) then
      begin
        perform dblink_exec(v_conn, 'rollback');
      exception when others then
        raise notice 'Falha no rollback dblink: %', sqlerrm;
      end;
      if v_setup_committed and v_cleanup_sql is not null then
        begin
          perform dblink_exec(v_conn, v_cleanup_sql);
        exception when others then
          raise notice 'Falha no cleanup dblink: %', sqlerrm;
        end;
      end if;
      begin
        perform dblink_exec(v_conn, v_user_cleanup_sql);
      exception when others then
        raise notice 'Falha no cleanup do usuário sintético: %', sqlerrm;
      end;
      begin
        perform dblink_disconnect(v_conn);
      exception when others then
        raise notice 'Falha no disconnect dblink: %', sqlerrm;
      end;
    end if;
    raise;
  end;

  if v_conn = any(dblink_get_connections()) then
    perform dblink_exec(v_conn, 'rollback');
    if v_setup_committed and v_cleanup_sql is not null then
      perform dblink_exec(v_conn, v_cleanup_sql);
    end if;
    perform dblink_exec(v_conn, v_user_cleanup_sql);
    perform dblink_disconnect(v_conn);
  end if;
  if exists (select 1 from public.clients where id = v_client_id) then
    raise exception 'Cleanup normal deixou cliente sintético.';
  end if;
  if exists (
    select 1 from auth.users where id = '00000000-0000-4000-8000-000000000101'::uuid
  ) then
    raise exception 'Cleanup normal deixou usuário sintético.';
  end if;
  raise notice 'Concorrência de clientes, update_client, creation_key, idempotency_key, locks cliente/contrato/parcela/pagamento, cancelamento/ajuste e ajuste/projetos aprovada.';
end
$$;

create extension if not exists dblink;

do $$
declare
  v_conn text := 'finance_project_expense';
  v_owner uuid;
  v_today date := (now() at time zone 'America/Sao_Paulo')::date;
  v_client_id uuid;
  v_contract_id uuid;
  v_project_id uuid;
  v_payload jsonb;
  v_client jsonb;
  v_project jsonb;
  v_expense jsonb;
  v_direct_expense_id uuid;
  v_result text;
  v_cleanup_sql text;
  v_user_cleanup_sql text := $cleanup$
    delete from auth.users where id = '00000000-0000-4000-8000-000000000201'::uuid;
  $cleanup$;
  v_setup_committed boolean := false;
  v_state text;
begin
  begin
    v_owner := '00000000-0000-4000-8000-000000000201'::uuid;
    perform dblink_connect(v_conn, format('dbname=%L user=%L', current_database(), current_user));
    perform dblink_exec(v_conn, $user$
      insert into auth.users (
        id, instance_id, aud, role, email, encrypted_password, email_confirmed_at,
        raw_app_meta_data, raw_user_meta_data, created_at, updated_at
      ) values (
        '00000000-0000-4000-8000-000000000201',
        '00000000-0000-0000-0000-000000000000',
        'authenticated', 'authenticated', 'finance-project-expense@example.test', '', now(),
        '{"provider":"email","providers":["email"]}'::jsonb,
        '{"full_name":"Finance Project Expense Synthetic"}'::jsonb, now(), now()
      ) on conflict (id) do nothing;
    $user$);

    perform dblink_exec(v_conn, 'begin');
    perform dblink_exec(v_conn, 'set local role authenticated');
    perform dblink_exec(v_conn, format('select set_config(''request.jwt.claim.sub'', %L, true)', v_owner::text));
    v_payload := jsonb_build_object(
      'creation_key', gen_random_uuid(), 'name', 'Fixture de lock projeto/despesa',
      'service', 'Site', 'total_value', '1000.00', 'contracted_at', v_today
    );
    select dblink_eval(v_conn, 'select public.create_client(' || quote_literal(v_payload::text) || '::jsonb)') into v_result;
    v_client := v_result::jsonb;
    v_client_id := ((v_client ->> 'client')::jsonb ->> 'id')::uuid;
    v_contract_id := ((v_client ->> 'contract')::jsonb ->> 'id')::uuid;
    v_payload := jsonb_build_object(
      'client_id', v_client_id, 'contract_id', v_contract_id,
      'name', 'Projeto do teste de lock', 'service', 'Site', 'contracted_value', '800.00',
      'description', null, 'start_date', v_today, 'due_date', v_today + 7,
      'responsible_name', null, 'priority', 'medium'
    );
    select dblink_eval(v_conn, 'select public.create_project(' || quote_literal(v_payload::text) || '::jsonb)') into v_result;
    v_project := v_result::jsonb;
    v_project_id := (v_project ->> 'id')::uuid;

    v_cleanup_sql := format($cleanup$
      begin;
      delete from public.financial_expenses
        where project_id in (select id from public.projects where client_id = %1$L::uuid)
           or contract_id in (select id from public.contracts where client_id = %1$L::uuid);
      delete from public.project_revisions where project_id in (select id from public.projects where client_id = %1$L::uuid);
      delete from public.project_tasks where project_id in (select id from public.projects where client_id = %1$L::uuid);
      delete from public.client_activities where client_id = %1$L::uuid;
      delete from public.projects where client_id = %1$L::uuid;
      delete from public.contract_installments i
        using public.contracts c
        where i.contract_id = c.id and c.client_id = %1$L::uuid;
      delete from public.contracts where client_id = %1$L::uuid;
      delete from public.clients where id = %1$L::uuid;
      commit;
    $cleanup$, v_client_id::text);
    perform dblink_exec(v_conn, 'commit');
    v_setup_committed := true;

    -- A. Advisories isoladas de create_expense: somente 55P03 pode aprovar cada probe.
    v_payload := jsonb_build_object(
      'description', 'Despesa sob advisory isolada', 'category_id', null,
      'amount', '10.00', 'expense_date', v_today, 'due_date', null,
      'project_id', v_project_id, 'contract_id', v_contract_id, 'notes', null
    );

    perform dblink_exec(v_conn, 'begin');
    perform dblink_exec(v_conn, 'select pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('
      || quote_literal(v_owner::text || ':clients') || ', 0))');
    select dblink_eval(v_conn, 'select count(*) from pg_catalog.pg_locks'
      || ' where pid = pg_catalog.pg_backend_pid() and locktype = ''advisory'' and granted') into v_result;
    if v_result <> '1' then raise exception 'O probe de advisory de cliente mantém locks extras.'; end if;
    perform set_config('request.jwt.claim.sub', v_owner::text, true);
    set local role authenticated;
    set local lock_timeout = '1s';
    begin
      perform public.create_expense(v_payload);
      raise exception 'create_expense ignorou a advisory isolada de cliente.';
    exception when others then
      get stacked diagnostics v_state = returned_sqlstate;
      if v_state <> '55P03' then
        reset role;
        set local lock_timeout = 0;
        raise;
      end if;
    end;
    reset role;
    set local lock_timeout = 0;
    perform dblink_exec(v_conn, 'rollback');

    perform dblink_exec(v_conn, 'begin');
    perform dblink_exec(v_conn, 'select pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('
      || quote_literal(v_owner::text || ':contract:' || v_contract_id::text) || ', 0))');
    select dblink_eval(v_conn, 'select count(*) from pg_catalog.pg_locks'
      || ' where pid = pg_catalog.pg_backend_pid() and locktype = ''advisory'' and granted') into v_result;
    if v_result <> '1' then raise exception 'O probe de advisory de contrato mantém locks extras.'; end if;
    perform set_config('request.jwt.claim.sub', v_owner::text, true);
    set local role authenticated;
    set local lock_timeout = '1s';
    begin
      perform public.create_expense(v_payload);
      raise exception 'create_expense ignorou a advisory isolada de contrato.';
    exception when others then
      get stacked diagnostics v_state = returned_sqlstate;
      if v_state <> '55P03' then
        reset role;
        set local lock_timeout = 0;
        raise;
      end if;
    end;
    reset role;
    set local lock_timeout = 0;
    perform dblink_exec(v_conn, 'rollback');

    -- B. FKs diretas de financial_expenses, sem atividades e em casos separados.
    -- Direto: FOR UPDATE remoto ↔ KEY SHARE da FK; inverso: KEY SHARE local ↔ FOR UPDATE funcional da RPC.
    -- B1. Somente project_id: lock remoto direto e KEY SHARE local na direção inversa.
    perform dblink_exec(v_conn, 'rollback');
    perform dblink_exec(v_conn, 'begin');
    perform dblink_exec(v_conn, format(
      'select id from public.projects where id = %L::uuid and owner_id = %L::uuid for update',
      v_project_id::text, v_owner::text
    ));
    set local lock_timeout = '1s';
    begin
      insert into public.financial_expenses (
        owner_id, description, amount, expense_date, project_id, contract_id
      ) values (
        v_owner, 'FK direta somente de projeto', 10.00, v_today, v_project_id, null
      );
      raise exception 'A FK direta de projeto não bloqueou contra FOR UPDATE.';
    exception when others then
      get stacked diagnostics v_state = returned_sqlstate;
      if v_state <> '55P03' then
        set local lock_timeout = 0;
        raise;
      end if;
    end;
    set local lock_timeout = 0;
    perform dblink_exec(v_conn, 'rollback');

    insert into public.financial_expenses (
      owner_id, description, amount, expense_date, project_id, contract_id
    ) values (
      v_owner, 'FK inversa somente de projeto', 10.00, v_today, v_project_id, null
    ) returning id into v_direct_expense_id;
    perform dblink_exec(v_conn, 'begin');
    perform dblink_exec(v_conn, 'set local role authenticated');
    perform dblink_exec(v_conn, format('select set_config(''request.jwt.claim.sub'', %L, true)', v_owner::text));
    perform dblink_exec(v_conn, 'set local lock_timeout = ''1s''');
    begin
      perform dblink_exec(v_conn, format(
        'select public.set_project_status(%L::uuid, ''cancelled'')', v_project_id::text
      ));
      raise exception 'set_project_status ignorou a FK direta de projeto.';
    exception when others then
      get stacked diagnostics v_state = returned_sqlstate;
      if v_state <> '55P03' then raise; end if;
    end;
    perform dblink_exec(v_conn, 'rollback');
    delete from public.financial_expenses where id = v_direct_expense_id;
    if not found then raise exception 'A fixture da FK inversa de projeto não foi removida.'; end if;

    -- B2. Somente contract_id: lock remoto direto e KEY SHARE local na direção inversa.
    perform dblink_exec(v_conn, 'rollback');
    perform dblink_exec(v_conn, 'begin');
    perform dblink_exec(v_conn, format(
      'select id from public.contracts where id = %L::uuid and owner_id = %L::uuid for update',
      v_contract_id::text, v_owner::text
    ));
    set local lock_timeout = '1s';
    begin
      insert into public.financial_expenses (
        owner_id, description, amount, expense_date, project_id, contract_id
      ) values (
        v_owner, 'FK direta somente de contrato', 10.00, v_today, null, v_contract_id
      );
      raise exception 'A FK direta de contrato não bloqueou contra FOR UPDATE.';
    exception when others then
      get stacked diagnostics v_state = returned_sqlstate;
      if v_state <> '55P03' then
        set local lock_timeout = 0;
        raise;
      end if;
    end;
    set local lock_timeout = 0;
    perform dblink_exec(v_conn, 'rollback');

    insert into public.financial_expenses (
      owner_id, description, amount, expense_date, project_id, contract_id
    ) values (
      v_owner, 'FK inversa somente de contrato', 10.00, v_today, null, v_contract_id
    ) returning id into v_direct_expense_id;
    perform dblink_exec(v_conn, 'begin');
    perform dblink_exec(v_conn, 'set local role authenticated');
    perform dblink_exec(v_conn, format('select set_config(''request.jwt.claim.sub'', %L, true)', v_owner::text));
    perform dblink_exec(v_conn, 'set local lock_timeout = ''1s''');
    begin
      perform dblink_exec(v_conn, format(
        'select public.set_project_status(%L::uuid, ''cancelled'')', v_project_id::text
      ));
      raise exception 'set_project_status ignorou a FK direta de contrato.';
    exception when others then
      get stacked diagnostics v_state = returned_sqlstate;
      if v_state <> '55P03' then raise; end if;
    end;
    perform dblink_exec(v_conn, 'rollback');
    delete from public.financial_expenses where id = v_direct_expense_id;
    if not found then raise exception 'A fixture da FK inversa de contrato não foi removida.'; end if;

    -- C. Fluxo end-to-end depois da liberação das advisories.
    perform dblink_exec(v_conn, 'rollback');
    perform dblink_exec(v_conn, 'begin');
    perform dblink_exec(v_conn, 'set local role authenticated');
    perform dblink_exec(v_conn, format('select set_config(''request.jwt.claim.sub'', %L, true)', v_owner::text));
    v_payload := jsonb_build_object(
      'description', 'Despesa após liberação das advisories', 'category_id', null,
      'amount', '10.00', 'expense_date', v_today, 'due_date', null,
      'project_id', v_project_id, 'contract_id', v_contract_id, 'notes', null
    );
    select dblink_eval(v_conn, 'select public.create_expense(' || quote_literal(v_payload::text) || '::jsonb)') into v_result;
    v_expense := v_result::jsonb;
    if (v_expense ->> 'project_id') is distinct from v_project_id::text
      or (v_expense ->> 'contract_id') is distinct from v_contract_id::text then
      raise exception 'Despesa não preservou os dois vínculos no fluxo end-to-end.';
    end if;
  exception when others then
    if v_direct_expense_id is not null then
      begin
        delete from public.financial_expenses where id = v_direct_expense_id;
      exception when others then
        raise notice 'Falha na remoção da fixture FK local: %', sqlerrm;
      end;
    end if;
    if v_setup_committed and v_conn <> any(dblink_get_connections()) then
      begin
        perform dblink_connect(v_conn, format('dbname=%L user=%L', current_database(), current_user));
      exception when others then
        raise notice 'Falha na reconexão dblink: %', sqlerrm;
      end;
    end if;
    if v_conn = any(dblink_get_connections()) then
      begin
        perform dblink_exec(v_conn, 'rollback');
      exception when others then
        raise notice 'Falha no rollback dblink: %', sqlerrm;
      end;
      if v_setup_committed and v_cleanup_sql is not null then
        begin
          perform dblink_exec(v_conn, v_cleanup_sql);
        exception when others then
          raise notice 'Falha no cleanup dblink: %', sqlerrm;
        end;
      end if;
      begin
        perform dblink_exec(v_conn, v_user_cleanup_sql);
      exception when others then
        raise notice 'Falha no cleanup do usuário sintético: %', sqlerrm;
      end;
      begin
        perform dblink_disconnect(v_conn);
      exception when others then
        raise notice 'Falha no disconnect dblink: %', sqlerrm;
      end;
    end if;
    raise;
  end;

  if v_setup_committed and v_conn <> any(dblink_get_connections()) then
    perform dblink_connect(v_conn, format('dbname=%L user=%L', current_database(), current_user));
  end if;
  if v_conn = any(dblink_get_connections()) then
    perform dblink_exec(v_conn, 'rollback');
    if v_setup_committed and v_cleanup_sql is not null then
      perform dblink_exec(v_conn, v_cleanup_sql);
    end if;
    perform dblink_exec(v_conn, v_user_cleanup_sql);
    perform dblink_disconnect(v_conn);
  end if;
  if exists (select 1 from public.clients where id = v_client_id) then
    raise exception 'Cleanup normal deixou cliente sintético.';
  end if;
  if exists (
    select 1 from auth.users where id = '00000000-0000-4000-8000-000000000201'::uuid
  ) then
    raise exception 'Cleanup normal deixou usuário sintético.';
  end if;
  raise notice 'Advisories isoladas, FKs diretas de despesa e fluxo end-to-end aprovados.';
end
$$;

rollback;
