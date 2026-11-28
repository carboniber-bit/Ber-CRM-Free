-- supabase/migrations/0009_etapa3_finance.sql
begin;

create table public.expense_categories (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
  name text not null check (length(pg_catalog.btrim(name)) > 0),
  archived_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint expense_categories_owner_id_id_key unique (owner_id, id)
);

create unique index expense_categories_owner_name_key
  on public.expense_categories (owner_id, lower(name));

create index expense_categories_owner_active_idx
  on public.expense_categories (owner_id, name)
  where archived_at is null;

create table public.contract_installments (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
  contract_id uuid not null,
  position integer not null default 0 check (position >= 0),
  amount numeric(14,2) not null check (amount > 0),
  due_date date not null,
  notes text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint contract_installments_owner_contract_id_key unique (owner_id, contract_id, id),
  constraint contract_installments_contract_position_key unique (contract_id, position),
  constraint contract_installments_contract_owner_fk foreign key (owner_id, contract_id)
    references public.contracts (owner_id, id) on delete cascade
);

create index contract_installments_owner_due_idx
  on public.contract_installments (owner_id, due_date);

create table public.financial_payments (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
  contract_id uuid not null,
  idempotency_key uuid not null unique,
  related_payment_id uuid,
  type text not null check (type in ('receipt','refund')),
  amount numeric(14,2) not null check (amount > 0),
  received_at timestamptz not null,
  payment_method text,
  notes text,
  created_by uuid default auth.uid(),
  created_at timestamptz not null default now(),
  constraint financial_payments_owner_contract_id_key unique (owner_id, contract_id, id),
  constraint financial_payments_contract_owner_fk foreign key (owner_id, contract_id)
    references public.contracts (owner_id, id) on delete restrict,
  constraint financial_payments_related_owner_fk foreign key (owner_id, contract_id, related_payment_id)
    references public.financial_payments (owner_id, contract_id, id) on delete restrict,
  constraint financial_payments_type_relation_check check (
    (type = 'receipt' and related_payment_id is null)
    or (type = 'refund' and related_payment_id is not null)
  ),
  constraint financial_payments_created_by_check check (created_by is null or created_by = auth.uid())
);

create index financial_payments_owner_contract_idx
  on public.financial_payments (owner_id, contract_id, received_at desc);
create index financial_payments_owner_received_idx
  on public.financial_payments (owner_id, received_at desc);
-- As agregações filtram a data local de São Paulo; estes índices usam exatamente a mesma expressão.
create index financial_payments_owner_received_sp_idx
  on public.financial_payments (owner_id, ((received_at at time zone 'America/Sao_Paulo')));
create index financial_payments_related_idx
  on public.financial_payments (related_payment_id);

create table public.financial_payment_allocations (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
  contract_id uuid not null,
  payment_id uuid not null,
  installment_id uuid not null,
  amount numeric(14,2) not null check (amount > 0),
  created_at timestamptz not null default now(),
  constraint financial_payment_allocations_payment_installment_key unique (payment_id, installment_id),
  constraint financial_payment_allocations_payment_owner_fk foreign key (owner_id, contract_id, payment_id)
    references public.financial_payments (owner_id, contract_id, id) on delete restrict,
  constraint financial_payment_allocations_installment_owner_fk foreign key (owner_id, contract_id, installment_id)
    references public.contract_installments (owner_id, contract_id, id) on delete restrict
);

create index financial_payment_allocations_owner_contract_idx
  on public.financial_payment_allocations (owner_id, contract_id);
create index financial_payment_allocations_installment_idx
  on public.financial_payment_allocations (installment_id);

create table public.financial_expenses (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
  description text not null check (length(pg_catalog.btrim(description)) > 0),
  category_id uuid,
  amount numeric(14,2) not null default 0 check (amount >= 0),
  expense_date date not null,
  due_date date,
  paid_at timestamptz,
  payment_method text,
  status text not null default 'pending' check (status in ('pending','paid','cancelled')),
  project_id uuid,
  contract_id uuid,
  notes text,
  cancelled_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint financial_expenses_category_owner_fk foreign key (owner_id, category_id)
    references public.expense_categories (owner_id, id) on delete restrict,
  constraint financial_expenses_project_owner_fk foreign key (owner_id, project_id)
    references public.projects (owner_id, id) on delete restrict,
  constraint financial_expenses_contract_owner_fk foreign key (owner_id, contract_id)
    references public.contracts (owner_id, id) on delete restrict,
  constraint financial_expenses_paid_check check (
    (status = 'paid' and paid_at is not null)
    or (status <> 'paid' and paid_at is null)
  ),
  constraint financial_expenses_cancelled_check check (
    (status = 'cancelled' and cancelled_at is not null)
    or (status <> 'cancelled' and cancelled_at is null)
  )
);

create index financial_expenses_owner_status_idx
  on public.financial_expenses (owner_id, status);
create index financial_expenses_owner_paid_idx
  on public.financial_expenses (owner_id, paid_at desc);
create index financial_expenses_owner_paid_sp_idx
  on public.financial_expenses (owner_id, ((paid_at at time zone 'America/Sao_Paulo')))
  where status = 'paid';
create index financial_expenses_owner_due_idx
  on public.financial_expenses (owner_id, due_date);
create index financial_expenses_owner_category_idx
  on public.financial_expenses (owner_id, category_id);
create index financial_expenses_owner_project_idx
  on public.financial_expenses (owner_id, project_id);
create index financial_expenses_owner_contract_idx
  on public.financial_expenses (owner_id, contract_id);

alter table public.expense_categories enable row level security;
alter table public.contract_installments enable row level security;
alter table public.financial_payments enable row level security;
alter table public.financial_payment_allocations enable row level security;
alter table public.financial_expenses enable row level security;

revoke all on public.expense_categories from public, anon, authenticated;
revoke all on public.contract_installments from public, anon, authenticated;
revoke all on public.financial_payments from public, anon, authenticated;
revoke all on public.financial_payment_allocations from public, anon, authenticated;
revoke all on public.financial_expenses from public, anon, authenticated;

grant select on public.expense_categories to authenticated;
grant select on public.contract_installments to authenticated;
grant select on public.financial_payments to authenticated;
grant select on public.financial_payment_allocations to authenticated;
grant select on public.financial_expenses to authenticated;

create policy expense_categories_select_own on public.expense_categories
  for select using (auth.uid() = owner_id);
create policy contract_installments_select_own on public.contract_installments
  for select using (auth.uid() = owner_id);
create policy financial_payments_select_own on public.financial_payments
  for select using (auth.uid() = owner_id);
create policy financial_payment_allocations_select_own on public.financial_payment_allocations
  for select using (auth.uid() = owner_id);
create policy financial_expenses_select_own on public.financial_expenses
  for select using (auth.uid() = owner_id);

create trigger expense_categories_set_updated_at
  before update on public.expense_categories
  for each row execute function public.set_updated_at();
create trigger contract_installments_set_updated_at
  before update on public.contract_installments
  for each row execute function public.set_updated_at();
create trigger financial_expenses_set_updated_at
  before update on public.financial_expenses
  for each row execute function public.set_updated_at();

create or replace function public.create_contract(p_payload jsonb)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_owner uuid := auth.uid();
  v_key uuid;
  v_client_id uuid;
  v_total numeric;
  v_total_text text;
  v_contracted_at date;
  v_due date;
  v_contract public.contracts;
