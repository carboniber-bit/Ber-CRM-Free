-- WP4 — Equipe e colaboracao.
-- Aditiva em relacao a 0010. Altera policies/RPCs das tabelas de negocio.
-- Aplicar SOMENTE com backup logico previo e confirmacao explicita do usuario.
--
-- NAO APLICAR ISOLADO: este arquivo abre `begin;` (abaixo) e o `commit;` correspondente
-- so e escrito pela Task 6, no fim da ultima secao dela. Enquanto o commit; nao existir,
-- nenhuma parte deste arquivo forma uma migration aplicavel em isolamento: as Seções 1 a 4
-- deixam o isolamento em owner_id ativo enquanto team_id nao existe, e as Seções 5 a 8.5
-- (Task 4) ja trocaram as policies por team_id enquanto os filtros owner_id = auth.uid()
-- das RPCs de negocio so mudam na Task 5.
-- O commit; e escrito por humano, numa unica sessao autorizada: nunca rodar partes soltas.
-- As Secoes 1 a 4 sao idempotentes; os add/drop constraint da Seção 6.5 nao sao.
-- O backfill da Seção 6 roda com `disable trigger user` entre o disable e o enable: por isso
-- ele NAO reescreve updated_at nem cascateia UPDATE em leads. Se algum dia o disable trigger
-- for removido, updated_at depois de 0011 passa a significar "data da migration", nao
-- "ultima edicao do usuario". O harness nao mede essa janela (o backfill roda na sessao da
-- migration, o t8 roda depois, com linhas novas): o que o caso t8 prova e apenas que
-- leads_set_updated_at (0002:79) segue ativo no caminho de edicao normal, via um carimbo
-- sentinel gravado no proprio insert.
-- O harness supabase/tests/etapa3_teams.sql termina em `rollback;`. Rodar a migration e o
-- harness na MESMA sessao/do SQL Editor faz o `rollback;` do teste descartar a migration
-- inteira. Sao duas execucoes (duas sessoes) separadas.

begin;

-- ===========================================================================
-- Seção 1 — Pre-voos de ambiente
-- ===========================================================================
do $$
begin
  if not exists (
    select 1 from pg_catalog.pg_proc p
    join pg_catalog.pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'pg_catalog' and p.proname = 'sha256'
  ) then
    raise exception 'Funcao nativa sha256(bytea) indisponivel (requer PostgreSQL 11+). Abortando 0011.'
      using errcode = 'P0001';
  end if;
end $$;

-- ===========================================================================
-- Seção 2 — Tabelas de equipe
-- ===========================================================================
create table if not exists public.teams (
  id uuid primary key default gen_random_uuid(),
  name text not null check (pg_catalog.char_length(pg_catalog.btrim(name)) between 2 and 60),
  founder_user_id uuid not null references auth.users (id) on delete restrict,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.team_members (
  team_id uuid not null references public.teams (id) on delete cascade,
  user_id uuid not null references auth.users (id) on delete cascade,
  role text not null default 'admin' check (role in ('admin')),
  joined_at timestamptz not null default now(),
  invited_by uuid null references auth.users (id) on delete set null,
  primary key (team_id, user_id)
);

-- Uma pessoa, uma equipe: a PK composta impede duplicata do par e este indice
-- unico impede que o mesmo usuario entre em uma segunda equipe.
create unique index if not exists team_members_one_team_idx on public.team_members (user_id);

create table if not exists public.team_invites (
  id uuid primary key default gen_random_uuid(),
  team_id uuid not null references public.teams (id) on delete cascade,
  email text not null,
  role text not null default 'admin' check (role in ('admin')),
  token_hash text not null unique,
  status text not null default 'pending' check (status in ('pending', 'accepted', 'revoked')),
  invited_by uuid not null references auth.users (id) on delete cascade,
  created_at timestamptz not null default now(),
  expires_at timestamptz not null,
  accepted_user_id uuid null references auth.users (id) on delete set null,
  accepted_at timestamptz
);

create index if not exists team_invites_team_idx on public.team_invites (team_id);
create index if not exists team_invites_email_idx on public.team_invites (email);
-- O indice unico parcial substitui um constraint. A expiracao nao pode entrar no
-- predicado: now() e STABLE e um CREATE INDEX exige predicado IMMUTABLE, entao o
-- indice garante "um convite pendente por (equipe, email)". O reenvio de convite
-- antigo continua possivel porque create_team_invite (Seção 4) revoga antes o
-- convite vencido que ainda consta como pendente.
create unique index if not exists team_invites_pending_email_idx
  on public.team_invites (team_id, email)
  where status = 'pending';

drop trigger if exists teams_set_updated_at on public.teams;
create trigger teams_set_updated_at
  before update on public.teams
  for each row execute function public.set_updated_at();

-- ===========================================================================
-- Seção 3 — RLS, grants e helpers de membership
-- ===========================================================================
alter table public.teams enable row level security;
alter table public.team_members enable row level security;
alter table public.team_invites enable row level security;

revoke all on public.teams from anon, authenticated;
revoke all on public.team_members from anon, authenticated;
revoke all on public.team_invites from anon, authenticated;
grant select on public.teams to authenticated;
grant select on public.team_members to authenticated;
grant select on public.team_invites to authenticated;
-- Escrita exclusivamente via RPCs security definer (Seção 4).

create or replace function public.current_user_team_id()
returns uuid
language sql
stable
security definer
set search_path = ''
as $$
  select member.team_id
  from public.team_members as member
  where member.user_id = (select auth.uid())
$$;

revoke all on function public.current_user_team_id() from public, anon;
grant execute on function public.current_user_team_id() to authenticated;

create or replace function public.is_team_member(p_team_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select p_team_id is not null and exists (
    select 1
    from public.team_members as member
    where member.team_id = p_team_id
      and member.user_id = (select auth.uid())
  )
$$;

revoke all on function public.is_team_member(uuid) from public, anon;
grant execute on function public.is_team_member(uuid) to authenticated;

-- is_team_member_of: a garantia de AUTORIA que a Seção 7.2 exige no INSERT. Motivo de existir:
-- as 6 policies legadas de insert traziam `with check (auth.uid() = owner_id)` (0002:75, 0002:129,
-- 0002:211, 0002:239, 0008:61, 0008:66), e o loop de 7.1 derruba todas elas sem repor a formula.
-- A formula antiga nao pode voltar: `log_lead_status_change` (0002:138-182) e
-- `log_followup_completion` (0004:75-96) inserem lead_activities com `owner_id = new.owner_id`, ou
-- seja, o DONO DO PAI, e os dois triggers sao `security invoker` -- o membro B que muda o status do
-- lead de A grava linha com owner_id = A != auth.uid() = B, e o WCO antigo barraria o audit trail.
-- A regra que fecha a falsificacao de autoria sem quebrar esses inserts e "o autor tem de ser
-- membro da equipe da linha". Null em qualquer lado e falso: linha sem equipe ou sem autor nao e
-- aceita, entao o ramo insert nunca passa por uma clausula vacua.
-- O primeiro `and public.is_team_member(p_team_id)` nao e redundancia com a policy que chama a
-- funcao: ela e `security definer` + executavel por `authenticated`, entao `POST /rpc/is_team_member_of`
-- responderia a sonda de associacao de QUALQUER par (equipe, usuario) -- um oraculo de quem esta em
-- qual equipe, que e justo o que o `is_team_member(team_id)` de um argumento nunca foi (so fala do
-- proprio chamador). Com o guard, a funcao continua respondendo true/false para a equipe do chamador
-- (caso unico que o WCO de 7.2 exercita, porque la a primeira clausula ja exige a mesma condicao) e
-- passa a responder false para equipe alheia, sem que nenhum chamador legitimo veja diferenca.
create or replace function public.is_team_member_of(p_team_id uuid, p_user_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select p_team_id is not null and p_user_id is not null
    and public.is_team_member(p_team_id)
    and exists (
    select 1
    from public.team_members as member
    where member.team_id = p_team_id
      and member.user_id = p_user_id
  )
$$;

revoke all on function public.is_team_member_of(uuid, uuid) from public, anon;
grant execute on function public.is_team_member_of(uuid, uuid) to authenticated;

drop policy if exists teams_team_select on public.teams;
create policy teams_team_select on public.teams
  for select to authenticated using (public.is_team_member(id));

drop policy if exists team_members_team_select on public.team_members;
create policy team_members_team_select on public.team_members
  for select to authenticated using (public.is_team_member(team_id));

drop policy if exists team_invites_team_select on public.team_invites;
create policy team_invites_team_select on public.team_invites
  for select to authenticated using (public.is_team_member(team_id));

-- ===========================================================================
-- Seção 4 — RPCs de equipe e convites
-- ===========================================================================
create or replace function public.create_own_team(p_name text)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user uuid := auth.uid();
  v_team uuid;
begin
  if v_user is null then
    raise exception 'Sessão autenticada necessária.' using errcode = '42501';
  end if;
  if p_name is null or pg_catalog.char_length(pg_catalog.btrim(p_name)) < 2 then
    raise exception 'Informe um nome de equipe com pelo menos 2 caracteres.' using errcode = '22023';
  end if;
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_user::text || ':create_team', 0)
  );
  if exists (select 1 from public.team_members as m where m.user_id = v_user) then
    raise exception 'Esta conta já pertence a uma equipe.' using errcode = '23505';
  end if;
  insert into public.teams (name, founder_user_id)
    values (pg_catalog.btrim(p_name), v_user)
    returning id into v_team;
  insert into public.team_members (team_id, user_id, role)
    values (v_team, v_user, 'admin');
  return v_team;
end;
$$;

create or replace function public.rename_team(p_name text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_team uuid := public.current_user_team_id();
begin
  if v_team is null then
    raise exception 'Nenhuma equipe ativa para esta conta.' using errcode = 'P0001';
  end if;
  if p_name is null or pg_catalog.char_length(pg_catalog.btrim(p_name)) < 2 then
    raise exception 'Informe um nome de equipe com pelo menos 2 caracteres.' using errcode = '22023';
  end if;
  update public.teams set name = pg_catalog.btrim(p_name) where id = v_team;
end;
$$;

create or replace function public.list_team_snapshot()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_user uuid := auth.uid();
  v_team uuid;
begin
  if v_user is null then
    raise exception 'Sessão autenticada necessária.' using errcode = '42501';
  end if;
  select m.team_id into v_team from public.team_members as m where m.user_id = v_user;
  if v_team is null then
    return pg_catalog.jsonb_build_object(
      'team', null, 'members', '[]'::jsonb, 'invites', '[]'::jsonb,
      'generated_at', pg_catalog.now()
    );
  end if;
  return pg_catalog.jsonb_build_object(
    'team', (
      select pg_catalog.jsonb_build_object(
        'id', t.id, 'name', t.name, 'founder_user_id', t.founder_user_id,
        'created_at', t.created_at, 'updated_at', t.updated_at
      )
      from public.teams as t where t.id = v_team
    ),
    'members', (
      select pg_catalog.coalesce(
        pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
          'user_id', m.user_id,
          'email', pg_catalog.lower(u.email),
          'full_name', nullif(pg_catalog.btrim(pf.full_name), ''),
          'role', m.role,
          'joined_at', m.joined_at
        ) order by m.joined_at),
        '[]'::jsonb
      )
      from public.team_members as m
      left join auth.users as u on u.id = m.user_id
      left join public.profiles as pf on pf.id = m.user_id
      where m.team_id = v_team
    ),
    'invites', (
      select pg_catalog.coalesce(
        pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
          'id', i.id,
          'email', i.email,
          'role', i.role,
          'status', case
            when i.status = 'pending' and i.expires_at <= pg_catalog.now() then 'expired'
            else i.status
          end,
          'created_at', i.created_at,
          'accepted_at', i.accepted_at,
          'invited_by_name', nullif(pg_catalog.btrim(pf.full_name), ''),
          'expires_at', i.expires_at
        ) order by i.created_at desc),
        '[]'::jsonb
      )
      from public.team_invites as i
      left join public.profiles as pf on pf.id = i.invited_by
      where i.team_id = v_team
    ),
    'generated_at', pg_catalog.now()
  );
