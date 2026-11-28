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

rollback;