begin
  if v_owner is null then raise exception 'Sessão autenticada necessária.' using errcode = '42501'; end if;
  if p_payload is null or jsonb_typeof(p_payload) <> 'object' then
    raise exception 'Dados do contrato inválidos.' using errcode = '22023';
  end if;
  v_key := (p_payload ->> 'creation_key')::uuid;
  if v_key is null then raise exception 'Chave de idempotência inválida.' using errcode = '22023'; end if;
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_owner::text || ':contract:' || v_key::text, 0)
  );
  select * into v_contract
    from public.contracts
    where owner_id = v_owner and creation_key = v_key;
  if found then return to_jsonb(v_contract); end if;

  v_client_id := (p_payload ->> 'client_id')::uuid;
  v_total_text := nullif(pg_catalog.btrim(p_payload ->> 'total_value'), '');
  v_contracted_at := (p_payload ->> 'contracted_at')::date;
  v_due := nullif(p_payload ->> 'due_date', '')::date;
  if v_client_id is null
    or nullif(pg_catalog.btrim(p_payload ->> 'service'), '') is null
    or v_total_text is null or v_total_text !~ '^[0-9]{1,12}(\.[0-9]{1,2})?$'
    or v_contracted_at is null then
    raise exception 'Informe cliente, serviço, valor e data da contratação.' using errcode = '22023';
  end if;
  v_total := v_total_text::numeric(14,2);
  if v_due is not null and v_due < v_contracted_at then
    raise exception 'O vencimento não pode anteceder a contratação.' using errcode = '22023';
  end if;

  if not exists (
    select 1 from public.clients where id = v_client_id and owner_id = v_owner
  ) then
    raise exception 'Cliente não encontrado ou acesso negado.' using errcode = '42501';
  end if;

  insert into public.contracts (
    owner_id, client_id, creation_key, service, total_value, contracted_at,
    due_date, payment_method, payment_terms, notes
  ) values (
    v_owner, v_client_id, v_key, pg_catalog.btrim(p_payload ->> 'service'), v_total,
    v_contracted_at, v_due, nullif(pg_catalog.btrim(p_payload ->> 'payment_method'), ''),
    nullif(pg_catalog.btrim(p_payload ->> 'payment_terms'), ''), nullif(p_payload ->> 'notes', '')
  ) on conflict (creation_key) do nothing
  returning * into v_contract;

  if not found then
    select * into v_contract
      from public.contracts
      where owner_id = v_owner and creation_key = v_key;
    if not found then
      raise exception 'Chave de idempotência já utilizada.' using errcode = '23505';
    end if;
    return to_jsonb(v_contract);
  end if;

  insert into public.client_activities (
    owner_id, client_id, contract_id, type, description, metadata
  ) values (
    v_owner, v_client_id, v_contract.id, 'financial',
    'Contrato criado: ' || v_contract.service || '.',
    jsonb_build_object('total_value', v_total)
  );
  return to_jsonb(v_contract);
end;
$$;

create or replace function public.replace_contract_installments(
  p_contract_id uuid,
  p_installments jsonb
)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_owner uuid := auth.uid();
  v_contract public.contracts;
  v_sum numeric;
  v_count int;
begin
  if v_owner is null then raise exception 'Sessão autenticada necessária.' using errcode = '42501'; end if;
  if p_installments is null then
    raise exception 'Parcelas devem ser uma lista.' using errcode = '22023';
  end if;
  if p_installments is not null and jsonb_typeof(p_installments) <> 'array' then
    raise exception 'Parcelas devem ser uma lista.' using errcode = '22023';
  end if;
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_owner::text || ':contract:' || p_contract_id::text, 0)
  );
  select * into v_contract
    from public.contracts
    where id = p_contract_id and owner_id = v_owner
    for update;
  if not found then raise exception 'Contrato não encontrado ou acesso negado.' using errcode = '42501'; end if;
  if v_contract.status = 'cancelled' then
    raise exception 'Contrato cancelado não pode ter parcelas alteradas.' using errcode = '23514';
  end if;
  if exists (
    select 1 from public.financial_payments
    where contract_id = p_contract_id and owner_id = v_owner
  ) then
    raise exception 'Parcelas não podem ser reescritas após o primeiro pagamento.' using errcode = '23514';
  end if;

  -- Primeiro validação textual: nenhum cast pode ocorrer antes de todos os elementos passarem.
  -- Doze dígitos inteiros e no máximo duas casas já limitam cada valor a 999999999999.99.
  if exists (
    select 1
    from jsonb_array_elements(p_installments) as a(value)
    where jsonb_typeof(a.value) <> 'object'
      or nullif(a.value ->> 'amount', '') is null
      or (a.value ->> 'amount') !~ '^[0-9]{1,12}(\.[0-9]{1,2})?$'
      or (a.value ->> 'amount') ~ '^0+(\.0{1,2})?$'
      or nullif(a.value ->> 'due_date', '') is null
  ) then
    raise exception 'Cada parcela exige valor positivo com duas casas e vencimento.' using errcode = '22023';
  end if;

  -- Somente após a validação textual é seguro converter e somar.
  select coalesce(sum((value ->> 'amount')::numeric), 0), count(*)
    into v_sum, v_count
    from jsonb_array_elements(p_installments);
  -- Uma lista vazia representa um contrato sem parcelas; não existe soma para comparar.
  if v_count > 0 and v_sum <> v_contract.total_value then
    raise exception 'A soma das parcelas deve ser igual ao valor do contrato.' using errcode = '23514';
  end if;

  delete from public.contract_installments
    where contract_id = p_contract_id and owner_id = v_owner;
  insert into public.contract_installments (
    owner_id, contract_id, position, amount, due_date, notes
  )
  select v_owner, p_contract_id, ordinality - 1, (value ->> 'amount')::numeric,
    (value ->> 'due_date')::date, nullif(value ->> 'notes', '')
  from jsonb_array_elements(p_installments) with ordinality;

  insert into public.client_activities (
    owner_id, client_id, contract_id, type, description, metadata
  ) values (
    v_owner, v_contract.client_id, v_contract.id, 'financial',
    'Parcelas do contrato atualizadas.',
    jsonb_build_object('installment_count', v_count)
  );
  return coalesce((
    select jsonb_agg(to_jsonb(i) order by i.position)
    from public.contract_installments i
    where i.contract_id = p_contract_id and i.owner_id = v_owner
  ), '[]'::jsonb);
end;
$$;

create or replace function public.adjust_contract(p_contract_id uuid, p_new_total numeric)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_owner uuid := auth.uid();
  v_contract public.contracts;
  v_received numeric;
  v_projects numeric;
  v_delta numeric;
  v_remaining numeric;
  v_installment public.contract_installments;
  v_allocated numeric;
  v_reducible numeric;
  v_reduce numeric;
begin
  if v_owner is null then raise exception 'Sessão autenticada necessária.' using errcode = '42501'; end if;
  if p_new_total is null or p_new_total < 0 or p_new_total <> round(p_new_total, 2)
    or p_new_total > 999999999999.99 then
    raise exception 'Novo total inválido.' using errcode = '22023';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_owner::text || ':contract:' || p_contract_id::text, 0)
  );
  select * into v_contract
    from public.contracts
    where id = p_contract_id and owner_id = v_owner
    for update;
  if not found then raise exception 'Contrato não encontrado ou acesso negado.' using errcode = '42501'; end if;
  if v_contract.status = 'cancelled' then
    raise exception 'Contrato cancelado não pode ter o valor ajustado.' using errcode = '23514';
  end if;

  -- A advisory precede todas as linhas compartilhadas com pagamentos e projetos.
  -- Não travar projetos aqui: adjust_contract não os altera.
  select coalesce(sum(p.contracted_value), 0) into v_projects
    from public.projects p
    where p.contract_id = p_contract_id and p.owner_id = v_owner and p.status <> 'cancelled';

  select coalesce(sum(case when p.type = 'receipt' then p.amount else -p.amount end), 0)
    into v_received
    from public.financial_payments p
    where p.contract_id = p_contract_id and p.owner_id = v_owner;
  if p_new_total < v_received then
    raise exception 'O novo total não pode ser menor que o recebido líquido.' using errcode = '23514';
  end if;
  if p_new_total < v_projects then
    raise exception 'PROJECT_ALLOCATION_EXCEEDS_CONTRACT: total % menor que projetos alocados %.',
      p_new_total, v_projects using errcode = '23514';
  end if;

  perform i.id
    from public.contract_installments i
    where i.contract_id = p_contract_id and i.owner_id = v_owner
    order by i.position, i.id
    for update;

  v_delta := p_new_total - v_contract.total_value;
  if exists (
    select 1 from public.contract_installments
    where contract_id = p_contract_id and owner_id = v_owner
  ) then
    if v_delta > 0 then
      update public.contract_installments
        set amount = amount + v_delta
        where id = (
          select id from public.contract_installments
          where contract_id = p_contract_id and owner_id = v_owner
          order by position desc
          limit 1
        );
    elsif v_delta < 0 then
      v_remaining := -v_delta;
      for v_installment in
        select * from public.contract_installments
        where contract_id = p_contract_id and owner_id = v_owner
        order by position desc
      loop
        select coalesce(sum(case when p.type = 'receipt' then a.amount else -a.amount end), 0)
          into v_allocated
          from public.financial_payment_allocations a
          join public.financial_payments p on p.id = a.payment_id
          where a.installment_id = v_installment.id and a.owner_id = v_owner;
        v_reducible := greatest(v_installment.amount - v_allocated, 0);
        v_reduce := least(v_reducible, v_remaining);
        if v_reduce > 0 then
          if v_reduce = v_installment.amount then
            if exists (
              select 1 from public.financial_payment_allocations a
              where a.installment_id = v_installment.id and a.owner_id = v_owner
            ) then
              -- Alocações são históricas mesmo após estorno integral. Preserve a parcela
              -- e tente reduzir outras; se não houver capacidade, a exceção 23514 abaixo
              -- desfaz toda a operação, inclusive exclusões já realizadas neste bloco.
              continue;
            end if;
            delete from public.contract_installments where id = v_installment.id;
          else
            update public.contract_installments
              set amount = amount - v_reduce
              where id = v_installment.id;
          end if;
          v_remaining := v_remaining - v_reduce;
        end if;
        exit when v_remaining = 0;
      end loop;
      if v_remaining > 0 then
        raise exception 'INSTALLMENT_HAS_ALLOCATIONS: não é possível eliminar parcelas com alocações históricas nem reduzir outras o suficiente.'
          using errcode = '23514';
      end if;
    end if;
  end if;

  update public.contracts
    set total_value = p_new_total
    where id = p_contract_id and owner_id = v_owner
    returning * into v_contract;

  if v_delta <> 0 then
    insert into public.client_activities (
      owner_id, client_id, contract_id, type, description, metadata
    ) values (
      v_owner, v_contract.client_id, v_contract.id, 'financial',
      'Valor do contrato ajustado.',
      jsonb_build_object('new_total', p_new_total)
    );
  end if;
  return to_jsonb(v_contract);