end;
$$;

create or replace function public.create_team_invite(p_email text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user uuid := auth.uid();
  v_team uuid;
  v_email text;
  v_token text;
  v_expires timestamptz;
  v_invite_id uuid;
begin
  if v_user is null then
    raise exception 'Sessão autenticada necessária.' using errcode = '42501';
  end if;
  v_team := public.current_user_team_id();
  if v_team is null then
    raise exception 'Ative sua equipe antes de convidar pessoas.' using errcode = 'P0001';
  end if;

  v_email := pg_catalog.lower(pg_catalog.btrim(coalesce(p_email, '')));
  if v_email = ''
     or v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then
    raise exception 'Informe um e-mail válido para o convite.' using errcode = '22023';
  end if;

  if exists (
    select 1
    from public.team_members as m
    join auth.users as u on u.id = m.user_id
    where m.team_id = v_team and pg_catalog.lower(u.email) = v_email
  ) then
    raise exception 'Essa pessoa já é membro da equipe.' using errcode = '23505';
  end if;

  if exists (
    select 1
    from public.team_members as m
    join auth.users as u on u.id = m.user_id
    where pg_catalog.lower(u.email) = v_email
  ) then
    raise exception 'Esta conta já pertence a outra equipe.' using errcode = '23505';
  end if;

  if exists (
    select 1 from public.team_invites as i
    where i.team_id = v_team and i.email = v_email
      and i.status = 'pending' and i.expires_at > pg_catalog.now()
  ) then
    raise exception 'Já existe um convite pendente para esse e-mail.' using errcode = '23505';
  end if;

  -- Convite vencido que ainda consta como pendente ocuparia a vaga do indice
  -- parcial unico (Seção 2), que nao pode filtrar expiracao no predicado.
  -- Revoga-o para que o reenvio de convite antigo continue funcionando.
  update public.team_invites
    set status = 'revoked'
    where team_id = v_team and email = v_email
      and status = 'pending' and expires_at <= pg_catalog.now();

  -- Token de 64 caracteres hex: dois gen_random_uuid() concatenados sem tracos, ou seja,
  -- ~244 bits aleatorios. Somente funcoes nativas (nenhum pgcrypto).
  v_token := pg_catalog.replace(pg_catalog.gen_random_uuid()::text, '-', '')
          || pg_catalog.replace(pg_catalog.gen_random_uuid()::text, '-', '');
  v_expires := pg_catalog.now() + interval '7 days';

  insert into public.team_invites (team_id, email, role, token_hash, invited_by, expires_at)
    values (
      v_team,
      v_email,
      'admin',
      pg_catalog.encode(
        pg_catalog.sha256(pg_catalog.convert_to(v_token, 'utf8')),
        'hex'
      ),
      v_user,
      v_expires
    )
    returning id into v_invite_id;

  return pg_catalog.jsonb_build_object(
    'invite_id', v_invite_id,
    'token', v_token,
    'email', v_email,
    'expires_at', v_expires
  );
end;
$$;

create or replace function public.revoke_team_invite(p_invite_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_team uuid := public.current_user_team_id();
begin
  if v_team is null then
    raise exception 'Nenhuma equipe ativa para esta conta.' using errcode = 'P0001';
  end if;
  update public.team_invites
    set status = 'revoked'
    where id = p_invite_id and team_id = v_team and status = 'pending';
  if not found then
    raise exception 'Convite não encontrado ou não está mais pendente.' using errcode = 'P0001';
  end if;
end;
$$;

create or replace function public.preview_team_invite(p_token text)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_user uuid := auth.uid();
  v_email text;
  v_invite record;
begin
  if p_token is null or pg_catalog.char_length(p_token) < 32 then
    raise exception 'Convite inválido.' using errcode = '22023';
  end if;
  select i.team_id, i.email, i.status, i.expires_at, i.invited_by, t.name as team_name,
         nullif(pg_catalog.btrim(pf.full_name), '') as invited_by_name
    into v_invite
    from public.team_invites as i
    join public.teams as t on t.id = i.team_id
    left join public.profiles as pf on pf.id = i.invited_by
    where i.token_hash = pg_catalog.encode(
            pg_catalog.sha256(pg_catalog.convert_to(p_token, 'utf8')), 'hex');
  if not found then
    raise exception 'Convite inválido.' using errcode = 'P0001';
  end if;

  if v_user is not null then
    select pg_catalog.lower(u.email) into v_email from auth.users as u where u.id = v_user;
  end if;

  return pg_catalog.jsonb_build_object(
    'team_name', v_invite.team_name,
    'invited_by_name', v_invite.invited_by_name,
    'email', v_invite.email,
    'status', case
      when v_invite.status = 'pending' and v_invite.expires_at <= pg_catalog.now() then 'expired'
      else v_invite.status
    end,
    'expires_at', v_invite.expires_at,
    'is_mine', v_email is not null and v_email = v_invite.email
  );
end;
$$;

create or replace function public.accept_team_invite(p_token text)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user uuid := auth.uid();
  v_email text;
  v_invite record;
begin
  if v_user is null then
    raise exception 'Sessão autenticada necessária.' using errcode = '42501';
  end if;
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(coalesce(p_token, 'none'), 0)
  );

  select i.id, i.team_id, i.email, i.status, i.expires_at, i.invited_by
    into v_invite
    from public.team_invites as i
    where i.token_hash = pg_catalog.encode(
            pg_catalog.sha256(pg_catalog.convert_to(coalesce(p_token, ''), 'utf8')), 'hex');
  if not found then
    raise exception 'Convite inválido.' using errcode = 'P0001';
  end if;
  if v_invite.status <> 'pending' then
    raise exception 'Este convite já foi utilizado ou revogado.' using errcode = '23505';
  end if;
  if v_invite.expires_at <= pg_catalog.now() then
    raise exception 'Este convite expirou. Peça um novo ao administrador.' using errcode = 'P0001';
  end if;

  select pg_catalog.lower(u.email) into v_email from auth.users as u where u.id = v_user;
  if v_email is distinct from v_invite.email then
    raise exception 'Este convite foi emitido para outro e-mail.' using errcode = '42501';
  end if;
  if exists (select 1 from public.team_members as m where m.user_id = v_user) then
    raise exception 'Esta conta já pertence a uma equipe.' using errcode = '23505';
  end if;

  insert into public.team_members (team_id, user_id, role, invited_by)
    values (v_invite.team_id, v_user, 'admin', v_invite.invited_by);
  update public.team_invites
    set status = 'accepted', accepted_user_id = (select auth.uid()), accepted_at = pg_catalog.now()
    where id = v_invite.id;
  return v_invite.team_id;
end;
$$;

revoke all on function
  public.create_own_team(text), public.rename_team(text), public.list_team_snapshot(),
  public.create_team_invite(text), public.revoke_team_invite(uuid),
  public.preview_team_invite(text), public.accept_team_invite(text)
from public, anon;
grant execute on function
  public.create_own_team(text), public.rename_team(text), public.list_team_snapshot(),
  public.create_team_invite(text), public.revoke_team_invite(uuid),
  public.accept_team_invite(text)
to authenticated;
-- preview_team_invite permanece EXECUTABLE por anon: a página de convite é pública.
grant execute on function public.preview_team_invite(text) to anon, authenticated;

-- ===========================================================================
-- Seção 5 — team_id e ultima alteração nas 16 tabelas de negocio
-- ===========================================================================
-- created_by NAO nasce aqui: owner_id ja e o autor da linha e uma coluna identica seria
-- codigo morto. As duas tabelas que ja tinham created_by proprio (client_activities em
-- 0006:194 e financial_payments em 0009:51) mantem a coluna e o check existentes.
-- As colunas entram NULABLES de proposito: o not null so vale depois do backfill da
-- Seção 6, senão as linhas históricas fariam o ALTER abortar.
--
-- CONTRATO DE ERRO da UI (o que o usuario ve quando nao tem equipe). Depois do
-- `set not null` + `set default public.current_user_team_id()` da Seção 6, um usuario
-- autenticado SEM equipe que gravar direto pela anon key recebe:
--   * 23502 (null_value) -- "null value in column \"team_id\" ... violates not-null constraint", ou
--   * 42501 (insufficient_privilege) -- da policy `with check (is_team_member(team_id))`.
-- A ORDEM nao e contratual: depende de o planner avaliar o NOT NULL antes do WithCheckOption da
-- policy. O harness reconhece os dois (supabase/tests/etapa3_teams.sql, caso t7, aceita 42501 ou
-- 23502 com justificativa). A mensagem humana combinada para os dois casos e:
--   "Equipe não ativa: crie sua equipe ou aceite um convite."
-- Escrita direta afetada hoje (front-end que inserta/updateia sem RPC). Lista revalidada com
-- `grep -n ".insert(\|.update(\|.delete(\|.upsert(" src/services/*.ts` cruzado com as 16 tabelas:
--   src/services/leadService.ts:145 (insert), :155-160 e :176 (update), :167 (delete);
--   src/services/projectTaskService.ts:47 (insert), :55 (update), :62 (delete);
--   src/services/projectRevisionService.ts:43 (insert), :51 (update);
--   src/services/activityService.ts:57-58 (insert em lead_activities);
--   src/services/digitalCheckService.ts:13-21 (upsert em lead_digital_checks) e :25-26 (update em
--     leads, no ramo `if (verified)`).
-- Sao 12 pontos. Os tres ultimos escrevem exatamente nas tabelas do C1 (lead_activities,
-- lead_digital_checks) e na tabela de controle (leads) e faltavam na lista do round 1, que era a
-- base do mapper de erro das Tasks 7-10. settingsService.ts:38 e :46 ficam fora de proposito:
-- profiles e user_settings continuam pessoais e nao ganham team_id.
-- O MAPPER desses SQLSTATEs para a mensagem acima AINDA NAO EXISTE: grep de 23502/42501/23505 em
-- src/ devolve zero ocorrencias. Ele e requisito da task de frontend que consumir a pagina
-- /equipe (Task 7-10 do WP4), nao desta task, que e de escopo SQL. Nao criar nada em src/ aqui.
do $$
declare
  v_tbl text;
begin
  foreach v_tbl in array array[
    'leads', 'lead_activities', 'lead_followups', 'lead_digital_checks',
    'clients', 'lead_client_links', 'contracts', 'projects', 'client_activities',
    'project_tasks', 'project_revisions',
    'expense_categories', 'contract_installments',
    'financial_payments', 'financial_payment_allocations', 'financial_expenses'
  ] loop
    execute format('alter table public.%I add column if not exists team_id uuid', v_tbl);
    execute format('alter table public.%I add column if not exists updated_by uuid', v_tbl);
  end loop;
end $$;

-- ===========================================================================
-- Seção 6 — Migracao dos dados existentes: uma equipe por owner_id
-- ===========================================================================
-- O nome da equipe sai do perfil, senao do prefixo do e-mail, senao de um rotulo fixo.
-- O left(..., 60) e obrigatorio: profiles.full_name nao tem cap de comprimento (0001:6)
-- e teams.name exige char_length(btrim(name)) between 2 and 60 (Seção 2), entao um perfil
-- antigo com nome longo estouraria o check e derrubaria a migration inteira.
-- O select faz parte do insert porque os aliases pf/u precisam de uma clausula FROM:
-- sem ela o bloco original nao compila (missing FROM-clause entry for table "pf").
-- Dois efeitos colaterais contratuais desta Seção 6, que ela e de uso unico:
--   (a) o nome da equipe e derivado do perfil/e-mail NO INSTANTE em que aquele dono e processado.
--       Um dono que so aparecer numa reaplicacao posterior, ou a mesma migration rodada sobre
--       outro snapshot do banco com perfil editado no meio, gera teams.name diferente: o guard
--       abaixo impede a segunda equipe, mas nao reancora nem renomeia o que ja foi gravado.
--   (b) um dono que ja entrou na equipe de outro por convite tem o legado inteiro MESCLADO naquela
--       equipe ("uma pessoa, uma equipe", indice team_members_one_team_idx da Seção 2). Essa e a
--       decisao contratual da spec, nao um bug do backfill: quem aceita convite antes da migration
--       assume os dados do outro dono no mesmo escopo de visibilidade.
do $$
declare
  v_owner record;
  v_team uuid;
  v_name text;
begin
  for v_owner in
    select distinct owner_id from (
      select owner_id from public.leads
      union all select owner_id from public.lead_activities
      union all select owner_id from public.lead_followups
      union all select owner_id from public.lead_digital_checks
      union all select owner_id from public.clients
      union all select owner_id from public.lead_client_links
      union all select owner_id from public.contracts
      union all select owner_id from public.projects
      union all select owner_id from public.client_activities
      union all select owner_id from public.project_tasks
      union all select owner_id from public.project_revisions
      union all select owner_id from public.expense_categories
      union all select owner_id from public.contract_installments
      union all select owner_id from public.financial_payments
      union all select owner_id from public.financial_payment_allocations
      union all select owner_id from public.financial_expenses
    ) as owners
    where owner_id is not null
  loop
    if exists (select 1 from public.team_members as m where m.user_id = v_owner.owner_id) then
      continue;
    end if;
    select pg_catalog.left(
             pg_catalog.coalesce(
               pg_catalog.nullif(pg_catalog.btrim(pf.full_name), ''),
               pg_catalog.split_part(pg_catalog.lower(u.email), '@', 1),
               'Equipe'
             ) || ' — Equipe',
             60
           )
      into v_name
      from auth.users as u
      left join public.profiles as pf on pf.id = u.id
      where u.id = v_owner.owner_id;

    insert into public.teams (name, founder_user_id)
      values (pg_catalog.coalesce(v_name, 'Equipe'), v_owner.owner_id)
      returning id into v_team;
    insert into public.team_members (team_id, user_id, role)
      values (v_team, v_owner.owner_id, 'admin');
  end loop;
end $$;

do $$
declare
  v_tbl text;
begin
  foreach v_tbl in array array[
    'leads', 'lead_activities', 'lead_followups', 'lead_digital_checks',
    'clients', 'lead_client_links', 'contracts', 'projects', 'client_activities',
    'project_tasks', 'project_revisions',
    'expense_categories', 'contract_installments',
    'financial_payments', 'financial_payment_allocations', 'financial_expenses'
  ] loop
    -- O carimbo de team_id NAO e edicao do usuario: os triggers legados de updated_at
    -- (0001:52-60) e o sync de next_contact_at (0004:71-73, after update for each row, nao
    -- column-scoped) reescreveriam updated_at de todo o banco e cascateariam UPDATEs em
    -- leads. DISABLE TRIGGER USER nao desliga os triggers de integridade referencial, e o que
    -- devolve os demais e o `enable trigger user` explicito logo abaixo -- nao o commit: o
    -- rollback so importa no caminho de erro, em que o alter table nem chega a valer para
    -- nenhuma linha. Nessa altura os triggers 00_stamp_team e 01_guard_team desta Seção 8 ainda
    -- nao existem, entao nada necessario e silenciado. Dentro da mesma janela o disable tambem
    -- alcanca project_tasks_lock_mutations (0008:721-722), que e `for each statement`: o loop de
    -- backfill nao concorre com escrita de negocio, entao o carimbo nao muda de resultado, mas o
    -- efeito precisa estar escrito aqui.
    execute format('alter table public.%I disable trigger user', v_tbl);
    execute format(
      'update public.%I as row set team_id = m.team_id '
      'from public.team_members as m where m.user_id = row.owner_id and row.team_id is null',
      v_tbl
    );
    execute format('alter table public.%I enable trigger user', v_tbl);
    execute format('create index if not exists %I on public.%I using btree (team_id)',
                   v_tbl || '_team_id_idx', v_tbl);
  end loop;
end $$;

-- Nenhum registro de negocio pode ficar fora de uma equipe.
do $$
declare
  v_tbl text;
  v_orphans bigint;
begin
  foreach v_tbl in array array[
    'leads', 'lead_activities', 'lead_followups', 'lead_digital_checks',
    'clients', 'lead_client_links', 'contracts', 'projects', 'client_activities',
    'project_tasks', 'project_revisions',
    'expense_categories', 'contract_installments',
    'financial_payments', 'financial_payment_allocations', 'financial_expenses'
  ] loop
    execute format('select count(*) from public.%I where team_id is null', v_tbl) into v_orphans;
    if v_orphans > 0 then
      raise exception 'Backfill incompleto: % rows sem team_id em public.%', v_orphans, v_tbl
        using errcode = 'P0001';
    end if;
    execute format('alter table public.%I alter column team_id set not null', v_tbl);
    execute format('alter table public.%I alter column team_id set default public.current_user_team_id()', v_tbl);
  end loop;
end $$;

-- ===========================================================================
-- Seção 6.5 — Integridade referencial composta passa a ser keyed por equipe
-- ===========================================================================
-- Ordem obrigatoria: primeiro as chaves unicas de pai em team_id, depois a FK da propria
-- coluna de fronteira, depois o re-key das 19 FKs compostas (6.5.3) e das 3 FKs simples de
-- filho de lead (6.5.4), por ultimo as duas auditorias: compostas (6.5.5) e simples (6.5.6).
-- As chaves (owner_id, ...) existentes PERMANECEM: os inserts das RPCs ainda listam
-- owner_id e os indices historicos continuam validos.
-- 6.5.1 Chaves únicas de pai em (team_id, ...) exigidas pelas 19 FKs.
alter table public.leads
  add constraint leads_team_id_id_key unique (team_id, id);
alter table public.clients
  add constraint clients_team_id_id_key unique (team_id, id);
alter table public.lead_client_links
  add constraint lead_client_links_team_id_id_key unique (team_id, id);
alter table public.contracts
  add constraint contracts_team_id_id_key unique (team_id, id),
  add constraint contracts_team_client_id_key unique (team_id, client_id, id);
alter table public.projects
  add constraint projects_team_id_id_key unique (team_id, id),
  add constraint projects_team_client_id_key unique (team_id, client_id, id);
alter table public.expense_categories
  add constraint expense_categories_team_id_id_key unique (team_id, id);
alter table public.contract_installments
  add constraint contract_installments_team_contract_id_key unique (team_id, contract_id, id);
alter table public.financial_payments
  add constraint financial_payments_team_contract_id_key unique (team_id, contract_id, id);

-- 6.5.2 FK da própria coluna de fronteira: equipe com dado não é apagável.
alter table public.leads
  add constraint leads_team_id_fk foreign key (team_id)
  references public.teams (id) on delete restrict;
alter table public.lead_activities
  add constraint lead_activities_team_id_fk foreign key (team_id)
  references public.teams (id) on delete restrict;
alter table public.lead_followups
  add constraint lead_followups_team_id_fk foreign key (team_id)
  references public.teams (id) on delete restrict;
alter table public.lead_digital_checks
  add constraint lead_digital_checks_team_id_fk foreign key (team_id)
  references public.teams (id) on delete restrict;
alter table public.clients
  add constraint clients_team_id_fk foreign key (team_id)
  references public.teams (id) on delete restrict;
alter table public.lead_client_links
  add constraint lead_client_links_team_id_fk foreign key (team_id)
  references public.teams (id) on delete restrict;
alter table public.contracts
  add constraint contracts_team_id_fk foreign key (team_id)
  references public.teams (id) on delete restrict;
alter table public.projects
  add constraint projects_team_id_fk foreign key (team_id)
  references public.teams (id) on delete restrict;
alter table public.client_activities
  add constraint client_activities_team_id_fk foreign key (team_id)
  references public.teams (id) on delete restrict;
alter table public.project_tasks
  add constraint project_tasks_team_id_fk foreign key (team_id)
  references public.teams (id) on delete restrict;
alter table public.project_revisions
  add constraint project_revisions_team_id_fk foreign key (team_id)
  references public.teams (id) on delete restrict;
alter table public.expense_categories
  add constraint expense_categories_team_id_fk foreign key (team_id)
  references public.teams (id) on delete restrict;
alter table public.contract_installments
  add constraint contract_installments_team_id_fk foreign key (team_id)
  references public.teams (id) on delete restrict;
alter table public.financial_payments
  add constraint financial_payments_team_id_fk foreign key (team_id)
  references public.teams (id) on delete restrict;
alter table public.financial_payment_allocations
  add constraint financial_payment_allocations_team_id_fk foreign key (team_id)
  references public.teams (id) on delete restrict;
alter table public.financial_expenses
  add constraint financial_expenses_team_id_fk foreign key (team_id)
  references public.teams (id) on delete restrict;

-- 6.5.3 Drop das 19 FKs keyed por owner e recriação keyed por equipe.
-- Casade igual à original em cada par (mantida de 0006/0008/0009):
-- cascade = lead_client_links.lead_id (0006:98), client_activities.client_id (0006:197),
--           project_tasks.project_id (0008:23), project_revisions.project_id (0008:46),
--           contract_installments.contract_id (0009:34). Todo o resto é restrict.
alter table public.lead_client_links
  drop constraint lead_client_links_lead_owner_fk,
  add constraint lead_client_links_lead_team_fk foreign key (team_id, lead_id)
    references public.leads (team_id, id) on delete cascade;
alter table public.lead_client_links
  drop constraint lead_client_links_client_owner_fk,
  add constraint lead_client_links_client_team_fk foreign key (team_id, client_id)
    references public.clients (team_id, id) on delete restrict;
alter table public.contracts
  drop constraint contracts_client_owner_fk,
  add constraint contracts_client_team_fk foreign key (team_id, client_id)
    references public.clients (team_id, id) on delete restrict;
alter table public.contracts
  drop constraint contracts_source_link_owner_fk,
  add constraint contracts_source_link_team_fk foreign key (team_id, source_link_id)
    references public.lead_client_links (team_id, id) on delete restrict;
alter table public.projects
  drop constraint projects_contract_owner_fk,
  add constraint projects_contract_team_fk foreign key (team_id, client_id, contract_id)
    references public.contracts (team_id, client_id, id) on delete restrict;
alter table public.projects
  drop constraint projects_source_link_owner_fk,
  add constraint projects_source_link_team_fk foreign key (team_id, source_link_id)
    references public.lead_client_links (team_id, id) on delete restrict;
alter table public.client_activities
  drop constraint client_activities_client_owner_fk,
  add constraint client_activities_client_team_fk foreign key (team_id, client_id)
    references public.clients (team_id, id) on delete cascade;
alter table public.client_activities
  drop constraint client_activities_project_owner_fk,
  add constraint client_activities_project_team_fk foreign key (team_id, client_id, project_id)
    references public.projects (team_id, client_id, id) on delete restrict;
alter table public.client_activities
  drop constraint client_activities_contract_owner_fk,
  add constraint client_activities_contract_team_fk foreign key (team_id, client_id, contract_id)
    references public.contracts (team_id, client_id, id) on delete restrict;
alter table public.project_tasks
  drop constraint project_tasks_project_owner_fk,
  add constraint project_tasks_project_team_fk foreign key (team_id, project_id)
    references public.projects (team_id, id) on delete cascade;
alter table public.project_revisions
  drop constraint project_revisions_project_owner_fk,
  add constraint project_revisions_project_team_fk foreign key (team_id, project_id)
    references public.projects (team_id, id) on delete cascade;
alter table public.contract_installments
  drop constraint contract_installments_contract_owner_fk,
  add constraint contract_installments_contract_team_fk foreign key (team_id, contract_id)
    references public.contracts (team_id, id) on delete cascade;
alter table public.financial_payments
  drop constraint financial_payments_contract_owner_fk,
  add constraint financial_payments_contract_team_fk foreign key (team_id, contract_id)
    references public.contracts (team_id, id) on delete restrict;
alter table public.financial_payments
  drop constraint financial_payments_related_owner_fk,
  add constraint financial_payments_related_team_fk foreign key (team_id, contract_id, related_payment_id)
    references public.financial_payments (team_id, contract_id, id) on delete restrict;
alter table public.financial_payment_allocations
  drop constraint financial_payment_allocations_payment_owner_fk,
  add constraint financial_payment_allocations_payment_team_fk foreign key (team_id, contract_id, payment_id)
    references public.financial_payments (team_id, contract_id, id) on delete restrict;
alter table public.financial_payment_allocations
  drop constraint financial_payment_allocations_installment_owner_fk,
  add constraint financial_payment_allocations_installment_team_fk foreign key (team_id, contract_id, installment_id)
    references public.contract_installments (team_id, contract_id, id) on delete restrict;
alter table public.financial_expenses
  drop constraint financial_expenses_category_owner_fk,
  add constraint financial_expenses_category_team_fk foreign key (team_id, category_id)
    references public.expense_categories (team_id, id) on delete restrict;
alter table public.financial_expenses
  drop constraint financial_expenses_project_owner_fk,
  add constraint financial_expenses_project_team_fk foreign key (team_id, project_id)
    references public.projects (team_id, id) on delete restrict;
alter table public.financial_expenses
  drop constraint financial_expenses_contract_owner_fk,
  add constraint financial_expenses_contract_team_fk foreign key (team_id, contract_id)
    references public.contracts (team_id, id) on delete restrict;

-- 6.5.4 As tres FKs simples de filho de lead passam a compostas.
-- Estas sao as unicas tres FKs simples entre tabelas de negocio do repo (0002:106, 0002:190,
-- 0002:224). Antes da Seção 7 a garantia de que o filho apontava para um lead do chamador era
-- a policy `with check (... and public.owns_lead(lead_id))` (0002:127-134, 209-216, 237-244).
-- A Seção 7 derruba essas 12 policies (15 clauses de owns_lead: 0002:127,129,131,132,134 e as
-- mesmas cinco em 209-216 e 237-244) e repoe apenas is_team_member(team_id) sobre a propria
-- linha, que e sempre a equipe do chamador (default/trigger). Sem este re-key, um membro da
-- equipe B grava `lead_digital_checks (team_id = B, lead_id = lead da equipe A)`; a linha fica
-- invisivel para A e, como a tabela tem unique (lead_id, item) (0002:230), um membro legitimo
-- de A passa a receber 23505 ao salvar o proprio check. O cascade de 0002 esta preservado.
-- Os nomes das constraints sao os automaticos do inline references de 0002; nenhum migration
-- posterior as renomeou ou derrubou (grep de drop constraint / rename constraint em 0001-0010
-- so devolve lead_activities_type_check, em 0006:37).
-- NAO "corrigir" o unique: o unique (lead_id, item) de 0002:230 fica como esta. leads.id e
-- globalmente unico, entao unique (lead_id, item) ja e mais estrito que um hipotetico
-- unique (team_id, lead_id, item); trocar para a forma com team_id afrouxaria a garantia.
alter table public.lead_activities
  drop constraint lead_activities_lead_id_fkey,
  add constraint lead_activities_lead_team_fk foreign key (team_id, lead_id)
    references public.leads (team_id, id) on delete cascade;
alter table public.lead_followups
  drop constraint lead_followups_lead_id_fkey,
  add constraint lead_followups_lead_team_fk foreign key (team_id, lead_id)
    references public.leads (team_id, id) on delete cascade;
alter table public.lead_digital_checks
  drop constraint lead_digital_checks_lead_id_fkey,
  add constraint lead_digital_checks_lead_team_fk foreign key (team_id, lead_id)
    references public.leads (team_id, id) on delete cascade;

-- 6.5.5 Auditoria: nenhuma FK composta pode continuar keyed por owner_id.
do $$
declare
  v_row record;
begin
  for v_row in
    select con.conname, cls.relname as tablename,
           pg_catalog.pg_get_constraintdef(con.oid) as def
    from pg_catalog.pg_constraint as con
      join pg_catalog.pg_class as cls on cls.oid = con.conrelid
      join pg_catalog.pg_namespace as ns on ns.oid = cls.relnamespace
    where ns.nspname = 'public' and con.contype = 'f'
      and pg_catalog.pg_get_constraintdef(con.oid) ilike '%(owner_id,%'
  loop
    raise exception 'FK composta ainda keyed por owner: %.%', v_row.tablename, v_row.conname
      using errcode = 'P0001';
  end loop;
end $$;

-- 6.5.6 Auditoria: nenhuma FK entre tabelas de negocio pode continuar simples.
-- A auditoria acima so ve FKs compostas keyed por (owner_id, ...). Uma FK simples como
-- lead_activities_lead_id -> leads(id) nao e vista por ela, e era exatamente o C1 desta task.
-- FKs para public.teams (a coluna de fronteira) e para auth.users/public.profiles ficam fora
-- por definicao: seus pais nao estao na lista de tabelas de negocio.
-- O predicado array_length(conkey, 1) = 1 nao captura nenhuma das 22 FKs compostas re-keyadas
-- em 6.5.3 e 6.5.4 -- incluidas as duas de financial_payment_allocations (payment_id e
-- installment_id, cada uma com tres colunas em conkey) -- entao qualquer hit aqui e uma FK
-- simples entre tabela de negocio e tabela de negocio, ou seja: tenant ainda garantido so por
-- policy. A lista de 16 tabelas replica os arrays da Seção 6: a uniao de owner_ids
-- (0011:602-617), o do backfill (0011:650-654) e o do gate de orfaos (0011:686-690); o array
-- desta propria auditoria nao e um array nomeado -- esta inline nos dois `cls.relname in (...)`
-- abaixo.
do $$
declare
  v_row record;
begin
  for v_row in
    select cls.relname as tablename, con.conname,
           pg_catalog.pg_get_constraintdef(con.oid) as def
    from pg_catalog.pg_constraint as con
      join pg_catalog.pg_class as cls on cls.oid = con.conrelid
      join pg_catalog.pg_class as pcls on pcls.oid = con.confrelid
      join pg_catalog.pg_namespace as ns on ns.oid = cls.relnamespace
      join pg_catalog.pg_namespace as pns on pns.oid = pcls.relnamespace
    where ns.nspname = 'public' and pns.nspname = 'public'
      and con.contype = 'f'
      and array_length(con.conkey, 1) = 1
      and cls.relname in ('leads','lead_activities','lead_followups','lead_digital_checks',
        'clients','lead_client_links','contracts','projects','client_activities',
        'project_tasks','project_revisions','expense_categories','contract_installments',
        'financial_payments','financial_payment_allocations','financial_expenses')
      and pcls.relname in ('leads','lead_activities','lead_followups','lead_digital_checks',
        'clients','lead_client_links','contracts','projects','client_activities',
        'project_tasks','project_revisions','expense_categories','contract_installments',
        'financial_payments','financial_payment_allocations','financial_expenses')
  loop
    raise exception 'FK simples entre tabelas de negocio continua sem team_id: %.% (%)',
      v_row.tablename, v_row.conname, v_row.def
      using errcode = 'P0001';
  end loop;
end $$;

-- ===========================================================================
-- Seção 7 — Policies por equipe nas tabelas de negocio
-- ===========================================================================
-- 7.1 Audita antes de derrubar: nenhuma policy fora do padrao owner pode existir.
-- O loop so faz DROP depois de checar a linha: policy desconhecida aborta a transacao
-- inteira antes de qualquer destruicao. user_settings (4 policies) e profiles (2) ficam
-- de fora por nao estarem na lista: preferencia e perfil continuam owner_id = auth.uid().
-- Escopo desta auditoria: ela vale no instante em que roda e so olha as 16 tabelas da lista.
-- A auditoria permanente de que NENHUMA policy com owner_id sobrevive ao final da migration e
-- da Task 6, que e dona do commit; e do gate final -- as Tasks 5 e 6 ainda vao criar policies
-- (Seção 9/10) depois deste ponto, entao um "zero policies owner_id" aqui seria falso verde.
do $$
declare
  v_row record;
begin
  for v_row in
    select tablename, policyname, qual, with_check, cmd
    from pg_catalog.pg_policies
    where schemaname = 'public'
      and tablename in (
        'leads', 'lead_activities', 'lead_followups', 'lead_digital_checks',
        'clients', 'lead_client_links', 'contracts', 'projects', 'client_activities',
        'project_tasks', 'project_revisions',
        'expense_categories', 'contract_installments',
        'financial_payments', 'financial_payment_allocations', 'financial_expenses'
      )
  loop
    if coalesce(v_row.qual, '') || coalesce(v_row.with_check, '')
       not ilike '%owner_id%'
       and coalesce(v_row.qual, '') || coalesce(v_row.with_check, '')
           not ilike '%owns_lead%'
       and coalesce(v_row.qual, '') || coalesce(v_row.with_check, '')
           not ilike '%team_id%' then
      raise exception 'Policy inesperada % on %: "%". Auditar manualmente antes de aplicar 0011.',
        v_row.policyname, v_row.tablename, coalesce(v_row.qual, v_row.with_check, '')
        using errcode = 'P0001';
    end if;
    execute format('drop policy %I on public.%I', v_row.policyname, v_row.tablename);
  end loop;
end $$;

-- 7.2 Recria as policies pelo critério de equipe.
-- O que esta troca repoe, e o que ela deliberadamente nao repoe:
--   * PERTENCA + AUTORIA no insert. Cada ramo de insert passa a exigir
--     `is_team_member(team_id) and is_team_member_of(team_id, owner_id)`. A primeira clausula e o
--     criterio de equipe; a segunda e o substituto do `with check (auth.uid() = owner_id)` legado
--     (0002:75, 129, 211, 239; 0008:61, 66) que 7.1 derruba. Nao e a mesma formula, e nao pode ser:
--     os triggers de audit trail escrevem com o owner_id do pai (ver o comentario da funcao
--     is_team_member_of na Seção 3). Sem a segunda clausula, um membro forjaria o autor de
--     qualquer linha da propria equipe -- e autor e o dado que a UI de autoria exibe.
--   * O ramo UPDATE NAO recebe a clausula, de decisao, e nao por esquecimento:
--     `guard_team_immutable` (Seção 8) ja impede alterar owner_id
--     (`new.owner_id is distinct from old.owner_id`), entao num UPDATE o valor testado e sempre o
--     da propria linha -- ou ele ja passou pelo WCO de insert, ou veio do backfill da Seção 6, que
--     carimba `team_id = m.team_id where m.user_id = row.owner_id`, o que faz "autor e da equipe da
--     linha" valer por construcao para todo dado legado. Somar a clausula ao update custaria um
--     lookup em team_members por UPDATE sem barrar nada de novo, e passaria a impedir a edicao de
--     linhas cujo autor nao e mais da equipe -- hipotese que nao existe neste WP: remover membro nao
--     esta implementado (a pagina `/equipe`, Task 8, diz isso em texto) e o ciclo de vida do membro
--     fica para o pacote de Seguranca. Terceiro motivo,
--     de evidence: o caso t9 do harness ataca exatamente esse update
--     (`set owner_id = <outro membro>` esperado em 42501) e atribui a rejeicao ao GUARD; com a
--     clausula no update, o mesmo 42501 passaria a poder vir das duas fontes e o caso deixaria de
--     provar o objeto que afirma provar. O ponto unico de entrada e o insert: quem entra, entra com
--     autor da equipe; quem edita, nao troca de autor.
--   * Nada disso vale para o DONO DA MESA: RLS nao se aplica ao owner da tabela, entao os RPCs
--     `security definer` (que escrevem com o dono do pai) e o `set local role postgres` do harness
--     continuam gravando owner_id literal. E por isso a garantia entrou na policy, nao num trigger
--     `before insert` -- trigger de usuario dispara ate para o postgres e quebraria a bateria
--     inteira, que cria fixture com autoridades fora de qualquer equipe criada por RPC.
-- A matriz de operacoes espelha os grants fisicos de cada tabela (leads e as tres tabelas
-- filhas de lead + project_tasks tem select/insert/update/delete; project_revisions tem
-- grant select, insert, update em 0008:58 e por isso nao ganha delete; as outras dez sao
-- select-only para authenticated desde 0006:221-225 e 0009:156-160, porque a escrita delas
-- so acontece dentro das RPCs security definer).
do $$
declare
  v_row record;
begin
  for v_row in
    select * from (values
      ('leads', 'select,insert,update,delete'),
      ('lead_activities', 'select,insert,update,delete'),
      ('lead_followups', 'select,insert,update,delete'),
      ('lead_digital_checks', 'select,insert,update,delete'),
      ('clients', 'select'),
      ('lead_client_links', 'select'),
      ('contracts', 'select'),
      ('projects', 'select'),
      ('client_activities', 'select'),
      ('project_tasks', 'select,insert,update,delete'),
      ('project_revisions', 'select,insert,update'),
      ('expense_categories', 'select'),
      ('contract_installments', 'select'),
      ('financial_payments', 'select'),
      ('financial_payment_allocations', 'select'),
      ('financial_expenses', 'select')
    ) as t(tbl, ops)
  loop
    if pg_catalog.position('select' in v_row.ops) > 0 then
      execute format(
        'drop policy if exists %I on public.%I', v_row.tbl || '_team_select', v_row.tbl);
      execute format(
        'create policy %I on public.%I for select to authenticated '
        'using (public.is_team_member(team_id))',
        v_row.tbl || '_team_select', v_row.tbl);
    end if;
    if pg_catalog.position('insert' in v_row.ops) > 0 then
      execute format(
        'drop policy if exists %I on public.%I', v_row.tbl || '_team_insert', v_row.tbl);
      execute format(
        'create policy %I on public.%I for insert to authenticated '
        'with check (public.is_team_member(team_id) and public.is_team_member_of(team_id, owner_id))',
        v_row.tbl || '_team_insert', v_row.tbl);
    end if;
    if pg_catalog.position('update' in v_row.ops) > 0 then
      execute format(
        'drop policy if exists %I on public.%I', v_row.tbl || '_team_update', v_row.tbl);
      execute format(
        'create policy %I on public.%I for update to authenticated '
        'using (public.is_team_member(team_id)) '
        'with check (public.is_team_member(team_id))',
        v_row.tbl || '_team_update', v_row.tbl);
    end if;
    if pg_catalog.position('delete' in v_row.ops) > 0 then
      execute format(
        'drop policy if exists %I on public.%I', v_row.tbl || '_team_delete', v_row.tbl);
      execute format(
        'create policy %I on public.%I for delete to authenticated '
        'using (public.is_team_member(team_id))',
        v_row.tbl || '_team_delete', v_row.tbl);
    end if;
  end loop;
end $$;

-- 7.3 `public.owns_lead` deixa de ser porta de entrada: revogar execução.
-- A função nasce em 0002:85 e e chamada por 15 clausulas de policy (using/with check)
-- distribuidas em 12 policies das tres tabelas filhas de lead -- activities, followups e
-- digital_checks, quatro policies cada (0002:126-127, 128-129, 130-132, 133-134 e os
-- espelhos em 0002:208-216 e 0002:236-244). As 12 sao todas derrubadas em 7.1. Nenhuma RPC
-- e nenhum codigo em src/ a chama: `grep -rc owns_lead supabase/migrations/*.sql` da 18 em
-- 0002 (1 definicao + 2 linhas de ACL + 15 clausulas) e 0 em 0001 e 0003 a 0010; em src/ o
-- grep nao casa nada. Sem a revogacao ela continuaria executavel por authenticated
-- (grant em 0002:101) sem nenhuma politica dependendo dela.
-- O substituto estrutural daquela garantia e a FK composta de 6.5.4: sem ela o revoke deixaria
-- as tres tabelas filhas de lead sem nada impedindo filho de equipe A apontar para lead de
-- equipe B. A clausula de autoria que a policy de insert ganhou em 7.2
-- (is_team_member_of(team_id, owner_id)) nao cobre este buraco: ela compara o autor com a equipe da
-- PROPRIA linha, nunca com a equipe do pai, entao o atacante que carimba a equipe e se declara
-- autor dela passa nas duas clausulas e e barrou pela constraint. Ver t13 do harness.
revoke all on function public.owns_lead(uuid) from public, anon, authenticated;

-- ===========================================================================
-- Seção 8 — Carimbo de equipe, última alteração e imutabilidade
-- ===========================================================================
-- Os nomes tem prefixo ordinal porque, entre triggers do MESMO momento e da MESMA granularidade
-- (row), o PostgreSQL os dispara em ordem alfabetica de nome: "00"/"01" precedem qualquer letra
-- minuscula, entao o carimbo e a guarda rodam antes dos triggers legados de negocio de cada
-- tabela (leads_set_updated_at em 0002:79, leads_enforce_next_contact_update,
-- leads_guard_converted_financials em 0006:103, project_tasks_set_timestamps, ...). O objetivo e
-- estrutural: garantir team_id/updated_by presentes antes de qualquer trigger de negocio ler a
-- linha, e nao satisfazer dependencia de team_id -- NAO existe validacao legada que leia team_id
-- (verificado estaticamente em 0001-0010: nenhuma dessas funcoes menciona a coluna).
-- project_tasks_lock_mutations (0008:721-722) e `for each statement`, entao nao participa dessa
-- ordenacao alfabetica row-level; citar triggers de statement aqui seria argumento falso.
-- Esta secao vem DEPOIS do backfill da Seção 6 de proposito: o guard bloquearia o proprio
-- update de team_id se ja existisse.
create or replace function public.stamp_team_columns()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.team_id is null then
    new.team_id := public.current_user_team_id();
  end if;
  new.updated_by := auth.uid();
  return new;
end;
$$;

create or replace function public.guard_team_immutable()
returns trigger
language plpgsql
security invoker
set search_path = ''
as $$
begin
  if new.team_id is distinct from old.team_id then
    raise exception 'Equipe não pode ser alterada.' using errcode = '42501';
  end if;
  if new.owner_id is distinct from old.owner_id then
    raise exception 'O autor da linha não pode ser alterado.' using errcode = '42501';
  end if;
  return new;
end;
$$;

-- Revogadas de public e anon, depois devolvidas a authenticated de forma explicita. O
-- grant nao abre superficie: funcao de trigger tem retorno `trigger` e o PL/pgSQL recusa
-- chamada fora do dispatch ("trigger functions can only be called as trigger"), entao
-- ninguém consegue invocar stamp/guard por SQL. Reforcar o grant e o unico jeito de
-- garantir que o disparo funciona independentemente do executor checar ou nao EXECUTE no
-- dispatch de trigger -- a bateria (casos 8, 10 e 12) abortaria com 42501 se ele checasse,
-- e o SQL Editor remoto da Task 16 e a unica execucao real deste arquivo.
revoke all on function public.stamp_team_columns() from public, anon;
revoke all on function public.guard_team_immutable() from public, anon;
grant execute on function public.stamp_team_columns() to authenticated;
grant execute on function public.guard_team_immutable() to authenticated;

do $$
declare
  v_tbl text;
begin
  foreach v_tbl in array array[
    'leads', 'lead_activities', 'lead_followups', 'lead_digital_checks',
    'clients', 'lead_client_links', 'contracts', 'projects', 'client_activities',
    'project_tasks', 'project_revisions',
    'expense_categories', 'contract_installments',
    'financial_payments', 'financial_payment_allocations', 'financial_expenses'
  ] loop
    execute format('drop trigger if exists %I on public.%I', v_tbl || '_00_stamp_team', v_tbl);
    execute format(
      'create trigger %I before insert or update on public.%I '
      'for each row execute function public.stamp_team_columns()',
      v_tbl || '_00_stamp_team', v_tbl);
    execute format('drop trigger if exists %I on public.%I', v_tbl || '_01_guard_team', v_tbl);
    execute format(
      'create trigger %I before update on public.%I '
      'for each row execute function public.guard_team_immutable()',
      v_tbl || '_01_guard_team', v_tbl);
  end loop;
end $$;

-- ===========================================================================
-- Seção 8.5 — Indices de consulta por equipe (espelhos dos indices de dono)
-- ===========================================================================
-- Colunas verificadas nas migrations de origem: financial_expenses.expense_date (0009:101),
-- financial_payments.received_at (0009:48), expense_categories.archived_at (0009:8 e usado
-- no filtro de 0009:1120), leads.next_contact_at (0002:69), lead_followups.due_at (0002:203),
-- client_activities.created_at (espelho de client_activities_client_idx em 0006:205).
create index if not exists leads_team_status_idx on public.leads (team_id, status);
create index if not exists leads_team_created_idx on public.leads (team_id, created_at desc);
create index if not exists leads_team_next_contact_idx on public.leads (team_id, next_contact_at);
create index if not exists lead_activities_team_lead_idx on public.lead_activities (team_id, lead_id, created_at desc);
create index if not exists lead_followups_team_lead_idx on public.lead_followups (team_id, lead_id);
create index if not exists lead_followups_team_due_idx on public.lead_followups (team_id, status, due_at);
create index if not exists clients_team_name_idx on public.clients (team_id, pg_catalog.lower(name));
create index if not exists contracts_team_client_idx on public.contracts (team_id, client_id);
create index if not exists contracts_team_status_idx on public.contracts (team_id, status);
create index if not exists projects_team_client_idx on public.projects (team_id, client_id);
create index if not exists projects_team_status_idx on public.projects (team_id, status);
create index if not exists project_tasks_team_project_idx on public.project_tasks (team_id, project_id);
create index if not exists client_activities_team_client_idx on public.client_activities (team_id, client_id, created_at desc);
create index if not exists financial_expenses_team_date_idx on public.financial_expenses (team_id, expense_date);
create index if not exists financial_payments_team_date_idx on public.financial_payments (team_id, received_at desc);
create index if not exists expense_categories_team_active_idx on public.expense_categories (team_id, lower(name)) where archived_at is null;

-- ===========================================================================
-- Continuação contratual (Tasks 5 e 6 anexam abaixo, na mesma transacao):
--   Seção 9 — RPCs de negocio reescritas de owner_id = auth.uid() para o criterio
--             de equipe (Task 5). Sem ela, casos 10 e 12 do harness continuam RED:
--             convert_lead_to_client filtra o lead por owner_id (0006:277) e
--             resolve_expense_client_id filtra o contrato por owner_id (0009:990).
--   Seção 10 — documentacao/gates finais e o commit; desta migration (Task 6).
-- O commit; desta migration NAO existe ainda: sem ele o arquivo nao e aplicavel em
-- isolamento, e as Seções 5 a 8.5 ja trocaram as policies por team_id -- aplicar agora e
-- sair da sessao sem commit; faria o rollback desfazer tudo (comportamento esperado).
-- As Secoes 1 a 4 sao idempotentes (if not exists / create or replace); os
-- add constraint e drop constraint da Seção 6.5 NAO sao: a aplicacao e de uso unico.
-- ===========================================================================