end;
$$;

create or replace function public.cancel_contract(p_contract_id uuid)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_owner uuid := auth.uid();
  v_contract public.contracts;
begin
  if v_owner is null then raise exception 'Sessão autenticada necessária.' using errcode = '42501'; end if;
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_owner::text || ':contract:' || p_contract_id::text, 0)
  );
  select * into v_contract
    from public.contracts
    where id = p_contract_id and owner_id = v_owner
    for update;
  if not found then raise exception 'Contrato não encontrado ou acesso negado.' using errcode = '42501'; end if;
  if v_contract.status = 'cancelled' then return to_jsonb(v_contract); end if;
  update public.contracts
    set status = 'cancelled', cancelled_at = now()
    where id = p_contract_id and owner_id = v_owner
    returning * into v_contract;
  insert into public.client_activities (
    owner_id, client_id, contract_id, type, description
  ) values (
    v_owner, v_contract.client_id, v_contract.id, 'financial',
    'Contrato cancelado. Movimentações históricas preservadas.'
  );
  return to_jsonb(v_contract);
end;
$$;

revoke all on function public.create_contract(jsonb) from public, anon, authenticated;
revoke all on function public.replace_contract_installments(uuid, jsonb) from public, anon, authenticated;
revoke all on function public.adjust_contract(uuid, numeric) from public, anon, authenticated;
revoke all on function public.cancel_contract(uuid) from public, anon, authenticated;
grant execute on function public.create_contract(jsonb) to authenticated;
grant execute on function public.replace_contract_installments(uuid, jsonb) to authenticated;
grant execute on function public.adjust_contract(uuid, numeric) to authenticated;
grant execute on function public.cancel_contract(uuid) to authenticated;

create or replace function public.update_client(p_client_id uuid, p_payload jsonb)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_owner uuid := auth.uid();
  v_client public.clients;
  v_contract public.contracts;
  v_old_status text;
  v_contract_id uuid;
  v_contract_id_text text;
  v_cnpj text;
  v_cnpj_name text;
  v_service text;
  v_total numeric(14,2);
  v_total_text text;
  v_contracted_at date;
  v_due_date date;
  v_has_installments boolean;
  v_has_payments boolean;
  v_projects numeric;
begin
  if v_owner is null then
    raise exception 'Sessão autenticada necessária.' using errcode = '42501';
  end if;
  if p_payload is null or jsonb_typeof(p_payload) <> 'object' then
    raise exception 'Dados do cliente inválidos.' using errcode = '22023';
  end if;

  v_contract_id_text := nullif(pg_catalog.btrim(p_payload ->> 'contract_id'), '');
  if v_contract_id_text is null then
    raise exception 'Contrato do cliente não encontrado ou acesso negado.' using errcode = '42501';
  end if;
  begin
    v_contract_id := v_contract_id_text::uuid;
  exception when invalid_text_representation then
    raise exception 'Contrato do cliente não encontrado ou acesso negado.' using errcode = '42501';
  end;

  -- Ordem obrigatória: advisory de cliente, advisory de contrato e somente então linhas.
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_owner::text || ':clients', 0)
  );
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_owner::text || ':contract:' || v_contract_id::text, 0)
  );

  select * into v_client
    from public.clients
    where id = p_client_id and owner_id = v_owner
    for update;
  if not found then
    raise exception 'Cliente não encontrado ou acesso negado.' using errcode = '42501';
  end if;
  select * into v_contract
    from public.contracts
    where owner_id = v_owner and client_id = p_client_id and id = v_contract_id
    for update;
  if not found then
    raise exception 'Contrato do cliente não encontrado ou acesso negado.' using errcode = '42501';
  end if;
  if v_contract.status = 'cancelled' then
    raise exception 'Contrato cancelado não pode ser alterado.' using errcode = '23514';
  end if;

  v_old_status := v_client.status;
  v_service := nullif(pg_catalog.btrim(p_payload ->> 'service'), '');
  v_total_text := nullif(pg_catalog.btrim(p_payload ->> 'total_value'), '');
  v_contracted_at := (p_payload ->> 'contracted_at')::date;
  v_due_date := nullif(p_payload ->> 'due_date', '')::date;
  if nullif(pg_catalog.btrim(p_payload ->> 'name'), '') is null
    or v_service is null or v_total_text is null
    or v_total_text !~ '^[0-9]{1,12}(\.[0-9]{1,2})?$'
    or v_contracted_at is null then
    raise exception 'Informe nome, serviço, valor e data da contratação.' using errcode = '22023';
  end if;
  -- O cast só ocorre depois que a forma textual e o limite estrutural foram aceitos.
  v_total := v_total_text::numeric(14,2);
  if v_due_date is not null and v_due_date < v_contracted_at then
    raise exception 'O vencimento não pode anteceder a contratação.' using errcode = '22023';
  end if;

  select exists (
    select 1 from public.contract_installments i
    where i.contract_id = v_contract_id and i.owner_id = v_owner
  ) into v_has_installments;
  select exists (
    select 1 from public.financial_payments p
    where p.contract_id = v_contract_id and p.owner_id = v_owner
  ) into v_has_payments;
  if (v_has_installments or v_has_payments)
    and v_total is distinct from v_contract.total_value then
    raise exception 'CONTRACT_ADJUST_REQUIRED: use o ajuste financeiro do contrato.'
      using errcode = '23514';
  end if;

  -- Todo caminho que chega à escrita revalida a alocação, inclusive com total inalterado.
  select coalesce(sum(p.contracted_value), 0) into v_projects
    from public.projects p
    where p.contract_id = v_contract_id
      and p.owner_id = v_owner
      and p.status <> 'cancelled';
  if v_total < v_projects then
    raise exception 'PROJECT_ALLOCATION_EXCEEDS_CONTRACT: total % menor que projetos alocados %.',
      v_total, v_projects using errcode = '23514';
  end if;

  v_cnpj := nullif(pg_catalog.regexp_replace(p_payload ->> 'cnpj', '[^0-9]', '', 'g'), '');
  if v_cnpj is not null and exists (
    select 1 from public.clients
    where owner_id = v_owner and cnpj_digits = v_cnpj and id <> p_client_id
  ) then
    select name into v_cnpj_name from public.clients
    where owner_id = v_owner and cnpj_digits = v_cnpj limit 1;
    raise exception 'CLIENT_CNPJ_DUPLICATE:%', v_cnpj_name using errcode = '23505';
  end if;

  update public.clients set
    name = pg_catalog.btrim(p_payload ->> 'name'),
    responsible_name = nullif(pg_catalog.btrim(p_payload ->> 'responsible_name'), ''),
    phone = nullif(pg_catalog.btrim(p_payload ->> 'phone'), ''),
    whatsapp = nullif(pg_catalog.btrim(p_payload ->> 'whatsapp'), ''),
    email = nullif(pg_catalog.btrim(p_payload ->> 'email'), ''),
    cnpj = nullif(pg_catalog.btrim(p_payload ->> 'cnpj'), ''),
    website = nullif(pg_catalog.btrim(p_payload ->> 'website'), ''),
    instagram = nullif(pg_catalog.btrim(p_payload ->> 'instagram'), ''),
    address = nullif(pg_catalog.btrim(p_payload ->> 'address'), ''),
    city = nullif(pg_catalog.btrim(p_payload ->> 'city'), ''),
    district = nullif(pg_catalog.btrim(p_payload ->> 'district'), ''),
    zip_code = nullif(pg_catalog.btrim(p_payload ->> 'zip_code'), ''),
    state = nullif(pg_catalog.btrim(p_payload ->> 'state'), ''),
    niche = nullif(pg_catalog.btrim(p_payload ->> 'niche'), ''),
    status = coalesce(nullif(p_payload ->> 'status', ''), v_client.status),
    notes = nullif(p_payload ->> 'notes', ''),
    archived_at = case
      when coalesce(nullif(p_payload ->> 'status', ''), v_client.status) = 'inactive'
        then coalesce(v_client.archived_at, now())
      else null
    end
  where id = p_client_id and owner_id = v_owner
  returning * into v_client;

  update public.contracts set
    service = v_service,
    total_value = v_total,
    contracted_at = v_contracted_at,
    due_date = v_due_date,
    payment_method = nullif(pg_catalog.btrim(p_payload ->> 'payment_method'), ''),
    payment_terms = nullif(pg_catalog.btrim(p_payload ->> 'payment_terms'), ''),
    notes = nullif(p_payload ->> 'contract_notes', '')
  where id = v_contract.id and owner_id = v_owner
  returning * into v_contract;

  if v_old_status is distinct from v_client.status then
    insert into public.client_activities (owner_id, client_id, type, description, metadata)
    values (
      v_owner, v_client.id, 'status_change',
      'Status alterado de ' || v_old_status || ' para ' || v_client.status || '.',
      jsonb_build_object('previous_status', v_old_status, 'new_status', v_client.status)
    );
  end if;

  return jsonb_build_object('client', to_jsonb(v_client), 'contract', to_jsonb(v_contract));
end;
$$;

revoke all on function public.update_client(uuid, jsonb) from public, anon, authenticated;
grant execute on function public.update_client(uuid, jsonb) to authenticated;

create or replace function public.record_payment(p_payload jsonb)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_owner uuid := auth.uid();
  v_client_id uuid;
  v_contract_id uuid;
  v_key uuid;
  v_key_text text;
  v_contract_id_text text;
  v_related_id_text text;
  v_type text;
  v_amount numeric;
  v_amount_text text;
  v_received_at timestamptz;
  v_related_id uuid;
  v_payment public.financial_payments;
  v_related public.financial_payments;
  v_contract public.contracts;
  v_net numeric;
  v_related_refunded numeric;
  v_installment_count int;
  v_allocation_sum numeric;
  v_allocation jsonb;
  v_installment public.contract_installments;
  v_installment_net numeric;
  v_related_allocation numeric;
  v_related_refund_allocation numeric;
  v_allocation_amount numeric;
begin
  if v_owner is null then raise exception 'Sessão autenticada necessária.' using errcode = '42501'; end if;
  if p_payload is null or jsonb_typeof(p_payload) <> 'object' then
    raise exception 'Dados do pagamento inválidos.' using errcode = '22023';
  end if;
  v_key_text := p_payload ->> 'idempotency_key';
  if v_key_text is null
    or v_key_text !~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$' then
    raise exception 'Chave de idempotência inválida.' using errcode = '22023';
  end if;
  v_key := v_key_text::uuid;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_owner::text || ':payment:' || v_key::text, 0)
  );
  select * into v_payment
    from public.financial_payments
    where owner_id = v_owner and idempotency_key = v_key;
  if found then
    return to_jsonb(v_payment) || jsonb_build_object(
      'allocations', coalesce((
        select jsonb_agg(to_jsonb(a) order by a.created_at, a.id)
        from public.financial_payment_allocations a
        where a.payment_id = v_payment.id and a.owner_id = v_owner
      ), '[]'::jsonb),
      'already_existed', true
    );
  end if;

  v_contract_id_text := p_payload ->> 'contract_id';
  v_related_id_text := nullif(p_payload ->> 'related_payment_id', '');
  if v_contract_id_text is null
    or v_contract_id_text !~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$'
    or (v_related_id_text is not null
      and v_related_id_text !~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$') then
    raise exception 'Dados do pagamento inválidos.' using errcode = '22023';
  end if;
  v_contract_id := v_contract_id_text::uuid;
  v_related_id := v_related_id_text::uuid;
  v_type := p_payload ->> 'type';
  v_amount_text := nullif(pg_catalog.btrim(p_payload ->> 'amount'), '');
  v_received_at := (p_payload ->> 'received_at')::timestamptz;
  if v_contract_id is null or v_type not in ('receipt','refund')
    or v_amount_text is null or v_amount_text !~ '^[0-9]{1,12}(\.[0-9]{1,2})?$'
    or v_amount_text ~ '^0+(\.0{1,2})?$' or v_received_at is null then
    raise exception 'Dados do pagamento inválidos.' using errcode = '22023';
  end if;
  v_amount := v_amount_text::numeric(14,2);
  if v_type = 'receipt' and v_related_id is not null then
    raise exception 'Recebimento não pode ter pagamento relacionado.' using errcode = '22023';
  end if;
  if v_type = 'refund' and v_related_id is null then
    raise exception 'Estorno exige o recebimento original.' using errcode = '22023';
  end if;
  if p_payload -> 'allocations' is not null and jsonb_typeof(p_payload -> 'allocations') <> 'array' then
    raise exception 'Alocações devem ser uma lista.' using errcode = '22023';
  end if;
  if exists (
    select 1
    from jsonb_array_elements(coalesce(p_payload -> 'allocations', '[]'::jsonb)) as a(value)
    where jsonb_typeof(a.value) <> 'object'
      or nullif(a.value ->> 'amount', '') is null
      or (a.value ->> 'amount') !~ '^[0-9]{1,12}(\.[0-9]{1,2})?$'
      or (a.value ->> 'amount') ~ '^0+(\.0{1,2})?$'
      or nullif(a.value ->> 'installment_id', '') is null
      or (a.value ->> 'installment_id') !~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$'
  ) then
    raise exception 'Alocação inválida.' using errcode = '22023';
  end if;

  -- A leitura sem lock descobre o cliente; nenhuma linha fica retida enquanto se espera outra advisory.
  select * into v_contract
    from public.contracts
    where id = v_contract_id and owner_id = v_owner;
  if not found then raise exception 'Contrato não encontrado ou acesso negado.' using errcode = '42501'; end if;
  v_client_id := v_contract.client_id;
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_owner::text || ':clients', 0)
  );
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_owner::text || ':contract:' || v_contract_id::text, 0)
  );
  select * into v_contract
    from public.contracts
    where id = v_contract_id and owner_id = v_owner
    for update;
  if not found then raise exception 'Contrato não encontrado ou acesso negado.' using errcode = '42501'; end if;
  if v_type = 'receipt' and v_contract.status <> 'active' then
    raise exception 'Não é possível receber em contrato cancelado.' using errcode = '23514';
  end if;
  select coalesce(sum(case when p.type = 'receipt' then p.amount else -p.amount end), 0)
    into v_net
    from public.financial_payments p
    where p.contract_id = v_contract_id and p.owner_id = v_owner;

  if v_type = 'receipt' then
    if v_net + v_amount > v_contract.total_value then
      raise exception 'O recebimento excede o saldo contratado.' using errcode = '23514';
    end if;
  else
    select * into v_related
      from public.financial_payments p
      where p.id = v_related_id and p.contract_id = v_contract_id
        and p.owner_id = v_owner and p.type = 'receipt'
      for update;
    if not found then raise exception 'Recebimento original não encontrado.' using errcode = '42501'; end if;
    select coalesce(sum(p.amount), 0) into v_related_refunded
      from public.financial_payments p
      where p.owner_id = v_owner and p.related_payment_id = v_related.id and p.type = 'refund';
    if v_related_refunded + v_amount > v_related.amount then
      raise exception 'O estorno excede o recebimento original.' using errcode = '23514';
    end if;
    if v_net - v_amount < 0 then
      raise exception 'O estorno tornaria o recebido líquido negativo.' using errcode = '23514';
    end if;
  end if;

  select count(*) into v_installment_count
    from public.contract_installments
    where contract_id = v_contract_id and owner_id = v_owner;
  select coalesce(sum((value ->> 'amount')::numeric), 0) into v_allocation_sum
    from jsonb_array_elements(coalesce(p_payload -> 'allocations', '[]'::jsonb));

  if v_installment_count > 0 then
    if v_allocation_sum <> v_amount then
      raise exception 'A soma das alocações deve ser igual ao valor do pagamento.' using errcode = '23514';
    end if;
    if exists (
      select 1
      from jsonb_array_elements(coalesce(p_payload -> 'allocations','[]'::jsonb)) as a(value)
      group by (a.value ->> 'installment_id')::uuid
      having count(*) > 1
    ) then
      raise exception 'Há parcelas duplicadas nas alocações.' using errcode = '23514';
    end if;

    for v_allocation in
      select value from jsonb_array_elements(coalesce(p_payload -> 'allocations', '[]'::jsonb))
    loop
      v_allocation_amount := (v_allocation ->> 'amount')::numeric;
      select * into v_installment
        from public.contract_installments i
        where i.id = (v_allocation ->> 'installment_id')::uuid
          and i.contract_id = v_contract_id and i.owner_id = v_owner
        for update;
      if not found then raise exception 'Parcela não encontrada neste contrato.' using errcode = '42501'; end if;
      select coalesce(sum(case when p.type = 'receipt' then a.amount else -a.amount end), 0)
        into v_installment_net
        from public.financial_payment_allocations a
        join public.financial_payments p on p.id = a.payment_id
        where a.installment_id = v_installment.id and a.owner_id = v_owner;

      if v_type = 'receipt' then
        if v_installment_net + v_allocation_amount > v_installment.amount then
          raise exception 'A alocação excede o saldo da parcela.' using errcode = '23514';
        end if;
      else
        select coalesce(sum(a.amount), 0) into v_related_allocation
          from public.financial_payment_allocations a
          where a.payment_id = v_related.id
            and a.installment_id = v_installment.id and a.owner_id = v_owner;
        select coalesce(sum(a.amount), 0) into v_related_refund_allocation
          from public.financial_payment_allocations a
          join public.financial_payments p on p.id = a.payment_id
          where p.type = 'refund' and p.related_payment_id = v_related.id
            and a.installment_id = v_installment.id and a.owner_id = v_owner;
        if v_related_allocation = 0
          or v_allocation_amount > v_related_allocation - v_related_refund_allocation
          or v_allocation_amount > v_installment_net then
          raise exception 'O estorno excede o valor alocado à parcela.' using errcode = '23514';
        end if;
      end if;
    end loop;
  elsif coalesce(jsonb_array_length(coalesce(p_payload -> 'allocations', '[]'::jsonb)), 0) <> 0 then
    raise exception 'Contrato sem parcelas não aceita alocações.' using errcode = '23514';
  end if;

  insert into public.financial_payments (
    owner_id, contract_id, idempotency_key, related_payment_id, type, amount,
    received_at, payment_method, notes
  ) values (
    v_owner, v_contract_id, v_key, v_related_id, v_type, v_amount, v_received_at,
    nullif(pg_catalog.btrim(p_payload ->> 'payment_method'), ''), nullif(p_payload ->> 'notes', '')
  ) on conflict (idempotency_key) do nothing
  returning * into v_payment;

  if not found then
    select * into v_payment
      from public.financial_payments
      where owner_id = v_owner and idempotency_key = v_key;
    if not found then
      raise exception 'Chave de idempotência já utilizada.' using errcode = '23505';
    end if;
    return to_jsonb(v_payment) || jsonb_build_object(
      'allocations', coalesce((
        select jsonb_agg(to_jsonb(a) order by a.created_at, a.id)
        from public.financial_payment_allocations a
        where a.payment_id = v_payment.id and a.owner_id = v_owner
      ), '[]'::jsonb),
      'already_existed', true
    );
  end if;

  insert into public.financial_payment_allocations (
    owner_id, contract_id, payment_id, installment_id, amount
  )
  select v_owner, v_contract_id, v_payment.id,
    (value ->> 'installment_id')::uuid, (value ->> 'amount')::numeric
  from jsonb_array_elements(coalesce(p_payload -> 'allocations', '[]'::jsonb));

  insert into public.client_activities (
    owner_id, client_id, contract_id, type, description, metadata
  ) values (
    v_owner, v_contract.client_id, v_contract_id, 'financial',
    case when v_type = 'receipt' then 'Recebimento registrado.' else 'Estorno registrado.' end,
    jsonb_build_object('payment_id', v_payment.id, 'amount', v_amount, 'payment_type', v_type)
  );
  return to_jsonb(v_payment) || jsonb_build_object(
    'allocations', coalesce((
      select jsonb_agg(to_jsonb(a) order by a.created_at, a.id)
      from public.financial_payment_allocations a
      where a.payment_id = v_payment.id and a.owner_id = v_owner
    ), '[]'::jsonb),
    'already_existed', false
  );
end;
$$;

revoke all on function public.record_payment(jsonb) from public, anon, authenticated;
grant execute on function public.record_payment(jsonb) to authenticated;

create or replace function public.resolve_expense_client_id(
  p_owner uuid,
  p_project_id uuid,
  p_contract_id uuid
)
returns uuid
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_contract_client uuid;
  v_project_client uuid;
begin
  -- Helper de leitura: não adquirir locks de projeto/contrato. Os vínculos client_id e
  -- contract_id de projeto são imutáveis nas RPCs do Plano 2; travar aqui inverteria
  -- a ordem projeto→contrato e poderia morrer contra update_project/set_project_status.
  if p_contract_id is not null then
    select c.client_id into v_contract_client
      from public.contracts c
      where c.id = p_contract_id and c.owner_id = p_owner;
    if not found then raise exception 'Contrato inválido.' using errcode = '42501'; end if;
  end if;
  if p_project_id is not null then
    select p.client_id into v_project_client
      from public.projects p
      where p.id = p_project_id and p.owner_id = p_owner;
    if not found then raise exception 'Projeto inválido.' using errcode = '42501'; end if;
  end if;
  if v_contract_client is not null and v_project_client is not null
    and v_contract_client is distinct from v_project_client then
    raise exception 'Projeto e contrato pertencem a clientes diferentes.' using errcode = '22023';
  end if;
  return coalesce(v_project_client, v_contract_client);
end;
$$;

create or replace function public.create_expense_category(p_name text)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_owner uuid := auth.uid();
  v_category public.expense_categories;
begin
  if v_owner is null then raise exception 'Sessão autenticada necessária.' using errcode = '42501'; end if;
  if nullif(pg_catalog.btrim(p_name), '') is null then
    raise exception 'Informe o nome da categoria.' using errcode = '22023';
  end if;
  insert into public.expense_categories (owner_id, name)
    values (v_owner, pg_catalog.btrim(p_name))
    on conflict do nothing
    returning * into v_category;
  if not found then
    select * into v_category
      from public.expense_categories
      where owner_id = v_owner and lower(name) = lower(pg_catalog.btrim(p_name));
  end if;
  return to_jsonb(v_category);
end;
$$;

create or replace function public.archive_expense_category(p_category_id uuid)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_owner uuid := auth.uid();
  v_category public.expense_categories;
begin
  if v_owner is null then raise exception 'Sessão autenticada necessária.' using errcode = '42501'; end if;
  select * into v_category
    from public.expense_categories
    where id = p_category_id and owner_id = v_owner
    for update;
  if not found then raise exception 'Categoria não encontrada ou acesso negado.' using errcode = '42501'; end if;
  update public.expense_categories
    set archived_at = now()
    where id = p_category_id and owner_id = v_owner
    returning * into v_category;
  return to_jsonb(v_category);
end;
$$;

create or replace function public.create_expense(p_payload jsonb)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_owner uuid := auth.uid();
  v_expense public.financial_expenses;
  v_amount numeric;
  v_amount_text text;
  v_category uuid;
  v_project uuid;
  v_contract uuid;
  v_project_contract uuid;
  v_lock_contract_id uuid;
  v_client_id uuid;
begin
  if v_owner is null then raise exception 'Sessão autenticada necessária.' using errcode = '42501'; end if;
  if p_payload is null or jsonb_typeof(p_payload) <> 'object' then
    raise exception 'Dados da despesa inválidos.' using errcode = '22023';
  end if;
  v_amount_text := nullif(pg_catalog.btrim(p_payload ->> 'amount'), '');
  v_category := nullif(p_payload ->> 'category_id', '')::uuid;
  v_project := nullif(p_payload ->> 'project_id', '')::uuid;
  v_contract := nullif(p_payload ->> 'contract_id', '')::uuid;
  if nullif(pg_catalog.btrim(p_payload ->> 'description'), '') is null
    or v_amount_text is null or v_amount_text !~ '^[0-9]{1,12}(\.[0-9]{1,2})?$'
    or nullif(p_payload ->> 'expense_date', '') is null then
    raise exception 'Informe descrição, valor e data da despesa.' using errcode = '22023';
  end if;
  v_amount := v_amount_text::numeric(14,2);
  v_client_id := public.resolve_expense_client_id(v_owner, v_project, v_contract);
  if v_project is not null then
    select p.contract_id into v_project_contract
      from public.projects p
      where p.id = v_project and p.owner_id = v_owner;
    if not found then raise exception 'Projeto inválido.' using errcode = '42501'; end if;
  end if;

  -- Nenhuma linha pode ficar retida esperando uma advisory: cliente antes dos contratos.
  if v_client_id is not null then
    perform pg_catalog.pg_advisory_xact_lock(
      pg_catalog.hashtextextended(v_owner::text || ':clients', 0)
    );
  end if;
  for v_lock_contract_id in
    select distinct c.contract_id
      from (values (v_contract), (v_project_contract)) as c(contract_id)
      where c.contract_id is not null
      order by c.contract_id
  loop
    perform pg_catalog.pg_advisory_xact_lock(
      pg_catalog.hashtextextended(v_owner::text || ':contract:' || v_lock_contract_id::text, 0)
    );
  end loop;

  if v_category is not null then
    perform c.id from public.expense_categories c
      where c.id = v_category and c.owner_id = v_owner and c.archived_at is null
      for update;
    if not found then raise exception 'Categoria inválida ou arquivada.' using errcode = '42501'; end if;
  end if;

  insert into public.financial_expenses (
    owner_id, description, category_id, amount, expense_date, due_date,
    project_id, contract_id, notes
  ) values (
    v_owner, pg_catalog.btrim(p_payload ->> 'description'), v_category, v_amount,
    (p_payload ->> 'expense_date')::date, nullif(p_payload ->> 'due_date', '')::date,
    v_project, v_contract, nullif(p_payload ->> 'notes', '')
  ) returning * into v_expense;

  if v_client_id is not null then
    insert into public.client_activities (
      owner_id, client_id, contract_id, project_id, type, description, metadata
    ) values (
      v_owner, v_client_id, v_contract, v_project, 'financial',
      'Despesa registrada: ' || v_expense.description || '.',
      jsonb_build_object('expense_id', v_expense.id, 'amount', v_amount)
    );
  end if;
  return to_jsonb(v_expense);
end;
$$;

create or replace function public.update_expense(p_expense_id uuid, p_payload jsonb)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_owner uuid := auth.uid();
  v_expense public.financial_expenses;
  v_before jsonb;
  v_amount numeric;
  v_amount_text text;
  v_category uuid;
  v_project uuid;
  v_contract uuid;
  v_project_contract uuid;
  v_lock_contract_id uuid;
  v_client_id uuid;
  v_description text;
  v_expense_date date;
  v_due_date date;
  v_changed boolean;
begin
  if v_owner is null then raise exception 'Sessão autenticada necessária.' using errcode = '42501'; end if;
  if p_payload is null or jsonb_typeof(p_payload) <> 'object' then
    raise exception 'Dados da despesa inválidos.' using errcode = '22023';
  end if;
  select * into v_expense
    from public.financial_expenses
    where id = p_expense_id and owner_id = v_owner;
  if not found then raise exception 'Despesa não encontrada ou acesso negado.' using errcode = '42501'; end if;

  if v_expense.status = 'pending' then
    v_amount_text := nullif(pg_catalog.btrim(p_payload ->> 'amount'), '');
    v_category := nullif(p_payload ->> 'category_id', '')::uuid;
    v_project := nullif(p_payload ->> 'project_id', '')::uuid;
    v_contract := nullif(p_payload ->> 'contract_id', '')::uuid;
    v_description := pg_catalog.btrim(p_payload ->> 'description');
    v_expense_date := nullif(p_payload ->> 'expense_date', '')::date;
    v_due_date := nullif(p_payload ->> 'due_date', '')::date;
    if nullif(v_description, '') is null or v_amount_text is null
      or v_amount_text !~ '^[0-9]{1,12}(\.[0-9]{1,2})?$' or v_expense_date is null then
      raise exception 'Informe descrição e valor válidos.' using errcode = '22023';
    end if;
    v_amount := v_amount_text::numeric(14,2);
    v_client_id := public.resolve_expense_client_id(v_owner, v_project, v_contract);
    if v_project is not null then
      select p.contract_id into v_project_contract
        from public.projects p
        where p.id = v_project and p.owner_id = v_owner;
      if not found then raise exception 'Projeto inválido.' using errcode = '42501'; end if;
    end if;

    -- A edição de vínculos segue a mesma ordem cliente → contrato(s) → linhas da criação.
    if v_client_id is not null then
      perform pg_catalog.pg_advisory_xact_lock(
        pg_catalog.hashtextextended(v_owner::text || ':clients', 0)
      );
    end if;
    for v_lock_contract_id in
      select distinct c.contract_id
        from (values (v_contract), (v_project_contract)) as c(contract_id)
        where c.contract_id is not null
        order by c.contract_id
    loop
      perform pg_catalog.pg_advisory_xact_lock(
        pg_catalog.hashtextextended(v_owner::text || ':contract:' || v_lock_contract_id::text, 0)
      );
    end loop;

    if v_category is not null then
      perform c.id from public.expense_categories c
        where c.id = v_category and c.owner_id = v_owner and c.archived_at is null
        for update;
      if not found then raise exception 'Categoria inválida ou arquivada.' using errcode = '42501'; end if;
    end if;
  end if;

  -- A releitura depois de qualquer espera reaplica a imutabilidade ao estado mais recente.
  select * into v_expense
    from public.financial_expenses
    where id = p_expense_id and owner_id = v_owner
    for update;
  if not found then raise exception 'Despesa não encontrada ou acesso negado.' using errcode = '42501'; end if;
  if v_expense.status <> 'pending' then
    if exists (select 1 from jsonb_object_keys(p_payload) where key <> 'notes') then
      raise exception 'Despesa paga ou cancelada só permite atualizar notas.' using errcode = '23514';
    end if;
    -- Ausência de notes significa não alterar; somente uma chave notes explícita substitui o valor.
    if p_payload ? 'notes' then
      update public.financial_expenses
        set notes = nullif(p_payload ->> 'notes', '')
        where id = p_expense_id and owner_id = v_owner
        returning * into v_expense;
    end if;
    return to_jsonb(v_expense);
  end if;

  v_before := to_jsonb(v_expense);
  v_changed := v_description is distinct from v_expense.description
    or v_category is distinct from v_expense.category_id
    or v_amount is distinct from v_expense.amount
    or v_expense_date is distinct from v_expense.expense_date
    or v_due_date is distinct from v_expense.due_date
    or v_project is distinct from v_expense.project_id
    or v_contract is distinct from v_expense.contract_id;

  update public.financial_expenses set
    description = v_description,
    category_id = v_category,
    amount = v_amount,
    expense_date = v_expense_date,
    due_date = v_due_date,
    project_id = v_project,
    contract_id = v_contract,
    notes = nullif(p_payload ->> 'notes', '')
  where id = p_expense_id and owner_id = v_owner
  returning * into v_expense;

  if v_changed and v_client_id is not null then
    insert into public.client_activities (
      owner_id, client_id, contract_id, project_id, type, description, metadata
    ) values (
      v_owner, v_client_id, v_contract, v_project, 'financial',
      'Despesa atualizada: ' || v_expense.description || '.',
      jsonb_build_object(
        'expense_id', v_expense.id,
        'previous_amount', v_before ->> 'amount',
        'amount', v_amount,
        'previous_expense_date', v_before ->> 'expense_date',
        'expense_date', v_expense_date,
        'previous_due_date', v_before ->> 'due_date',
        'due_date', v_due_date,
        'previous_project_id', v_before ->> 'project_id',
        'project_id', v_project,
        'previous_contract_id', v_before ->> 'contract_id',
        'contract_id', v_contract
      )
    );
  end if;
  return to_jsonb(v_expense);
end;
$$;

create or replace function public.pay_expense(p_expense_id uuid, p_payload jsonb)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_owner uuid := auth.uid();
  v_expense public.financial_expenses;
  v_client_id uuid;
  v_paid_at_text text;
  v_paid_at timestamptz;
begin
  if v_owner is null then raise exception 'Sessão autenticada necessária.' using errcode = '42501'; end if;
  if p_payload is null or jsonb_typeof(p_payload) <> 'object' then
    raise exception 'Dados da baixa inválidos.' using errcode = '22023';
  end if;
  select * into v_expense
    from public.financial_expenses
    where id = p_expense_id and owner_id = v_owner
    for update;
  if not found then raise exception 'Despesa não encontrada ou acesso negado.' using errcode = '42501'; end if;
  if v_expense.status <> 'pending' then
    raise exception 'Somente despesas pendentes podem ser pagas.' using errcode = '23514';
  end if;
  v_paid_at_text := nullif(pg_catalog.btrim(p_payload ->> 'paid_at'), '');
  v_paid_at := case
    when v_paid_at_text is null then now()
    when v_paid_at_text ~* '^[0-9]{4}-[0-9]{2}-[0-9]{2}[T ][0-9]{2}:[0-9]{2}(:[0-9]{2}(\.[0-9]+)?)?(z|[+-][0-9]{2}(:?[0-9]{2})?)$'
      then v_paid_at_text::timestamptz
    else (v_paid_at_text::timestamp at time zone 'America/Sao_Paulo')
  end;
  v_client_id := public.resolve_expense_client_id(v_owner, v_expense.project_id, v_expense.contract_id);
  update public.financial_expenses set
    status = 'paid',
    paid_at = v_paid_at,
    payment_method = nullif(pg_catalog.btrim(p_payload ->> 'payment_method'), '')
  where id = p_expense_id and owner_id = v_owner
  returning * into v_expense;
  if v_client_id is not null then
    insert into public.client_activities (
      owner_id, client_id, contract_id, project_id, type, description, metadata
    ) values (
      v_owner, v_client_id, v_expense.contract_id, v_expense.project_id, 'financial',
      'Despesa paga: ' || v_expense.description || '.',
      jsonb_build_object('expense_id', v_expense.id, 'amount', v_expense.amount)
    );
  end if;
  return to_jsonb(v_expense);
end;
$$;

create or replace function public.cancel_expense(p_expense_id uuid)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_owner uuid := auth.uid();
  v_expense public.financial_expenses;
  v_client_id uuid;
begin
  if v_owner is null then raise exception 'Sessão autenticada necessária.' using errcode = '42501'; end if;
  select * into v_expense
    from public.financial_expenses
    where id = p_expense_id and owner_id = v_owner
    for update;
  if not found then raise exception 'Despesa não encontrada ou acesso negado.' using errcode = '42501'; end if;
  if v_expense.status <> 'pending' then
    raise exception 'Somente despesas pendentes podem ser canceladas.' using errcode = '23514';
  end if;
  v_client_id := public.resolve_expense_client_id(v_owner, v_expense.project_id, v_expense.contract_id);
  update public.financial_expenses
    set status = 'cancelled', cancelled_at = now()
    where id = p_expense_id and owner_id = v_owner
    returning * into v_expense;
  if v_client_id is not null then
    insert into public.client_activities (
      owner_id, client_id, contract_id, project_id, type, description, metadata
    ) values (
      v_owner, v_client_id, v_expense.contract_id, v_expense.project_id, 'financial',
      'Despesa cancelada: ' || v_expense.description || '.',
      jsonb_build_object('expense_id', v_expense.id, 'amount', v_expense.amount)
    );
  end if;
  return to_jsonb(v_expense);
end;
$$;

revoke all on function public.resolve_expense_client_id(uuid, uuid, uuid) from public, anon, authenticated;
revoke all on function public.create_expense_category(text) from public, anon, authenticated;
revoke all on function public.archive_expense_category(uuid) from public, anon, authenticated;
revoke all on function public.create_expense(jsonb) from public, anon, authenticated;
revoke all on function public.update_expense(uuid, jsonb) from public, anon, authenticated;
revoke all on function public.pay_expense(uuid, jsonb) from public, anon, authenticated;
revoke all on function public.cancel_expense(uuid) from public, anon, authenticated;
grant execute on function public.create_expense_category(text) to authenticated;
grant execute on function public.archive_expense_category(uuid) to authenticated;
grant execute on function public.create_expense(jsonb) to authenticated;
grant execute on function public.update_expense(uuid, jsonb) to authenticated;
grant execute on function public.pay_expense(uuid, jsonb) to authenticated;
grant execute on function public.cancel_expense(uuid) to authenticated;

create or replace function public.financial_to_cents(p_value numeric)
returns bigint
language plpgsql
immutable
security invoker
set search_path = ''
as $$
begin
  if p_value is null
    or p_value = 'NaN'::numeric
    or p_value = 'Infinity'::numeric
    or p_value = '-Infinity'::numeric then
    raise exception 'Valor financeiro não pode ser convertido em centavos inteiros.' using errcode = '22023';
  end if;
  if p_value <> round(p_value, 2) then
    raise exception 'Valor financeiro não pode ser convertido em centavos inteiros.' using errcode = '22023';
  end if;
  -- Os tipos TypeScript usam number; toda agregação deve caber em MAX_SAFE_INTEGER.
  if pg_catalog.abs(p_value * 100) > 9007199254740991::numeric then
    raise exception 'Valor financeiro excede o limite seguro de centavos.' using errcode = '22023';
  end if;
  return round(p_value * 100)::bigint;
end;
$$;

create or replace function public.get_financial_summary(p_start date, p_end date)
returns jsonb
language plpgsql
volatile
security invoker
set search_path = ''
as $$
declare
  v_owner uuid := auth.uid();
  v_today date;
  v_contracted numeric;
  v_received numeric;
  v_pending numeric;
  v_period_receipts numeric;
  v_period_expenses numeric;
  v_overdue numeric;
  v_due jsonb;
  v_overdue_items jsonb;
  v_upcoming jsonb;
begin
  if v_owner is null then raise exception 'Sessão autenticada necessária.' using errcode = '42501'; end if;
  if p_start is null or p_end is null or p_end <= p_start then
    raise exception 'Período inválido.' using errcode = '22023';
  end if;
  v_today := (now() at time zone 'America/Sao_Paulo')::date;

  select coalesce(sum(c.total_value), 0) into v_contracted
    from public.contracts c
    where c.status = 'active';
  select coalesce(sum(case when p.type = 'receipt' then p.amount else -p.amount end), 0)
    into v_received
    from public.financial_payments p;
  select coalesce(sum(greatest(c.total_value - coalesce(n.net_received, 0), 0)), 0)
    into v_pending
    from public.contracts c
    left join lateral (
      select coalesce(sum(case when p.type = 'receipt' then p.amount else -p.amount end), 0) as net_received
      from public.financial_payments p
      where p.contract_id = c.id
    ) n on true
    where c.status = 'active';
  select coalesce(sum(case when p.type = 'receipt' then p.amount else -p.amount end), 0)
    into v_period_receipts
    from public.financial_payments p
    where (p.received_at at time zone 'America/Sao_Paulo') >= p_start::timestamp
      and (p.received_at at time zone 'America/Sao_Paulo') < p_end::timestamp;
  select coalesce(sum(e.amount), 0) into v_period_expenses
    from public.financial_expenses e
    where e.status = 'paid'
      and (e.paid_at at time zone 'America/Sao_Paulo') >= p_start::timestamp
      and (e.paid_at at time zone 'America/Sao_Paulo') < p_end::timestamp;

  select coalesce(jsonb_agg(jsonb_build_object(
    'contract_id', q.contract_id,
    'client_id', q.client_id,
    'description', q.description,
    'due_date', q.due_date,
    'amount', q.amount
  ) order by q.due_date, q.contract_id, q.description), '[]'::jsonb) into v_due
  from (
    select i.contract_id, c.client_id, 'Parcela ' || (i.position + 1)::text as description,
      i.due_date, greatest(i.amount - coalesce(n.allocated, 0), 0) as amount
    from public.contract_installments i
    join public.contracts c on c.id = i.contract_id and c.owner_id = i.owner_id
    left join lateral (
      select coalesce(sum(case when p.type = 'receipt' then a.amount else -a.amount end), 0) as allocated
      from public.financial_payment_allocations a
      join public.financial_payments p on p.id = a.payment_id
      where a.installment_id = i.id
    ) n on true
    where c.status = 'active'
    union all
    select c.id, c.client_id, c.service, c.due_date,
      greatest(c.total_value - coalesce(n.net_received, 0), 0)
    from public.contracts c
    left join lateral (
      select coalesce(sum(case when p.type = 'receipt' then p.amount else -p.amount end), 0) as net_received
      from public.financial_payments p
      where p.contract_id = c.id
    ) n on true
    where c.status = 'active'
      and not exists (
        select 1 from public.contract_installments i where i.contract_id = c.id
      )
  ) q
  where q.amount > 0 and q.due_date is not null;

  select coalesce(sum((d.value ->> 'amount')::numeric), 0) into v_overdue
    from jsonb_array_elements(v_due) as d(value)
    where (d.value ->> 'due_date')::date < v_today;
  select coalesce(jsonb_agg(jsonb_build_object(
    'contract_id', d.value ->> 'contract_id',
    'client_id', d.value ->> 'client_id',
    'description', d.value ->> 'description',
    'due_date', d.value ->> 'due_date',
    'amount_cents', public.financial_to_cents((d.value ->> 'amount')::numeric)
  ) order by (d.value ->> 'due_date')::date, d.value ->> 'contract_id'), '[]'::jsonb)
    into v_overdue_items
    from jsonb_array_elements(v_due) as d(value)
    where (d.value ->> 'due_date')::date < v_today;
  select coalesce(jsonb_agg(jsonb_build_object(
    'contract_id', d.value ->> 'contract_id',
    'client_id', d.value ->> 'client_id',
    'description', d.value ->> 'description',
    'due_date', d.value ->> 'due_date',
    'amount_cents', public.financial_to_cents((d.value ->> 'amount')::numeric)
  ) order by (d.value ->> 'due_date')::date, d.value ->> 'contract_id'), '[]'::jsonb)
    into v_upcoming
    from jsonb_array_elements(v_due) as d(value)
    where (d.value ->> 'due_date')::date >= v_today;

  return jsonb_build_object(
    'contracted_cents', public.financial_to_cents(v_contracted),
    'received_historical_cents', public.financial_to_cents(v_received),
    'pending_cents', public.financial_to_cents(v_pending),
    'period_receipts_cents', public.financial_to_cents(v_period_receipts),
    'period_expenses_cents', public.financial_to_cents(v_period_expenses),
    'period_profit_cents', public.financial_to_cents(v_period_receipts - v_period_expenses),
    'overdue_cents', public.financial_to_cents(v_overdue),
    'overdue', v_overdue_items,
    'upcoming', v_upcoming
  );
end;
$$;

create or replace function public.get_cash_flow(p_start date, p_end date, p_bucket text)
returns jsonb
language plpgsql
volatile
security invoker
set search_path = ''
as $$
declare
  v_owner uuid := auth.uid();
  v_bucket_start timestamp;
  v_bucket_end timestamp;
  v_range_start timestamp;
  v_range_end timestamp;
  v_receipts numeric;
  v_expenses numeric;
  v_balance numeric;
  v_bucket_count int := 0;
  v_result jsonb := '[]'::jsonb;
begin
  if v_owner is null then raise exception 'Sessão autenticada necessária.' using errcode = '42501'; end if;
  if p_start is null or p_end is null or p_end <= p_start then
    raise exception 'Período inválido.' using errcode = '22023';
  end if;
  if p_bucket is null or p_bucket not in ('day','week','month','year') then
    raise exception 'Agrupamento inválido.' using errcode = '22023';
  end if;
  if p_end - p_start > 1095 then
    raise exception 'O período do fluxo de caixa não pode exceder 1095 dias.' using errcode = '22023';
  end if;

  select coalesce(sum(case when p.type = 'receipt' then p.amount else -p.amount end), 0)
    - coalesce((
      select sum(e.amount) from public.financial_expenses e
      where e.status = 'paid'
        and (e.paid_at at time zone 'America/Sao_Paulo') < p_start::timestamp
    ), 0)
    into v_balance
    from public.financial_payments p
    where (p.received_at at time zone 'America/Sao_Paulo') < p_start::timestamp;

  v_bucket_start := date_trunc(p_bucket, p_start::timestamp);
  while v_bucket_start < p_end::timestamp loop
    if v_bucket_count >= 1095 then
      raise exception 'O período do fluxo de caixa excede o limite de 1095 buckets.' using errcode = '22023';
    end if;
    v_bucket_count := v_bucket_count + 1;
    v_bucket_end := case p_bucket
      when 'day' then v_bucket_start + interval '1 day'
      when 'week' then v_bucket_start + interval '7 days'
      when 'month' then date_trunc('month', v_bucket_start + interval '1 month')
      else date_trunc('year', v_bucket_start + interval '1 year')
    end;
    v_range_start := greatest(v_bucket_start, p_start::timestamp);
    v_range_end := least(v_bucket_end, p_end::timestamp);
    if v_range_start < v_range_end then
      select coalesce(sum(case when p.type = 'receipt' then p.amount else -p.amount end), 0)
        into v_receipts
        from public.financial_payments p
        where (p.received_at at time zone 'America/Sao_Paulo') >= v_range_start
          and (p.received_at at time zone 'America/Sao_Paulo') < v_range_end;
      select coalesce(sum(e.amount), 0) into v_expenses
        from public.financial_expenses e
        where e.status = 'paid'
          and (e.paid_at at time zone 'America/Sao_Paulo') >= v_range_start
          and (e.paid_at at time zone 'America/Sao_Paulo') < v_range_end;
      v_balance := v_balance + v_receipts - v_expenses;
      v_result := v_result || jsonb_build_array(jsonb_build_object(
        'label', to_char(v_bucket_start, 'YYYY-MM-DD'),
        'receipts_cents', public.financial_to_cents(v_receipts),
        'expenses_cents', public.financial_to_cents(v_expenses),
        'net_cents', public.financial_to_cents(v_receipts - v_expenses),
        'balance_cents', public.financial_to_cents(v_balance)
      ));
    end if;
    v_bucket_start := v_bucket_end;
  end loop;
  return v_result;
end;
$$;

create or replace function public.get_expense_category_totals(p_start date, p_end date)
returns jsonb
language plpgsql
stable
security invoker
set search_path = ''
as $$
declare
  v_owner uuid := auth.uid();
begin
  if v_owner is null then
    raise exception 'Sessão autenticada necessária.' using errcode = '42501';
  end if;
  if p_start is null or p_end is null or p_end <= p_start then
    raise exception 'Período inválido.' using errcode = '22023';
  end if;

  return (
    select coalesce(jsonb_agg(jsonb_build_object(
      'category_id', category_id,
      'name', name,
      'amount_cents', amount_cents
    ) order by amount_cents desc, name), '[]'::jsonb)
    from (
      select e.category_id, coalesce(c.name, 'Sem categoria') as name,
        public.financial_to_cents(sum(e.amount)) as amount_cents
      from public.financial_expenses e
      left join public.expense_categories c on c.id = e.category_id
      where e.status = 'paid'
        and e.paid_at is not null
        and (e.paid_at at time zone 'America/Sao_Paulo') >= p_start::timestamp
        and (e.paid_at at time zone 'America/Sao_Paulo') < p_end::timestamp
      group by e.category_id, coalesce(c.name, 'Sem categoria')
    ) as totals
  );
end;
$$;

revoke all on function public.financial_to_cents(numeric) from public, anon, authenticated;
grant execute on function public.financial_to_cents(numeric) to authenticated;
revoke all on function public.get_financial_summary(date, date) from public, anon, authenticated;
revoke all on function public.get_cash_flow(date, date, text) from public, anon, authenticated;
revoke all on function public.get_expense_category_totals(date, date) from public, anon, authenticated;
grant execute on function public.get_financial_summary(date, date) to authenticated;
grant execute on function public.get_cash_flow(date, date, text) to authenticated;
grant execute on function public.get_expense_category_totals(date, date) to authenticated;

commit;
