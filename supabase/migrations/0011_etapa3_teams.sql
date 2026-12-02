-- WP4 — Equipe e colaboracao.
-- Aditiva em relacao a 0010. Altera policies/RPCs das tabelas de negocio.
-- Aplicar SOMENTE com backup logico previo e confirmacao explicita do usuario.
--
-- NAO APLICAR ISOLADO: este arquivo abre `begin;` (abaixo) e fecha no `commit;` escrito pela
-- Task 6 como ultima linha da Seção 11. Nenhuma parte deste arquivo forma, sozinha, uma
-- migration aplicavel em isolamento: as Seções 1 a 4 deixam o isolamento em owner_id ativo
-- enquanto team_id nao existe, e as Seções 5 a 8.5 (Task 4) ja trocaram as policies por team_id
-- enquanto os filtros owner_id = auth.uid() das RPCs de negocio so mudam na Seção 9.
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

-- Os tres revokes nomeiam `public`, como 0009:150-154 e como as funcoes deste arquivo (126, 144,
-- 181, 531): se o default privileges do schema vier TO public, a ACL traz a linha `=/` e o
-- privilegio vale para todo papel -- revoke de anon e authenticated sozinho e no-op, a linha `=/`
-- continua la e o anon segue podendo escrever na tabela, segurado só pela RLS. Retirar `public` e
-- o que da fundo a frase de baixo na ACL, e nao so no policy.
revoke all on public.teams from public, anon, authenticated;
revoke all on public.team_members from public, anon, authenticated;
revoke all on public.team_invites from public, anon, authenticated;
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
      select coalesce(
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
      select coalesce(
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
  -- Corrida do team_members_one_team_idx: o lock por token nao serializa duas abas da mesma conta com convites diferentes; trava por usuario no mesmo namespace de create_own_team (215-217).
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_user::text || ':accept', 0)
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
-- autenticado SEM equipe que gravar direto pela anon key recebe o raise do carimbo da Seção 8:
--   * 42501 (insufficient_privilege) com a frase "Equipe não ativa: crie sua equipe ou aceite um convite."
-- A resposta e deterministica porque um trigger BEFORE roda antes do check de NOT NULL (23502) e
-- antes do WITH CHECK da policy `with check (is_team_member(team_id))` -- ordem documentada do
-- PostgreSQL, nao observacao de planner: quem decide a ordem e o carimbo, e a antiga incognita de
-- "qual das duas portas chega primeiro" saiu do contrato. As duas portas continuam recusando a
-- linha (o default devolve nulo e a policy continua la), por isso o harness nao descartou os dois
-- `when`: eles viraram defesa, e o caso t7 (supabase/tests/etapa3_teams.sql) passou a assertar a
-- frase alem do codigo. Escrita direta afetada hoje (front-end que inserta/updateia sem RPC).
-- Lista revalidada com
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
-- QUEM COBRE A FRASE HOJE: nenhum mapper de SQLSTATE e necessario, e nao vai existir. O raise do
-- carimbo devolve o texto dele mesmo no `message`, e `'Equipe não ativa'` ja esta em
-- PASSTHROUGH_MARKERS de `src/lib/db.ts:20` (resolucao do item #353), entao a frase chega inteira
-- ao toast de qualquer uma das 12 escritas. Mapear 23502/42501 por codigo no front criaria a
-- segunda fonte de texto para a mesma condicao, que e justamente o que o #353 recusou.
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
             coalesce(
               nullif(pg_catalog.btrim(pf.full_name), ''),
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
      values (coalesce(v_name, 'Equipe'), v_owner.owner_id)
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
    if pg_catalog.strpos(v_row.ops, 'select') > 0 then
      execute format(
        'drop policy if exists %I on public.%I', v_row.tbl || '_team_select', v_row.tbl);
      execute format(
        'create policy %I on public.%I for select to authenticated '
        'using (public.is_team_member(team_id))',
        v_row.tbl || '_team_select', v_row.tbl);
    end if;
    if pg_catalog.strpos(v_row.ops, 'insert') > 0 then
      execute format(
        'drop policy if exists %I on public.%I', v_row.tbl || '_team_insert', v_row.tbl);
      execute format(
        'create policy %I on public.%I for insert to authenticated '
        'with check (public.is_team_member(team_id) and public.is_team_member_of(team_id, owner_id))',
        v_row.tbl || '_team_insert', v_row.tbl);
    end if;
    if pg_catalog.strpos(v_row.ops, 'update') > 0 then
      execute format(
        'drop policy if exists %I on public.%I', v_row.tbl || '_team_update', v_row.tbl);
      execute format(
        'create policy %I on public.%I for update to authenticated '
        'using (public.is_team_member(team_id)) '
        'with check (public.is_team_member(team_id))',
        v_row.tbl || '_team_update', v_row.tbl);
    end if;
    if pg_catalog.strpos(v_row.ops, 'delete') > 0 then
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
-- O segundo `if` (o raise) e onde mora o CONTRATO DE ERRO reescrito na Seção 5: quem grava direto
-- sem equipe passa a receber a frase humana com 42501 em vez de um 23502 cru ou do generic RLS,
-- porque um trigger BEFORE roda antes do check de NOT NULL e antes do WITH CHECK da policy (ordem
-- documentada do PostgreSQL). Roda em insert e em update (`before insert or update`, loop abaixo):
-- depois do `set not null` da Seção 6 nao ha linha com team_id nulo, entao o ramo so alcancaria quem
-- realmente nao tem equipe -- os RPCs da Seção 9/10/11 levantam a mesma frase antes de chegar aqui.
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
  if new.team_id is null then
    raise exception 'Equipe não ativa: crie sua equipe ou aceite um convite.' using errcode = '42501';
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
-- Continuação contratual (Tasks 5 e 6 anexaram abaixo, na mesma transacao):
--   Seção 9 e Seção 10 — RPCs de negocio reescritas de owner_id = auth.uid() para o
--             criterio de equipe e joins de relatorio re-keyed (Task 5, aplicadas abaixo).
--             Sem elas, casos 10, 12 e 14..18 do harness continuam RED:
--             convert_lead_to_client filtra o lead por autor (0006:277) e
--             resolve_expense_client_id filtra o contrato por autor (0009:990).
--             Com elas aplicadas, a expectativa desses casos e GREEN -- expectativa estatica:
--             nada deste arquivo foi executado neste checkout (sem psql e sem Docker), a leitura
--             real acontece na sessao autorizada da Task 16.
--   Seção 11 — normalizacao de e-mail e Instagram, indices unicos por equipe, trigger de
--             bloqueio de duplicidade e o RPC de pre-checagem da UI (Task 6), mais os casos
--             t19..t23 do harness. Este bloco chamava "Seção 10" a documentacao/gates finais e
--             o commit;, mas o numero ja estava tomado pela reescrita dos relatorios da Task 5:
--             a Task 6 anexou o que falta como Seção 11, sem criar uma segunda "Seção 10".
-- O commit; desta migration foi escrito pela Task 6, como ultima linha da Seção 11. Enquanto ele
-- nao existia, o arquivo nao era aplicavel em isolamento: as Seções 5 a 8.5 ja trocaram as
-- policies por team_id, entao aplicar e sair da sessao sem commit; fazia o rollback desfazer
-- tudo (comportamento esperado ate a Task 6).
-- As Secoes 1 a 4 sao idempotentes (if not exists / create or replace); os
-- add constraint e drop constraint da Seção 6.5 NAO sao: a aplicacao e de uso unico.
-- ===========================================================================

-- ===========================================================================
-- Seção 9 — Reescrita das 26 RPCs de negocio: fronteira passa a ser a equipe
-- ---------------------------------------------------------------------------
-- Derivada mecanicamente de 0006/0008/0009 (sed, Task 5) com as 6 excecoes
-- corrigidas a mao. Regras aplicadas:
--   owner_id contra v_owner          -> team_id contra v_team     (91x)
--   v_owner em hashtextextended      -> v_team                    (21x, serializa por equipe)
--   owner_id dos dois lados do join  -> team_id dos dois lados    (1x + 1x na 9.1)
--   owner_id igual a old/new da linha-> team_id igual a old/new   (1x + 4x na 9.1)
-- Os dois baldes nao se sobrepoe: 0008:136, o predicado do projeto contra a
-- propria linha, tem aparencia de join entre aliases mas e a forma old/new —
-- portanto conta so no segundo balde.
-- As 247 linhas de INSERT continuam usando v_owner := auth.uid() como autor da
-- linha; o que mudou e apenas o criterio de alcance. guard_team_immutable (Seção 8)
-- e a forca que impede reatribuir o autor depois do INSERT.
--
-- Contagem vs inventario (nao e ajuste de regra, e diferenca de universo): o
-- inventario da task mede os arquivos 0006+0008+0009 inteiros (103 / 24 / 3 / 2+3).
-- As 26 RPCs vigentes contem 91 / 21 / 1 / 1. Os 12 + 3 que faltam sao as duas
-- redefinicoes mortas de update_client (0006:523 e 0008:296), substituidas pela de
-- 0009:533 — codigo que esta secao NAO reescreve porque a extracao e por nome e a
-- versao vigente ja era a de 0009. Os 4 predicados old/new e o join que moram em
-- triggers de 0008 (0008:135, 136, 142, 243, 277) vao na subsecao 9.1 abaixo: sem
-- eles restariam predicados de isolamento por autor vivos, e a Regra 4 da task
-- pede zero.
--
-- Semantica dos advisory locks: os 21 hashtextextended sobre a equipe sao chaves de
-- pg_advisory_xact_lock, nao predicados de alcance. A serializacao passa de "por
-- autor" para "por equipe" — intencional e desejavel: parcelas de um contrato da
-- equipe precisam de serializacao independentemente de quem clicou. Consequencia
-- aceita: dois membros que gravam ao mesmo tempo competem pela mesma lock (mais
-- espera, nunca menos correcao).
--
-- Autoria preservada (regra do WP): owner_id continua auth.uid() em todo INSERT e
-- updated_by / created_by seguem o mesmo. So isolamento, hashes de idempotencia e
-- joins entre tabelas mudaram para team_id.
--
-- Guards de equipe: 18 inseridos pelo sed (forma de linha unica), 5 inseridos a mao
-- (forma multi-linha: convert_lead_to_client, create_client, archive_client,
-- update_client, get_expense_category_totals) e 1 em lock_project_task_mutations,
-- que nao levanta excecao: sem equipe nao ha lock a tomar, entao o return null ja e
-- o sinal de "nada travavel" para o chamador.
-- Mensagem unica: 'Equipe não ativa: crie sua equipe ou aceite um convite.' com
-- SQLSTATE 42501 — a Task 7 traduz este texto exato, paraphrase quebra o binding.
-- ===========================================================================
create or replace function public.guard_converted_lead_financials()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if exists (select 1 from public.lead_client_links where lead_id = old.id and team_id = old.team_id) then
    if new.contracted_value is distinct from old.contracted_value then
      raise exception 'CONVERTED_LEAD_CONTRACT_LOCKED' using errcode = '23514';
    end if;
    if new.received_value is distinct from old.received_value then
      raise exception 'CONVERTED_LEAD_RECEIVED_LOCKED' using errcode = '23514';
    end if;
  end if;
  return new;
end;
$$;
create or replace function public.convert_lead_to_client(
  p_lead_id uuid,
  p_service text,
  p_contracted_value numeric,
  p_contracted_at date,
  p_payment_method text default null,
  p_payment_terms text default null,
  p_notes text default null,
  p_project_name text default null,
  p_project_start_date date default null,
  p_project_due_date date default null
)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_owner uuid := auth.uid();
  v_team uuid := public.current_user_team_id();
  v_lead public.leads;
  v_link public.lead_client_links;
  v_client public.clients;
  v_contract public.contracts;
  v_project public.projects;
  v_cnpj text;
  v_contracted_value numeric(14,2);
begin
  if v_owner is null then
    raise exception 'Sessão autenticada necessária.' using errcode = '42501';
  end if;
  if v_team is null then
    raise exception 'Equipe não ativa: crie sua equipe ou aceite um convite.' using errcode = '42501';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_team::text || ':clients', 0)
  );
  select * into v_lead
  from public.leads
  where id = p_lead_id and team_id = v_team
  for update;
  if not found then
    raise exception 'Lead não encontrado ou acesso negado.' using errcode = '42501';
  end if;

  select * into v_link
  from public.lead_client_links
  where lead_id = p_lead_id and team_id = v_team
  for update;
  if found then
    select * into v_contract from public.contracts
      where source_link_id = v_link.id and team_id = v_team;
    select * into v_project from public.projects
      where source_link_id = v_link.id and team_id = v_team;
    return jsonb_build_object(
      'client_id', v_link.client_id,
      'link_id', v_link.id,
      'contract_id', v_contract.id,
      'project_id', v_project.id,
      'already_existed', true
    );
  end if;

  if p_service is null or pg_catalog.btrim(p_service) = '' then
    raise exception 'Informe o serviço contratado.' using errcode = '22023';
  end if;
  if p_contracted_value is null
    or p_contracted_value::text !~ '^[0-9]{1,12}(\.[0-9]{1,2})?$' then
    raise exception 'Valor contratado inválido.' using errcode = '22023';
  end if;
  v_contracted_value := p_contracted_value::numeric(14,2);
  if p_contracted_at is null then
    raise exception 'Informe a data da contratação.' using errcode = '22023';
  end if;
  if p_project_start_date is not null and p_project_due_date is not null
    and p_project_due_date < p_project_start_date then
    raise exception 'O prazo do projeto não pode anteceder o início.' using errcode = '22023';
  end if;

  v_cnpj := nullif(pg_catalog.regexp_replace(v_lead.cnpj, '[^0-9]', '', 'g'), '');
  if v_cnpj is not null then
    select * into v_client
    from public.clients
    where team_id = v_team and cnpj_digits = v_cnpj
    for update;
  end if;

  if not found then
    begin
      insert into public.clients (
        owner_id, creation_key, name, responsible_name, phone, whatsapp,
        email, cnpj, website, instagram, address, city, district, zip_code,
        state, niche, status, source, converted_at, notes
      ) values (
        v_owner, p_lead_id, v_lead.name, v_lead.responsible_name, v_lead.phone,
        v_lead.whatsapp, v_lead.email, v_lead.cnpj, v_lead.website,
        v_lead.instagram, v_lead.address, v_lead.city, v_lead.district,
        v_lead.zip_code, v_lead.state, v_lead.niche, 'active',
        coalesce(nullif(v_lead.source, ''), 'lead'), now(), p_notes
      )
      on conflict (creation_key) do nothing
      returning * into v_client;
    exception when unique_violation then
      select * into v_client from public.clients
        where team_id = v_team and cnpj_digits = v_cnpj for update;
      if not found then raise; end if;
    end;

    if not found then
      select * into v_client from public.clients
        where team_id = v_team and creation_key = p_lead_id for update;
    end if;
  end if;

  update public.leads
  set status = 'aceitou', contracted_value = v_contracted_value
  where id = p_lead_id and team_id = v_team;

  insert into public.lead_client_links (owner_id, lead_id, client_id)
  values (v_owner, p_lead_id, v_client.id)
  returning * into v_link;

  insert into public.contracts (
    owner_id, client_id, source_link_id, service, total_value,
    contracted_at, payment_method, payment_terms, notes
  ) values (
    v_owner, v_client.id, v_link.id, pg_catalog.btrim(p_service),
    v_contracted_value, p_contracted_at, nullif(pg_catalog.btrim(p_payment_method), ''),
    nullif(pg_catalog.btrim(p_payment_terms), ''), nullif(pg_catalog.btrim(p_notes), '')
  )
  returning * into v_contract;

  if nullif(pg_catalog.btrim(p_project_name), '') is not null then
    insert into public.projects (
      owner_id, client_id, contract_id, source_link_id, name, service,
      contracted_value, start_date, due_date
    ) values (
      v_owner, v_client.id, v_contract.id, v_link.id,
      pg_catalog.btrim(p_project_name), pg_catalog.btrim(p_service),
      v_contracted_value, p_project_start_date, p_project_due_date
    )
    returning * into v_project;
  end if;

  insert into public.lead_activities (owner_id, lead_id, type, description)
  values (
    v_owner, p_lead_id, 'conversao',
    'Lead convertido em cliente: ' || pg_catalog.btrim(p_service) || '.'
  );

  insert into public.client_activities (
    owner_id, client_id, contract_id, project_id, type, description, metadata
  ) values (
    v_owner, v_client.id, v_contract.id, v_project.id, 'conversion',
    'Cliente originado da conversão do lead ' || v_lead.name || '.',
    jsonb_build_object('lead_id', p_lead_id, 'link_id', v_link.id)
  );

  return jsonb_build_object(
    'client_id', v_client.id,
    'link_id', v_link.id,
    'contract_id', v_contract.id,
    'project_id', v_project.id,
    'already_existed', false
  );
end;
$$;
create or replace function public.create_client(p_payload jsonb)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_owner uuid := auth.uid();
  v_team uuid := public.current_user_team_id();
  v_key uuid;
  v_client public.clients;
  v_contract public.contracts;
  v_cnpj text;
  v_service text;
  v_total numeric(14,2);
  v_total_text text;
  v_contracted_at date;
  v_due_date date;
begin
  if v_owner is null then
    raise exception 'Sessão autenticada necessária.' using errcode = '42501';
  end if;
  if v_team is null then
    raise exception 'Equipe não ativa: crie sua equipe ou aceite um convite.' using errcode = '42501';
  end if;

  v_key := (p_payload ->> 'creation_key')::uuid;
  v_service := nullif(pg_catalog.btrim(p_payload ->> 'service'), '');
  v_total_text := nullif(pg_catalog.btrim(p_payload ->> 'total_value'), '');
  v_contracted_at := (p_payload ->> 'contracted_at')::date;
  v_due_date := nullif(p_payload ->> 'due_date', '')::date;

  if v_key is null or nullif(pg_catalog.btrim(p_payload ->> 'name'), '') is null then
    raise exception 'Informe a chave de cadastro e o nome do cliente.' using errcode = '22023';
  end if;
  if v_service is null or v_total_text is null
    or v_total_text !~ '^[0-9]{1,12}(\.[0-9]{1,2})?$' or v_contracted_at is null then
    raise exception 'Informe serviço, valor e data da contratação.' using errcode = '22023';
  end if;
  v_total := v_total_text::numeric(14,2);
  if v_due_date is not null and v_due_date < v_contracted_at then
    raise exception 'O vencimento não pode anteceder a contratação.' using errcode = '22023';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(v_team::text || ':clients', 0));
  select * into v_client from public.clients
    where team_id = v_team and creation_key = v_key for update;
  if found then
    select * into v_contract from public.contracts
      where team_id = v_team and client_id = v_client.id and creation_key = v_key;
    return jsonb_build_object(
      'client', to_jsonb(v_client), 'contract', to_jsonb(v_contract), 'already_existed', true
    );
  end if;

  v_cnpj := nullif(pg_catalog.regexp_replace(p_payload ->> 'cnpj', '[^0-9]', '', 'g'), '');
  if v_cnpj is not null then
    select * into v_client from public.clients
      where team_id = v_team and cnpj_digits = v_cnpj for update;
    if found then
      raise exception 'CLIENT_CNPJ_DUPLICATE:%', v_client.name using errcode = '23505';
    end if;
  end if;

  begin
    insert into public.clients (
      owner_id, creation_key, name, responsible_name, phone, whatsapp, email,
      cnpj, website, instagram, address, city, district, zip_code, state, niche,
      status, source, notes
    ) values (
    v_owner, v_key, pg_catalog.btrim(p_payload ->> 'name'),
    nullif(pg_catalog.btrim(p_payload ->> 'responsible_name'), ''),
    nullif(pg_catalog.btrim(p_payload ->> 'phone'), ''),
    nullif(pg_catalog.btrim(p_payload ->> 'whatsapp'), ''),
    nullif(pg_catalog.btrim(p_payload ->> 'email'), ''),
    nullif(pg_catalog.btrim(p_payload ->> 'cnpj'), ''),
    nullif(pg_catalog.btrim(p_payload ->> 'website'), ''),
    nullif(pg_catalog.btrim(p_payload ->> 'instagram'), ''),
    nullif(pg_catalog.btrim(p_payload ->> 'address'), ''),
    nullif(pg_catalog.btrim(p_payload ->> 'city'), ''),
    nullif(pg_catalog.btrim(p_payload ->> 'district'), ''),
    nullif(pg_catalog.btrim(p_payload ->> 'zip_code'), ''),
    nullif(pg_catalog.btrim(p_payload ->> 'state'), ''),
    nullif(pg_catalog.btrim(p_payload ->> 'niche'), ''),
    coalesce(nullif(p_payload ->> 'status', ''), 'active'),
    'manual', nullif(p_payload ->> 'notes', '')
    ) returning * into v_client;
  exception when unique_violation then
    if v_cnpj is not null then
      select * into v_client from public.clients
        where team_id = v_team and cnpj_digits = v_cnpj for update;
      if found then
        raise exception 'CLIENT_CNPJ_DUPLICATE:%', v_client.name using errcode = '23505';
      end if;
    end if;
    raise;
  end;

  insert into public.contracts (
    owner_id, client_id, creation_key, service, total_value, contracted_at,
    due_date, payment_method, payment_terms, notes
  ) values (
    v_owner, v_client.id, v_key, v_service, v_total, v_contracted_at,
    v_due_date, nullif(pg_catalog.btrim(p_payload ->> 'payment_method'), ''),
    nullif(pg_catalog.btrim(p_payload ->> 'payment_terms'), ''),
    nullif(p_payload ->> 'contract_notes', '')
  ) returning * into v_contract;

  insert into public.client_activities (owner_id, client_id, contract_id, type, description)
  values (v_owner, v_client.id, v_contract.id, 'note', 'Cliente e contrato inicial cadastrados.');

  return jsonb_build_object(
    'client', to_jsonb(v_client), 'contract', to_jsonb(v_contract), 'already_existed', false
  );
end;
$$;
create or replace function public.archive_client(p_client_id uuid)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_owner uuid := auth.uid();
  v_team uuid := public.current_user_team_id();
  v_client public.clients;
begin
  if v_owner is null then
    raise exception 'Sessão autenticada necessária.' using errcode = '42501';
  end if;
  if v_team is null then
    raise exception 'Equipe não ativa: crie sua equipe ou aceite um convite.' using errcode = '42501';
  end if;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(v_team::text || ':clients', 0));
  select * into v_client from public.clients
    where id = p_client_id and team_id = v_team for update;
  if not found then
    raise exception 'Cliente não encontrado ou acesso negado.' using errcode = '42501';
  end if;
  if v_client.status = 'inactive' and v_client.archived_at is not null then
    return to_jsonb(v_client);
  end if;
  update public.clients set status = 'inactive', archived_at = now()
    where id = p_client_id and team_id = v_team returning * into v_client;
  insert into public.client_activities (owner_id, client_id, type, description)
  values (v_owner, v_client.id, 'note', 'Cliente arquivado. Contratos e projetos foram preservados.');
  return to_jsonb(v_client);
end;
$$;
create or replace function public.create_project(p_payload jsonb)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_owner uuid := auth.uid();
  v_team uuid := public.current_user_team_id();
  v_client_id uuid;
  v_contract_id uuid;
  v_contract public.contracts;
  v_project public.projects;
  v_value numeric(14,2);
  v_value_text text;
  v_allocated numeric;
  v_start date;
  v_due date;
begin
  if v_owner is null then raise exception 'Sessão autenticada necessária.' using errcode = '42501'; end if;
  if v_team is null then raise exception 'Equipe não ativa: crie sua equipe ou aceite um convite.' using errcode = '42501'; end if;
  v_client_id := (p_payload ->> 'client_id')::uuid;
  v_contract_id := (p_payload ->> 'contract_id')::uuid;
  v_value_text := nullif(pg_catalog.btrim(p_payload ->> 'contracted_value'), '');
  if v_value_text is null or v_value_text !~ '^[0-9]{1,12}(\.[0-9]{1,2})?$' then
    raise exception 'Valor alocado inválido.' using errcode = '22023';
  end if;
  v_value := v_value_text::numeric(14,2);
  v_start := nullif(p_payload ->> 'start_date', '')::date;
  v_due := nullif(p_payload ->> 'due_date', '')::date;
  if nullif(pg_catalog.btrim(p_payload ->> 'name'), '') is null
    or nullif(pg_catalog.btrim(p_payload ->> 'service'), '') is null then
    raise exception 'Informe nome e serviço do projeto.' using errcode = '22023';
  end if;
  if v_start is not null and v_due is not null and v_due < v_start then
    raise exception 'O prazo não pode anteceder o início.' using errcode = '22023';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_team::text || ':contract:' || v_contract_id::text, 0)
  );
  select * into v_contract from public.contracts
    where id = v_contract_id and client_id = v_client_id and team_id = v_team and status = 'active'
    for update;
  if not found then raise exception 'Contrato ativo não encontrado para este cliente.' using errcode = '42501'; end if;

  select coalesce(sum(contracted_value), 0) into v_allocated from public.projects
    where team_id = v_team and contract_id = v_contract_id and status <> 'cancelled';
  if v_allocated + v_value > v_contract.total_value then
    raise exception 'A soma dos projetos excede o valor do contrato.' using errcode = '23514';
  end if;

  insert into public.projects (
    owner_id, client_id, contract_id, name, service, contracted_value,
    description, start_date, due_date, responsible_name, priority
  ) values (
    v_owner, v_client_id, v_contract_id, pg_catalog.btrim(p_payload ->> 'name'),
    pg_catalog.btrim(p_payload ->> 'service'), v_value,
    nullif(p_payload ->> 'description', ''), v_start, v_due,
    nullif(pg_catalog.btrim(p_payload ->> 'responsible_name'), ''),
    coalesce(nullif(p_payload ->> 'priority', ''), 'medium')
  ) returning * into v_project;

  insert into public.client_activities (owner_id, client_id, project_id, contract_id, type, description, metadata)
  values (v_owner, v_client_id, v_project.id, v_contract_id, 'note', 'Projeto criado: ' || v_project.name || '.',
    jsonb_build_object('contracted_value', v_value));
  return to_jsonb(v_project);
end;
$$;
create or replace function public.update_project(p_project_id uuid, p_payload jsonb)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_owner uuid := auth.uid();
  v_team uuid := public.current_user_team_id();
  v_project public.projects;
  v_contract public.contracts;
  v_contract_id uuid;
  v_value numeric(14,2);
  v_value_text text;
  v_allocated numeric;
  v_preserve_value boolean;
  v_start date;
  v_due date;
begin
  if v_owner is null then raise exception 'Sessão autenticada necessária.' using errcode = '42501'; end if;
  if v_team is null then raise exception 'Equipe não ativa: crie sua equipe ou aceite um convite.' using errcode = '42501'; end if;
  select contract_id into v_contract_id from public.projects
    where id = p_project_id and team_id = v_team;
  if not found then raise exception 'Projeto não encontrado ou acesso negado.' using errcode = '42501'; end if;
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_team::text || ':contract:' || v_contract_id::text, 0)
  );
  select * into v_project from public.projects where id = p_project_id and team_id = v_team for update;
  if not found then raise exception 'Projeto não encontrado ou acesso negado.' using errcode = '42501'; end if;
  select * into v_contract from public.contracts where id = v_project.contract_id and team_id = v_team for update;
  if not found or v_contract.status <> 'active' then
    raise exception 'Contrato cancelado ou inativo não permite edição do projeto.' using errcode = '42501';
  end if;

  v_value_text := nullif(pg_catalog.btrim(p_payload ->> 'contracted_value'), '');
  if v_value_text is null or v_value_text !~ '^[0-9]{1,12}(\.[0-9]{1,2})?$' then
    raise exception 'Valor alocado inválido.' using errcode = '22023';
  end if;
  v_value := v_value_text::numeric(14,2);
  v_start := nullif(p_payload ->> 'start_date', '')::date;
  v_due := nullif(p_payload ->> 'due_date', '')::date;
  if nullif(pg_catalog.btrim(p_payload ->> 'name'), '') is null
    or nullif(pg_catalog.btrim(p_payload ->> 'service'), '') is null then
    raise exception 'Informe nome e serviço do projeto.' using errcode = '22023';
  end if;
  if v_start is not null and v_due is not null and v_due < v_start then
    raise exception 'O prazo não pode anteceder o início.' using errcode = '22023';
  end if;

  v_preserve_value := v_project.status = 'cancelled';
  if v_preserve_value then
    -- Projeto cancelado não consome capacidade: preserva o valor atual sem somar o payload.
    v_value := v_project.contracted_value;
  else
    select coalesce(sum(contracted_value), 0) into v_allocated from public.projects
      where team_id = v_team and contract_id = v_project.contract_id
        and status <> 'cancelled' and id <> v_project.id;
    if v_allocated + v_value > v_contract.total_value then
      raise exception 'A soma dos projetos excede o valor do contrato.' using errcode = '23514';
    end if;
  end if;

  update public.projects set
    name = pg_catalog.btrim(p_payload ->> 'name'),
    service = pg_catalog.btrim(p_payload ->> 'service'),
    contracted_value = v_value,
    description = nullif(p_payload ->> 'description', ''),
    start_date = v_start,
    due_date = v_due,
    responsible_name = nullif(pg_catalog.btrim(p_payload ->> 'responsible_name'), ''),
    priority = coalesce(nullif(p_payload ->> 'priority', ''), v_project.priority)
  where id = p_project_id and team_id = v_team returning * into v_project;

  insert into public.client_activities (owner_id, client_id, project_id, contract_id, type, description, metadata)
  values (
    v_owner, v_project.client_id, v_project.id, v_project.contract_id, 'note',
    case when v_preserve_value
      then 'Projeto cancelado atualizado: ' || v_project.name || '. Valor preservado sem realocação.'
      else 'Projeto atualizado: ' || v_project.name || '.'
    end,
    jsonb_build_object('contracted_value_preserved', v_preserve_value)
  );
  return to_jsonb(v_project);
end;
$$;
create or replace function public.set_project_status(p_project_id uuid, p_status text)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_owner uuid := auth.uid();
  v_team uuid := public.current_user_team_id();
  v_project public.projects;
  v_contract public.contracts;
  v_contract_id uuid;
  v_allocated numeric;
  v_old text;
begin
  if v_owner is null then raise exception 'Sessão autenticada necessária.' using errcode = '42501'; end if;
  if v_team is null then raise exception 'Equipe não ativa: crie sua equipe ou aceite um convite.' using errcode = '42501'; end if;
  select contract_id into v_contract_id from public.projects
    where id = p_project_id and team_id = v_team;
  if not found then raise exception 'Projeto não encontrado ou acesso negado.' using errcode = '42501'; end if;
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_team::text || ':contract:' || v_contract_id::text, 0)
  );
  select * into v_project from public.projects where id = p_project_id and team_id = v_team for update;
  if not found then raise exception 'Projeto não encontrado ou acesso negado.' using errcode = '42501'; end if;
  if p_status = 'delivered' then
    raise exception 'Use o fluxo de entrega para marcar o projeto como entregue.' using errcode = '23514';
  end if;
  if v_project.status = 'delivered' then
    raise exception 'Projeto entregue não pode voltar para outro status.' using errcode = '23514';
  end if;
  if p_status is null or p_status not in (
    'not_started','planning','in_development','awaiting_client_info',
    'in_review','awaiting_approval','changes_requested','completed','cancelled'
  ) then
    raise exception 'Status de projeto inválido.' using errcode = '22023';
  end if;
  v_old := v_project.status;
  if v_old = 'cancelled' or p_status = 'cancelled' then
    select * into v_contract from public.contracts
      where id = v_project.contract_id and team_id = v_team for update;
    if not found then raise exception 'Contrato não encontrado ou acesso negado.' using errcode = '42501'; end if;
    if p_status <> 'cancelled' then
      if v_contract.status <> 'active' then raise exception 'Contrato ativo não encontrado.' using errcode = '42501'; end if;
      select coalesce(sum(contracted_value), 0) into v_allocated from public.projects
        where team_id = v_team and contract_id = v_contract.id
          and status <> 'cancelled' and id <> v_project.id;
      if v_allocated + v_project.contracted_value > v_contract.total_value then
        raise exception 'A soma dos projetos excede o valor do contrato.' using errcode = '23514';
      end if;
    end if;
  end if;
  update public.projects set
    status = p_status,
    completed_at = case when p_status = 'completed' then coalesce(completed_at, now()) else completed_at end,
    archived_at = case when p_status = 'cancelled' then coalesce(archived_at, now()) else null end
  where id = p_project_id and team_id = v_team returning * into v_project;
  if v_old is distinct from p_status then
    insert into public.client_activities (owner_id, client_id, project_id, contract_id, type, description, metadata)
    values (v_owner, v_project.client_id, v_project.id, v_project.contract_id, 'status_change',
      'Status do projeto alterado de ' || v_old || ' para ' || p_status || '.',
      jsonb_build_object('previous_status', v_old, 'new_status', p_status));
  end if;
  return to_jsonb(v_project);
end;
$$;
create or replace function public.deliver_project(p_project_id uuid, p_payload jsonb)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_owner uuid := auth.uid();
  v_team uuid := public.current_user_team_id();
  v_project public.projects;
  v_delivery_url text;
  v_files_url text;
  v_confirmed boolean;
begin
  if v_owner is null then raise exception 'Sessão autenticada necessária.' using errcode = '42501'; end if;
  if v_team is null then raise exception 'Equipe não ativa: crie sua equipe ou aceite um convite.' using errcode = '42501'; end if;
  select * into v_project from public.projects where id = p_project_id and team_id = v_team for update;
  if not found then raise exception 'Projeto não encontrado ou acesso negado.' using errcode = '42501'; end if;
  if v_project.status = 'delivered' then
    return to_jsonb(v_project);
  end if;
  if v_project.status = 'cancelled' then raise exception 'Projeto cancelado não pode ser entregue.' using errcode = '23514'; end if;

  v_delivery_url := p_payload ->> 'delivery_url';
  v_files_url := p_payload ->> 'files_url';
  if pg_catalog.jsonb_typeof(p_payload -> 'confirmed') is distinct from 'boolean' then
    raise exception 'Confirme explicitamente a entrega.' using errcode = '22023';
  end if;
  v_confirmed := (p_payload ->> 'confirmed')::boolean;
  if nullif(pg_catalog.btrim(v_delivery_url), '') is null then
    raise exception 'Informe o link de entrega.' using errcode = '22023';
  end if;
  if v_delivery_url !~* '^https?://[^/?#[:space:]]+([/?#][^[:space:]]*)?$' then
    raise exception 'Informe uma URL HTTP(S) válida.' using errcode = '22023';
  end if;
  if v_files_url is not null and v_files_url <> ''
    and v_files_url !~* '^https?://[^/?#[:space:]]+([/?#][^[:space:]]*)?$' then
    raise exception 'Informe uma URL HTTP(S) válida.' using errcode = '22023';
  end if;
  if v_confirmed is distinct from true then raise exception 'Confirme explicitamente a entrega.' using errcode = '22023'; end if;

  update public.projects set
    status = 'delivered', delivery_url = v_delivery_url,
    files_url = nullif(v_files_url, ''),
    final_notes = nullif(p_payload ->> 'final_notes', ''),
    delivered_at = now(), completed_at = coalesce(completed_at, now()),
    delivery_confirmed_at = case when v_confirmed then now() else null end,
    archived_at = null
  where id = p_project_id and team_id = v_team returning * into v_project;
  insert into public.client_activities (owner_id, client_id, project_id, contract_id, type, description, metadata)
  values (v_owner, v_project.client_id, v_project.id, v_project.contract_id, 'delivery',
    'Projeto entregue: ' || v_project.name || '.',
    jsonb_build_object('delivery_url', v_delivery_url, 'confirmed', v_confirmed));
  return to_jsonb(v_project);
end;
$$;
create or replace function public.lock_project_task_mutations()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_owner uuid := auth.uid();
  v_team uuid := public.current_user_team_id();
begin
  if v_owner is null or v_team is null then return null; end if;
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_team::text || ':project_tasks', 0)
  );
  return null;
end;
$$;
create or replace function public.reorder_project_tasks(p_project_id uuid, p_ordered_ids uuid[])
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_owner uuid := auth.uid();
  v_team uuid := public.current_user_team_id();
  v_project public.projects;
  v_position int;
  v_task_id uuid;
begin
  if v_owner is null then raise exception 'Sessão autenticada necessária.' using errcode = '42501'; end if;
  if v_team is null then raise exception 'Equipe não ativa: crie sua equipe ou aceite um convite.' using errcode = '42501'; end if;
  if coalesce(cardinality(p_ordered_ids), 0) = 0 then
    raise exception 'A ordem deve conter todas as tarefas do projeto.' using errcode = '22023';
  end if;
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_team::text || ':project_tasks', 0)
  );
  select * into v_project from public.projects
    where id = p_project_id and team_id = v_team for update;
  if not found then raise exception 'Projeto não encontrado ou acesso negado.' using errcode = '42501'; end if;
  perform id from public.project_tasks
    where project_id = p_project_id and team_id = v_team
    order by id for update;
  if (select count(*) from public.project_tasks where project_id = p_project_id and team_id = v_team)
      <> coalesce(cardinality(p_ordered_ids), 0) then
    raise exception 'A ordem deve conter todas as tarefas do projeto.' using errcode = '22023';
  end if;
  if (select count(distinct id) from public.project_tasks where project_id = p_project_id and team_id = v_team and id = any(p_ordered_ids))
      <> coalesce(cardinality(p_ordered_ids), 0) then
    raise exception 'A ordem contém tarefas inválidas ou duplicadas.' using errcode = '22023';
  end if;

  -- 'value' so e coluna gerada por jsonb_array_elements(...) with ordinality (ver 2316);
  -- unnest(...) with ordinality nomeia suas colunas de unnest/ordinality, dai o alias explicito.
  for v_position, v_task_id in
    select o.ord, o.task_id
      from pg_catalog.unnest(p_ordered_ids) with ordinality as o(task_id, ord)
  loop
    update public.project_tasks set position = v_position - 1
      where id = v_task_id and project_id = p_project_id and team_id = v_team;
  end loop;
  return jsonb_build_object('ok', true);
end;
$$;
create or replace function public.update_client(p_client_id uuid, p_payload jsonb)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_owner uuid := auth.uid();
  v_team uuid := public.current_user_team_id();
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
  if v_team is null then
    raise exception 'Equipe não ativa: crie sua equipe ou aceite um convite.' using errcode = '42501';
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
    pg_catalog.hashtextextended(v_team::text || ':clients', 0)
  );
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_team::text || ':contract:' || v_contract_id::text, 0)
  );

  select * into v_client
    from public.clients
    where id = p_client_id and team_id = v_team
    for update;
  if not found then
    raise exception 'Cliente não encontrado ou acesso negado.' using errcode = '42501';
  end if;
  select * into v_contract
    from public.contracts
    where team_id = v_team and client_id = p_client_id and id = v_contract_id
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
    where i.contract_id = v_contract_id and i.team_id = v_team
  ) into v_has_installments;
  select exists (
    select 1 from public.financial_payments p
    where p.contract_id = v_contract_id and p.team_id = v_team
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
      and p.team_id = v_team
      and p.status <> 'cancelled';
  if v_total < v_projects then
    raise exception 'PROJECT_ALLOCATION_EXCEEDS_CONTRACT: total % menor que projetos alocados %.',
      v_total, v_projects using errcode = '23514';
  end if;

  v_cnpj := nullif(pg_catalog.regexp_replace(p_payload ->> 'cnpj', '[^0-9]', '', 'g'), '');
  if v_cnpj is not null and exists (
    select 1 from public.clients
    where team_id = v_team and cnpj_digits = v_cnpj and id <> p_client_id
  ) then
    select name into v_cnpj_name from public.clients
    where team_id = v_team and cnpj_digits = v_cnpj limit 1;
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
  where id = p_client_id and team_id = v_team
  returning * into v_client;

  update public.contracts set
    service = v_service,
    total_value = v_total,
    contracted_at = v_contracted_at,
    due_date = v_due_date,
    payment_method = nullif(pg_catalog.btrim(p_payload ->> 'payment_method'), ''),
    payment_terms = nullif(pg_catalog.btrim(p_payload ->> 'payment_terms'), ''),
    notes = nullif(p_payload ->> 'contract_notes', '')
  where id = v_contract.id and team_id = v_team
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
create or replace function public.create_contract(p_payload jsonb)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_owner uuid := auth.uid();
  v_team uuid := public.current_user_team_id();
  v_key uuid;
  v_client_id uuid;
  v_total numeric;
  v_total_text text;
  v_contracted_at date;
  v_due date;
  v_contract public.contracts;
begin
  if v_owner is null then raise exception 'Sessão autenticada necessária.' using errcode = '42501'; end if;
  if v_team is null then raise exception 'Equipe não ativa: crie sua equipe ou aceite um convite.' using errcode = '42501'; end if;
  if p_payload is null or jsonb_typeof(p_payload) <> 'object' then
    raise exception 'Dados do contrato inválidos.' using errcode = '22023';
  end if;
  v_key := (p_payload ->> 'creation_key')::uuid;
  if v_key is null then raise exception 'Chave de idempotência inválida.' using errcode = '22023'; end if;
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_team::text || ':contract:' || v_key::text, 0)
  );
  select * into v_contract
    from public.contracts
    where team_id = v_team and creation_key = v_key;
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
    select 1 from public.clients where id = v_client_id and team_id = v_team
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
      where team_id = v_team and creation_key = v_key;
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
  v_team uuid := public.current_user_team_id();
  v_contract public.contracts;
  v_sum numeric;
  v_count int;
begin
  if v_owner is null then raise exception 'Sessão autenticada necessária.' using errcode = '42501'; end if;
  if v_team is null then raise exception 'Equipe não ativa: crie sua equipe ou aceite um convite.' using errcode = '42501'; end if;
  if p_installments is null then
    raise exception 'Parcelas devem ser uma lista.' using errcode = '22023';
  end if;
  if p_installments is not null and jsonb_typeof(p_installments) <> 'array' then
    raise exception 'Parcelas devem ser uma lista.' using errcode = '22023';
  end if;
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_team::text || ':contract:' || p_contract_id::text, 0)
  );
  select * into v_contract
    from public.contracts
    where id = p_contract_id and team_id = v_team
    for update;
  if not found then raise exception 'Contrato não encontrado ou acesso negado.' using errcode = '42501'; end if;
  if v_contract.status = 'cancelled' then
    raise exception 'Contrato cancelado não pode ter parcelas alteradas.' using errcode = '23514';
  end if;
  if exists (
    select 1 from public.financial_payments
    where contract_id = p_contract_id and team_id = v_team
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
    where contract_id = p_contract_id and team_id = v_team;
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
    where i.contract_id = p_contract_id and i.team_id = v_team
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
  v_team uuid := public.current_user_team_id();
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
  if v_team is null then raise exception 'Equipe não ativa: crie sua equipe ou aceite um convite.' using errcode = '42501'; end if;
  if p_new_total is null or p_new_total < 0 or p_new_total <> round(p_new_total, 2)
    or p_new_total > 999999999999.99 then
    raise exception 'Novo total inválido.' using errcode = '22023';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_team::text || ':contract:' || p_contract_id::text, 0)
  );
  select * into v_contract
    from public.contracts
    where id = p_contract_id and team_id = v_team
    for update;
  if not found then raise exception 'Contrato não encontrado ou acesso negado.' using errcode = '42501'; end if;
  if v_contract.status = 'cancelled' then
    raise exception 'Contrato cancelado não pode ter o valor ajustado.' using errcode = '23514';
  end if;

  -- A advisory precede todas as linhas compartilhadas com pagamentos e projetos.
  -- Não travar projetos aqui: adjust_contract não os altera.
  select coalesce(sum(p.contracted_value), 0) into v_projects
    from public.projects p
    where p.contract_id = p_contract_id and p.team_id = v_team and p.status <> 'cancelled';

  select coalesce(sum(case when p.type = 'receipt' then p.amount else -p.amount end), 0)
    into v_received
    from public.financial_payments p
    where p.contract_id = p_contract_id and p.team_id = v_team;
  if p_new_total < v_received then
    raise exception 'O novo total não pode ser menor que o recebido líquido.' using errcode = '23514';
  end if;
  if p_new_total < v_projects then
    raise exception 'PROJECT_ALLOCATION_EXCEEDS_CONTRACT: total % menor que projetos alocados %.',
      p_new_total, v_projects using errcode = '23514';
  end if;

  perform i.id
    from public.contract_installments i
    where i.contract_id = p_contract_id and i.team_id = v_team
    order by i.position, i.id
    for update;

  v_delta := p_new_total - v_contract.total_value;
  if exists (
    select 1 from public.contract_installments
    where contract_id = p_contract_id and team_id = v_team
  ) then
    if v_delta > 0 then
      update public.contract_installments
        set amount = amount + v_delta
        where id = (
          select id from public.contract_installments
          where contract_id = p_contract_id and team_id = v_team
          order by position desc
          limit 1
        );
    elsif v_delta < 0 then
      v_remaining := -v_delta;
      for v_installment in
        select * from public.contract_installments
        where contract_id = p_contract_id and team_id = v_team
        order by position desc
      loop
        select coalesce(sum(case when p.type = 'receipt' then a.amount else -a.amount end), 0)
          into v_allocated
          from public.financial_payment_allocations a
          join public.financial_payments p on p.id = a.payment_id
          where a.installment_id = v_installment.id and a.team_id = v_team;
        v_reducible := greatest(v_installment.amount - v_allocated, 0);
        v_reduce := least(v_reducible, v_remaining);
        if v_reduce > 0 then
          if v_reduce = v_installment.amount then
            if exists (
              select 1 from public.financial_payment_allocations a
              where a.installment_id = v_installment.id and a.team_id = v_team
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
    where id = p_contract_id and team_id = v_team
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
  v_team uuid := public.current_user_team_id();
  v_contract public.contracts;
begin
  if v_owner is null then raise exception 'Sessão autenticada necessária.' using errcode = '42501'; end if;
  if v_team is null then raise exception 'Equipe não ativa: crie sua equipe ou aceite um convite.' using errcode = '42501'; end if;
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_team::text || ':contract:' || p_contract_id::text, 0)
  );
  select * into v_contract
    from public.contracts
    where id = p_contract_id and team_id = v_team
    for update;
  if not found then raise exception 'Contrato não encontrado ou acesso negado.' using errcode = '42501'; end if;
  if v_contract.status = 'cancelled' then return to_jsonb(v_contract); end if;
  update public.contracts
    set status = 'cancelled', cancelled_at = now()
    where id = p_contract_id and team_id = v_team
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
create or replace function public.record_payment(p_payload jsonb)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_owner uuid := auth.uid();
  v_team uuid := public.current_user_team_id();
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
  if v_team is null then raise exception 'Equipe não ativa: crie sua equipe ou aceite um convite.' using errcode = '42501'; end if;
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
    pg_catalog.hashtextextended(v_team::text || ':payment:' || v_key::text, 0)
  );
  select * into v_payment
    from public.financial_payments
    where team_id = v_team and idempotency_key = v_key;
  if found then
    return to_jsonb(v_payment) || jsonb_build_object(
      'allocations', coalesce((
        select jsonb_agg(to_jsonb(a) order by a.created_at, a.id)
        from public.financial_payment_allocations a
        where a.payment_id = v_payment.id and a.team_id = v_team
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
    where id = v_contract_id and team_id = v_team;
  if not found then raise exception 'Contrato não encontrado ou acesso negado.' using errcode = '42501'; end if;
  v_client_id := v_contract.client_id;
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_team::text || ':clients', 0)
  );
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_team::text || ':contract:' || v_contract_id::text, 0)
  );
  select * into v_contract
    from public.contracts
    where id = v_contract_id and team_id = v_team
    for update;
  if not found then raise exception 'Contrato não encontrado ou acesso negado.' using errcode = '42501'; end if;
  if v_type = 'receipt' and v_contract.status <> 'active' then
    raise exception 'Não é possível receber em contrato cancelado.' using errcode = '23514';
  end if;
  select coalesce(sum(case when p.type = 'receipt' then p.amount else -p.amount end), 0)
    into v_net
    from public.financial_payments p
    where p.contract_id = v_contract_id and p.team_id = v_team;

  if v_type = 'receipt' then
    if v_net + v_amount > v_contract.total_value then
      raise exception 'O recebimento excede o saldo contratado.' using errcode = '23514';
    end if;
  else
    select * into v_related
      from public.financial_payments p
      where p.id = v_related_id and p.contract_id = v_contract_id
        and p.team_id = v_team and p.type = 'receipt'
      for update;
    if not found then raise exception 'Recebimento original não encontrado.' using errcode = '42501'; end if;
    select coalesce(sum(p.amount), 0) into v_related_refunded
      from public.financial_payments p
      where p.team_id = v_team and p.related_payment_id = v_related.id and p.type = 'refund';
    if v_related_refunded + v_amount > v_related.amount then
      raise exception 'O estorno excede o recebimento original.' using errcode = '23514';
    end if;
    if v_net - v_amount < 0 then
      raise exception 'O estorno tornaria o recebido líquido negativo.' using errcode = '23514';
    end if;
  end if;

  select count(*) into v_installment_count
    from public.contract_installments
    where contract_id = v_contract_id and team_id = v_team;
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
          and i.contract_id = v_contract_id and i.team_id = v_team
        for update;
      if not found then raise exception 'Parcela não encontrada neste contrato.' using errcode = '42501'; end if;
      select coalesce(sum(case when p.type = 'receipt' then a.amount else -a.amount end), 0)
        into v_installment_net
        from public.financial_payment_allocations a
        join public.financial_payments p on p.id = a.payment_id
        where a.installment_id = v_installment.id and a.team_id = v_team;

      if v_type = 'receipt' then
        if v_installment_net + v_allocation_amount > v_installment.amount then
          raise exception 'A alocação excede o saldo da parcela.' using errcode = '23514';
        end if;
      else
        select coalesce(sum(a.amount), 0) into v_related_allocation
          from public.financial_payment_allocations a
          where a.payment_id = v_related.id
            and a.installment_id = v_installment.id and a.team_id = v_team;
        select coalesce(sum(a.amount), 0) into v_related_refund_allocation
          from public.financial_payment_allocations a
          join public.financial_payments p on p.id = a.payment_id
          where p.type = 'refund' and p.related_payment_id = v_related.id
            and a.installment_id = v_installment.id and a.team_id = v_team;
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
      where team_id = v_team and idempotency_key = v_key;
    if not found then
      raise exception 'Chave de idempotência já utilizada.' using errcode = '23505';
    end if;
    return to_jsonb(v_payment) || jsonb_build_object(
      'allocations', coalesce((
        select jsonb_agg(to_jsonb(a) order by a.created_at, a.id)
        from public.financial_payment_allocations a
        where a.payment_id = v_payment.id and a.team_id = v_team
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
      where a.payment_id = v_payment.id and a.team_id = v_team
    ), '[]'::jsonb),
    'already_existed', false
  );
end;
$$;
-- Assinatura muda do argumento de autor para p_team: create or replace nao altera
-- argumentos, entao o overload antigo precisa sair antes. A funcao e auxiliar
-- de Secao 9) e nao deve ser executavel do cliente.
-- O revoke logo abaixo do drop NAO tem re-grant de proposito, e e isso que segura a
-- sentenca do paragrafo anterior. Os quatro chamadores (create_expense, update_expense,
-- pay_expense, cancel_expense) sao security definer, entao resolvem o EXECUTE pelo papel
-- do definer e nao pelo do cliente: sem grant nenhum deles perde acesso. O grant devolveria
-- superficie: a funcao e security definer e le contracts/projects fugindo da RLS, filtrada
-- apenas por `c.team_id = p_team` / `p.team_id = p_team`, sem conferir p_team contra
-- current_user_team_id() -- nas maos de um membro viraria oraculo de pertinencia e vazamento
-- de client_id de equipe alheia. Precedente: 0009:1384 revoga public, anon, authenticated e
-- nao re-grant, e assim os mesmos quatro chamadores funcionam desde o WP3. Reabrir o grant
-- e reabrir o C1 da revisao ampla do WP4.
drop function if exists public.resolve_expense_client_id(uuid, uuid, uuid);
create or replace function public.resolve_expense_client_id(
  p_team uuid,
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
      where c.id = p_contract_id and c.team_id = p_team;
    if not found then raise exception 'Contrato inválido.' using errcode = '42501'; end if;
  end if;
  if p_project_id is not null then
    select p.client_id into v_project_client
      from public.projects p
      where p.id = p_project_id and p.team_id = p_team;
    if not found then raise exception 'Projeto inválido.' using errcode = '42501'; end if;
  end if;
  if v_contract_client is not null and v_project_client is not null
    and v_contract_client is distinct from v_project_client then
    raise exception 'Projeto e contrato pertencem a clientes diferentes.' using errcode = '22023';
  end if;
  return coalesce(v_project_client, v_contract_client);
end;
$$;
revoke all on function public.resolve_expense_client_id(uuid, uuid, uuid) from public, anon, authenticated;
create or replace function public.create_expense_category(p_name text)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_owner uuid := auth.uid();
  v_team uuid := public.current_user_team_id();
  v_category public.expense_categories;
begin
  if v_owner is null then raise exception 'Sessão autenticada necessária.' using errcode = '42501'; end if;
  if v_team is null then raise exception 'Equipe não ativa: crie sua equipe ou aceite um convite.' using errcode = '42501'; end if;
  if nullif(pg_catalog.btrim(p_name), '') is null then
    raise exception 'Informe o nome da categoria.' using errcode = '22023';
  end if;
  insert into public.expense_categories (owner_id, name)
    values (v_owner, pg_catalog.btrim(p_name))
    on conflict do nothing
    returning * into v_category;
  if not found then
    -- O insert nao trouxe linha, entao algo ja ocupava a chave: devolve a categoria existente em vez
    -- de inventar um erro novo -- e o contrato que o create_expense_category sempre teve (a RPC e
    -- idempotente por nome). Duas linhas podem ocupar a mesma chave de equipe com nomes que diferem
    -- apenas por espaco em branco herdado, e uma delas pode estar arquivada: sem ordem, o PostgreSQL
    -- devolve QUALQUER delas e a resposta da RPC passa a mudar entre execucoes. A ordenacao escolhe
    -- primeiro a linha ativa e depois a mais antiga, sempre a mesma. Limitacao conhecida e documentada
    -- para a Task 11/README: se todas as linhas do nome na equipe estao arquivadas, a RPC devolve a
    -- arquivada -- nao desarquiva nada, nao cria frase de erro, nao muda o formato do retorno.
    select * into v_category
      from public.expense_categories
      where team_id = v_team and lower(name) = lower(pg_catalog.btrim(p_name))
      order by (archived_at is null) desc, created_at
      limit 1;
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
  v_team uuid := public.current_user_team_id();
  v_category public.expense_categories;
begin
  if v_owner is null then raise exception 'Sessão autenticada necessária.' using errcode = '42501'; end if;
  if v_team is null then raise exception 'Equipe não ativa: crie sua equipe ou aceite um convite.' using errcode = '42501'; end if;
  select * into v_category
    from public.expense_categories
    where id = p_category_id and team_id = v_team
    for update;
  if not found then raise exception 'Categoria não encontrada ou acesso negado.' using errcode = '42501'; end if;
  update public.expense_categories
    set archived_at = now()
    where id = p_category_id and team_id = v_team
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
  v_team uuid := public.current_user_team_id();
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
  if v_team is null then raise exception 'Equipe não ativa: crie sua equipe ou aceite um convite.' using errcode = '42501'; end if;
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
  v_client_id := public.resolve_expense_client_id(v_team, v_project, v_contract);
  if v_project is not null then
    select p.contract_id into v_project_contract
      from public.projects p
      where p.id = v_project and p.team_id = v_team;
    if not found then raise exception 'Projeto inválido.' using errcode = '42501'; end if;
  end if;

  -- Nenhuma linha pode ficar retida esperando uma advisory: cliente antes dos contratos.
  if v_client_id is not null then
    perform pg_catalog.pg_advisory_xact_lock(
      pg_catalog.hashtextextended(v_team::text || ':clients', 0)
    );
  end if;
  for v_lock_contract_id in
    select distinct c.contract_id
      from (values (v_contract), (v_project_contract)) as c(contract_id)
      where c.contract_id is not null
      order by c.contract_id
  loop
    perform pg_catalog.pg_advisory_xact_lock(
      pg_catalog.hashtextextended(v_team::text || ':contract:' || v_lock_contract_id::text, 0)
    );
  end loop;

  if v_category is not null then
    perform c.id from public.expense_categories c
      where c.id = v_category and c.team_id = v_team and c.archived_at is null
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
  v_team uuid := public.current_user_team_id();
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
  if v_team is null then raise exception 'Equipe não ativa: crie sua equipe ou aceite um convite.' using errcode = '42501'; end if;
  if p_payload is null or jsonb_typeof(p_payload) <> 'object' then
    raise exception 'Dados da despesa inválidos.' using errcode = '22023';
  end if;
  select * into v_expense
    from public.financial_expenses
    where id = p_expense_id and team_id = v_team;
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
    v_client_id := public.resolve_expense_client_id(v_team, v_project, v_contract);
    if v_project is not null then
      select p.contract_id into v_project_contract
        from public.projects p
        where p.id = v_project and p.team_id = v_team;
      if not found then raise exception 'Projeto inválido.' using errcode = '42501'; end if;
    end if;

    -- A edição de vínculos segue a mesma ordem cliente → contrato(s) → linhas da criação.
    if v_client_id is not null then
      perform pg_catalog.pg_advisory_xact_lock(
        pg_catalog.hashtextextended(v_team::text || ':clients', 0)
      );
    end if;
    for v_lock_contract_id in
      select distinct c.contract_id
        from (values (v_contract), (v_project_contract)) as c(contract_id)
        where c.contract_id is not null
        order by c.contract_id
    loop
      perform pg_catalog.pg_advisory_xact_lock(
        pg_catalog.hashtextextended(v_team::text || ':contract:' || v_lock_contract_id::text, 0)
      );
    end loop;

    if v_category is not null then
      perform c.id from public.expense_categories c
        where c.id = v_category and c.team_id = v_team and c.archived_at is null
        for update;
      if not found then raise exception 'Categoria inválida ou arquivada.' using errcode = '42501'; end if;
    end if;
  end if;

  -- A releitura depois de qualquer espera reaplica a imutabilidade ao estado mais recente.
  select * into v_expense
    from public.financial_expenses
    where id = p_expense_id and team_id = v_team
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
        where id = p_expense_id and team_id = v_team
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
  where id = p_expense_id and team_id = v_team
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
  v_team uuid := public.current_user_team_id();
  v_expense public.financial_expenses;
  v_client_id uuid;
  v_paid_at_text text;
  v_paid_at timestamptz;
begin
  if v_owner is null then raise exception 'Sessão autenticada necessária.' using errcode = '42501'; end if;
  if v_team is null then raise exception 'Equipe não ativa: crie sua equipe ou aceite um convite.' using errcode = '42501'; end if;
  if p_payload is null or jsonb_typeof(p_payload) <> 'object' then
    raise exception 'Dados da baixa inválidos.' using errcode = '22023';
  end if;
  select * into v_expense
    from public.financial_expenses
    where id = p_expense_id and team_id = v_team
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
  v_client_id := public.resolve_expense_client_id(v_team, v_expense.project_id, v_expense.contract_id);
  update public.financial_expenses set
    status = 'paid',
    paid_at = v_paid_at,
    payment_method = nullif(pg_catalog.btrim(p_payload ->> 'payment_method'), '')
  where id = p_expense_id and team_id = v_team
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
  v_team uuid := public.current_user_team_id();
  v_expense public.financial_expenses;
  v_client_id uuid;
begin
  if v_owner is null then raise exception 'Sessão autenticada necessária.' using errcode = '42501'; end if;
  if v_team is null then raise exception 'Equipe não ativa: crie sua equipe ou aceite um convite.' using errcode = '42501'; end if;
  select * into v_expense
    from public.financial_expenses
    where id = p_expense_id and team_id = v_team
    for update;
  if not found then raise exception 'Despesa não encontrada ou acesso negado.' using errcode = '42501'; end if;
  if v_expense.status <> 'pending' then
    raise exception 'Somente despesas pendentes podem ser canceladas.' using errcode = '23514';
  end if;
  v_client_id := public.resolve_expense_client_id(v_team, v_expense.project_id, v_expense.contract_id);
  update public.financial_expenses
    set status = 'cancelled', cancelled_at = now()
    where id = p_expense_id and team_id = v_team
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
create or replace function public.get_financial_summary(p_start date, p_end date)
returns jsonb
language plpgsql
volatile
security invoker
set search_path = ''
as $$
declare
  v_owner uuid := auth.uid();
  v_team uuid := public.current_user_team_id();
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
  if v_team is null then raise exception 'Equipe não ativa: crie sua equipe ou aceite um convite.' using errcode = '42501'; end if;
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
    join public.contracts c on c.id = i.contract_id and c.team_id = i.team_id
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
  v_team uuid := public.current_user_team_id();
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
  if v_team is null then raise exception 'Equipe não ativa: crie sua equipe ou aceite um convite.' using errcode = '42501'; end if;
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
  v_team uuid := public.current_user_team_id();
begin
  if v_owner is null then
    raise exception 'Sessão autenticada necessária.' using errcode = '42501';
  end if;
  if v_team is null then
    raise exception 'Equipe não ativa: crie sua equipe ou aceite um convite.' using errcode = '42501';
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

-- ---------------------------------------------------------------------------
-- Seção 9.1 — Triggers de atividade/alocacao de 0008: os 4 predicados old/new e
-- o join entre tabelas que o inventario da task conta mas a lista das 26 RPCs nao
-- cobre, porque moram em funcoes de trigger. Rederivado pelo mesmo sed (regras 1 e
-- 2) e sem tocar em autoria: o INSERT em client_activities continua carimbando
-- v_project.owner_id, que e o dono do pai.
--   log_project_task_event (0008:122): com autor do filho diferente do autor do
--     projeto, o ramo DELETE nao achava o projeto (silenciava o log) e o ramo UPDATE
--     caía em client_activities.client_id not null com v_project nulo — completar
--     tarefa de outra pessoa dava 23502, nao erro de equipe.
--   log_project_revision_event (0008:~226): mesmo NULL em revision concluida/aprovada.
--   enforce_contract_project_allocation (0008:262): somava so os projetos do mesmo
--     autor, ou seja, a trava de alocacao deixava de ver os projetos do irmao.
-- Grants: as tres ja sao revogadas de public/anon/authenticated em 0008:290-294 e
-- create or replace preserva o catalog entry, entao nada a reaplicar aqui.
-- ---------------------------------------------------------------------------
create or replace function public.log_project_task_event()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_project public.projects;
  v_description text;
begin
  if tg_op = 'DELETE' then
    select p.* into v_project
      from public.projects p
      join public.clients c on c.team_id = p.team_id and c.id = p.client_id
      where p.id = old.project_id and p.team_id = old.team_id;
    if not found then
      return old;
    end if;
    v_description := 'Tarefa excluída: ' || old.title || '.';
  elsif old.status is distinct from new.status and new.status in ('completed','cancelled') then
    select * into v_project from public.projects where id = new.project_id and team_id = new.team_id;
    v_description := case new.status
      when 'completed' then 'Tarefa concluída: ' || new.title || '.'
      else 'Tarefa cancelada: ' || new.title || '.'
    end;
  else
    return new;
  end if;

  insert into public.client_activities (
    owner_id, client_id, project_id, type, description, metadata
  ) values (
    v_project.owner_id, v_project.client_id, v_project.id,
    case when tg_op = 'DELETE' or (tg_op = 'UPDATE' and new.status = 'cancelled') then 'note' else 'status_change' end,
    v_description,
    case when tg_op = 'DELETE' then jsonb_build_object('task_id', old.id) else jsonb_build_object('task_id', new.id) end
  );
  return case when tg_op = 'DELETE' then old else new end;
end;
$$;
create or replace function public.log_project_revision_event()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_project public.projects;
  v_description text;
begin
  if tg_op = 'INSERT' then
    if new.status not in ('completed','approved') then
      return new;
    end if;
  elsif not (old.status is distinct from new.status and new.status in ('completed','approved')) then
    return new;
  end if;

  select * into v_project from public.projects where id = new.project_id and team_id = new.team_id;
  v_description := case new.status
    when 'completed' then 'Revisão concluída: ' || new.description || '.'
    else 'Revisão aprovada: ' || new.description || '.'
  end;
  insert into public.client_activities (
    owner_id, client_id, project_id, type, description, metadata
  ) values (
    v_project.owner_id, v_project.client_id, v_project.id,
    case when new.status = 'approved' then 'approval' else 'status_change' end,
    v_description, jsonb_build_object('revision_id', new.id)
  );
  return new;
end;
$$;
create or replace function public.enforce_contract_project_allocation()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_allocated numeric;
begin
  -- Validação defensiva somente: authenticated não escreve contracts diretamente.
  -- A serialização ocorre nas RPCs de projeto e na correção de update_client da Task 3;
  -- adjust_contract será criada pelo Plano 3. Todas aguardam a advisory antes do UPDATE.
  if new.total_value is distinct from old.total_value then
    select coalesce(sum(contracted_value), 0) into v_allocated
      from public.projects
      where team_id = new.team_id and contract_id = new.id and status <> 'cancelled';
    if new.total_value < v_allocated then
      raise exception 'PROJECT_ALLOCATION_EXCEEDS_CONTRACT: total % menor que projetos alocados %.',
        new.total_value, v_allocated using errcode = '23514';
    end if;
  end if;
  return new;
end;
$$;

-- ===========================================================================
-- Seção 10 — Views e RPCs de relatorio: joins de integridade passam a ser de equipe
-- ===========================================================================
-- Reexecuta, ja re-keyed, as cinco views e as nove funcoes de 0010 que possuem
-- igualdade de autor entre os dois aliases do join, ou dependem delas. Todas as
-- definicoes de 0010 usam "create or replace", entao reexecutar aqui e idempotente.
-- Isolamento nao muda: as funcoes continuam security invoker e dependem das
-- policies _team_* da Seção 7.
--
-- Dos 13 joins do inventario (0010:189, 190, 197, 247, 269, 292, 293, 294, 437,
-- 449, 461, 472, 1109) os 13 viram team_id = team_id e nenhum owner_id sobra nas
-- catorze definicoes reexecutadas. Com dois autores na equipe, um INNER JOIN desses
-- descartava dinheiro (harness t15) e um LEFT JOIN silenciava o cliente (t16).
--
-- 0010:472 (join lead_client_links dentro de cohort_conversions, em
-- get_report_prospecting): conferido — a query agrupa por l.id, l.created_at e nao
-- seleciona owner_id em lugar nenhum, entao o re-key nao converte agrupamento por
-- autor em agrupamento por equipe. Nada a registrar na Task 12 por esse motivo.
--
-- Nao reexecutado de proposito: report_require_session, report_validate_period,
-- report_normalize_niche, report_bucket(s), report_rate(_json) e
-- report_consolidated_groups — nenhum deles tem join por autor (verificado por
-- grep no arquivo inteiro: as 13 ocorrencias estao todas em quatro das catorze
-- reexecutadas — report_client_dimensions 3, report_financial_entries 5,
-- get_report_prospecting 4, get_report_financial 1).
-- ===========================================================================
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
  join public.leads l on l.id = lc.lead_id and l.team_id = lc.team_id
  where lc.team_id = c.team_id and lc.client_id = c.id
  order by lc.converted_at desc, lc.id desc
  limit 1
) linked on true
left join lateral (
  select ct.service
  from public.contracts ct
  where ct.team_id = c.team_id and ct.client_id = c.id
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
join public.contracts ct on ct.id = p.contract_id and ct.team_id = p.team_id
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
join public.contracts ct on ct.id = p.contract_id and ct.team_id = p.team_id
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
left join public.contracts ct on ct.id = e.contract_id and ct.team_id = e.team_id
left join public.projects pj on pj.id = e.project_id and pj.team_id = e.team_id
left join public.expense_categories cat on cat.id = e.category_id and cat.team_id = e.team_id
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
      join public.leads l on l.id = a.lead_id and l.team_id = a.team_id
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
      join public.leads l on l.id = a.lead_id and l.team_id = a.team_id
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
      join public.leads l on l.id = lc.lead_id and l.team_id = lc.team_id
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
      join public.lead_client_links lc on lc.lead_id = l.id and lc.team_id = l.team_id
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
          on p.id = a.payment_id and p.team_id = a.team_id and p.contract_id = a.contract_id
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

-- ===========================================================================
-- Seção 11 — Duplicidade dentro da equipe
-- ===========================================================================
-- A fronteira de acesso passou a ser a equipe (Seções 5 a 8.5), entao "numero repetido" deixou
-- de ser um incomodo individual: dois membros podem cadastrar o mesmo estabelecimento sem
-- desconfiar, e a UI de autoria mostraria duas fichas para o mesmo cliente. A spec fecha isso por
-- tres caminhos, e os tres estao nesta secao:
--   (a) chave canonica de cada identificador, como coluna gerada (11.1 e 11.2);
--   (b) indices unicos por equipe, precedidos da auditoria dos dados ja gravados (11.3);
--   (c) um trigger BEFORE que devolve a mensagem legivel -- quem cadastrou e como se chama o
--       registro em conflito -- porque o erro do indice traz o nome do indice e a chave crua,
--       e nao ha como transformar isso em frase na Task 7 (11.4).
-- O 11.5 so le: e a mesma consulta do trigger, exposta para a UI avisar durante a digitacao.
-- O `commit;` desta migration e a ultima linha do arquivo: as Secoes 1 a 11 formam uma unica
-- transacao (ver o preambulo no topo do arquivo e o mapa de continuacao antes da Seção 9).

-- 11.1 Normalizacao de e-mail e Instagram no mesmo padrao de canonical_phone (0003:6-27):
-- language sql + immutable + security invoker + search_path vazia. As tres propriedades sao
-- obrigatorias juntas porque as funcoes viram expressao de coluna gerada, e o PostgreSQL recusa
-- funcao nao-immutable la. canonical_phone (0003) e o antecedente com as mesmas propriedades.
-- Diferenca deliberada de comportamento: canonical_phone devolve os digitos crus quando nao
-- reconhece o formato brasileiro, e canonical_instagram devolve null. Uma chave de unicidade nao
-- pode ser preenchida por lixo -- um handle invalido cru colidiria com outro texto igual e
-- travaria o cadastro de leads reais. E-mail aceita qualquer texto nao vazio: o formato ja e
-- validado no formulario, e aqui o que importa e que '  Ber@Exemplo.com ' e 'ber@exemplo.com'
-- sejam a mesma chave.
create or replace function public.canonical_email(raw_email text)
returns text
language sql
immutable
security invoker
set search_path = ''
as $$
  select case
    when raw_email is null or pg_catalog.btrim(raw_email) = '' then null
    else pg_catalog.lower(pg_catalog.btrim(raw_email))
  end;
$$;

create or replace function public.canonical_instagram(raw_handle text)
returns text
language sql
immutable
security invoker
set search_path = ''
as $$
  with trimmed as (
    select pg_catalog.lower(pg_catalog.btrim(coalesce(raw_handle, ''))) as value
  ),
  stripped as (
    select pg_catalog.regexp_replace(
      pg_catalog.regexp_replace(value, '^https?://(www\.)?instagram\.com/', '', 'i'),
      '/.*$', '', 'g'
    ) as value
    from trimmed
  ),
  nulled as (
    select pg_catalog.ltrim(pg_catalog.btrim(value), '@') as value from stripped
  )
  select case
    when value = '' or value = 'direct' then null
    when value ~ '^[a-z0-9._]{1,30}$' then value
    else null
  end
  from nulled
$$;

revoke all on function public.canonical_email(text) from public, anon;
revoke all on function public.canonical_instagram(text) from public, anon;
grant execute on function public.canonical_email(text) to authenticated;
grant execute on function public.canonical_instagram(text) to authenticated;

-- 11.2 Guard de volatidade, ANTES das colunas geradas. Se alguma das tres funcoes deixar de ser
-- immutable, o ALTER TABLE abaixo falha com "cannot use function ... in a generated column" sem
-- dizer qual delas, e o erro vem depois de um rewrite de tabela. Este bloco nomeia a funcao e
-- para a migration cedo, com mensagem em pt-BR.
do $$
declare
  v_proname text;
begin
  select p.proname into v_proname
  from pg_catalog.pg_proc as p
    join pg_catalog.pg_namespace as n on n.oid = p.pronamespace
  where n.nspname = 'public'
    and p.proname in ('canonical_email', 'canonical_instagram', 'canonical_phone')
    and p.provolatile <> 'i';
  if found then
    raise exception 'Funcao de normalizacao "%" nao e immutable; coluna gerada nao pode usá-la.', v_proname
      using errcode = 'P0001';
  end if;
end $$;

-- 11.2.1 Colunas geradas, espelhando o padrao de 0003:32-38 (phone_canonical,
-- whatsapp_canonical, cnpj_digits). O rewrite da tabela inteira e aceito de proposito: e a
-- unica migration que cria as chaves, e o custo de regravar `leads` uma vez e menor do que o de
-- manter uma tabela paralela de hashes.
alter table public.leads
  add column if not exists email_canonical text
    generated always as (public.canonical_email(email)) stored,
  add column if not exists instagram_canonical text
    generated always as (public.canonical_instagram(instagram)) stored;

-- 11.3 Unicidade por equipe. Antes de criar qualquer indice unico, audita os dados que a Seção 6
-- acabou de fundir: dois irmaos que cadastraram o mesmo CNPJ (ou o mesmo telefone) em suas
-- equipes pessoais chegam com as duas linhas na MESMA equipe, e o indice unico que estoura 23505
-- no meio da transacao aborta as Seções 5 a 11 inteiras sem dizer quais linhas
-- reconciliar. A auditoria devolve equipe, chave e a query para listar os ids.
-- Cada tupla da lista abaixo espelha EXATAMENTE a definicao do indice criado logo depois: se a
-- expressao divergir, a auditoria passa e o indice unico falha mesmo assim -- que e
-- exatamente o custo que este bloco existe para evitar, entao ele nao e redundante com o indice.
-- As cinco tuplas sao literais deste arquivo; nenhuma vem de entrada de usuario, entao o format
-- aqui nao e vetor de injecao. A tupla de expense_categories qualifica o lower de proposito e na
-- mesma medida que a expressao do indice logo abaixo: as duas precisam ser a mesma expressao, senao
-- a auditoria aprova um par que o indice recusa.
do $$
declare
  v_spec record;
  v_conflicts bigint;
begin
  for v_spec in
    select * from (values
      ('leads', 'phone_canonical', 'phone_canonical is not null'),
      ('leads', 'email_canonical', 'email_canonical is not null'),
      ('leads', 'instagram_canonical', 'instagram_canonical is not null'),
      ('clients', 'cnpj_digits', 'cnpj_digits is not null'),
      ('expense_categories', 'pg_catalog.lower(pg_catalog.btrim(name))', 'true')
    ) as s(tbl, expr, pred)
  loop
    execute format(
      'select count(*) from (select team_id, %1$s as k from public.%2$s where %3$s '
      || 'group by team_id, %1$s having count(*) > 1) d',
      v_spec.expr, v_spec.tbl, v_spec.pred
    ) into v_conflicts;
    if v_conflicts > 0 then
      -- Porque o texto vai por message = e nao logo apos o RAISE: o formato de um RAISE tem de ser
      -- um literal de texto SIMPLES, e nao uma expressao -- colar pedacos aqui daria erro de
      -- sintaxe do PL/pgSQL na compilacao do bloco, que e imediato num DO, e a migration abortaria
      -- sem exibir a lista de conflitos que este bloco existe para exibir. Um literal so, com %s
      -- para os valores e %I para o nome da tabela, e o mesmo padrao dos guards da Seção 7.1 e do
      -- guard de volatidade. A consulta que o operador roda para listar os ids em conflito continua
      -- dentro da frase, quebrada em linha propria para dar para copiar.
      raise exception using errcode = 'P0001', message = pg_catalog.format(
        '%s conflito(s) de duplicidade por equipe em public.%I. Resolver antes de aplicar 0011 com:
select team_id, %s as chave, count(*), array_agg(id) from public.%I
  where %s group by 1, 2 having count(*) > 1;',
        v_conflicts, v_spec.tbl, v_spec.expr, v_spec.tbl, v_spec.pred
      );
    end if;
  end loop;
end $$;

-- Os tres indices de leads sao condicionais: NULL nunca colide, entao lead sem telefone
-- fica livre. phone_canonical entra sozinho -- phone e whatsapp da MESMA linha com o mesmo numero
-- nao sao duplicidade, e o par (phone_canonical, whatsapp_canonical) como chave impediria o
-- cadastro normal. A cruza entre os dois campos (numero X no phone de um lead e no whatsapp de
-- outro) e bloqueada pelo trigger de 11.4, que e a linha de defesa primaria; o indice de whatsapp
-- abaixo e so de consulta, por isso nao e unico.
create unique index if not exists leads_team_phone_key
  on public.leads (team_id, phone_canonical) where phone_canonical is not null;
create unique index if not exists leads_team_email_key
  on public.leads (team_id, email_canonical) where email_canonical is not null;
create unique index if not exists leads_team_instagram_key
  on public.leads (team_id, instagram_canonical) where instagram_canonical is not null;
create index if not exists leads_team_whatsapp_idx on public.leads (team_id, whatsapp_canonical);

-- Cliente e categoria de gasto passam a ser unicos por equipe, nao por autor: o mesmo CNPJ
-- e a mesma categoria cadastrados por dois irmaos sao o bug que a equipe cria.
-- Os dois indices antigos ficam onde estao -- clients_owner_cnpj_idx (0006:78) e
-- expense_categories_owner_name_key (0009:14) sao mais FRACOS (escopo por autor dentro de uma
-- equipe), entao nao conflitam com os novos; e os ON CONFLICT dos testes da WP3 dependem deles.
-- Nao dropar.
-- Nuance de expressao, de proposito e nao descuido: o indice de consulta da Seção 8.5
-- (expense_categories_team_active_idx, 0011:1218) indexa lower(name) sem btrim, e o legado de
-- 0009:14 tambem; o unico desta secao usa pg_catalog.lower(pg_catalog.btrim(name)). O de consulta
-- atende um filtro parcial e nao precisa de forma alguma coincidir com a chave; a chave de
-- identidade nao pode ser derrotada por espaco em branco ('  hospedagem ' e 'hospedagem' viram a
-- mesma categoria, que e o que create_expense_category ja grava ao aplicar btrim no insert). A
-- diferenca e o motivo de a auditoria de 11.3 rodar a expressao inteira da chave, e nao so o lower
-- cru. E as duas funcoes da chave aparecem com o prefixo do schema sistematico nos DOIS lados --
-- a tupla da auditoria e a expressao do indice, juntas -- porque o literal da tupla e o que vira a
-- consulta do execute format: espelhar o indice e o que o bloco promete, e o prefixo ainda tira do
-- nome qualquer dependencia da search_path no momento em que o indice e criado.
create unique index if not exists clients_team_cnpj_idx
  on public.clients (team_id, cnpj_digits) where cnpj_digits is not null;
create unique index if not exists expense_categories_team_name_key
  on public.expense_categories (team_id, pg_catalog.lower(pg_catalog.btrim(name)));

-- 11.3.1 Rotulo de exibicao do autor, restrito a membros da mesma equipe. Existe porque o trigger e
-- security invoker e profiles tem apenas a policy profiles_select_own (0001:20-24): um join direto
-- em profiles dentro do trigger devolve null para o autor que e outra pessoa, e a mensagem sairia
-- sempre com o rotulo de autor desconhecido. Nao se abre a leitura de profiles para a equipe (a
-- spec decide que profiles continua pessoal): esta funcao definer devolve SOMENTE o rotulo, nada
-- de e-mail completo e nada de linha de quem nao comparte a equipe com auth.uid().
-- Onde o e-mail nasce: profiles (0001:4-10) NAO tem coluna de e-mail -- o endereco mora em
-- auth.users. E de la que list_team_snapshot (0011:277 e 0011:285-286) e o backfill da Seção 6
-- (0011:632-642) ja leem, entao o padrao se repete aqui: auth.users fornece o endereco, profiles
-- fornece o nome, e a clausula exists so deixa passar quem esta na equipe do chamador.
create or replace function public.team_author_label(p_user_id uuid)
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(
    nullif(pg_catalog.btrim(pf.full_name), ''),
    pg_catalog.split_part(pg_catalog.lower(u.email), '@', 1)
  )
  from auth.users as u
  left join public.profiles as pf on pf.id = u.id
  where u.id = p_user_id
    and exists (
      select 1
      from public.team_members as mine
      join public.team_members as theirs on theirs.team_id = mine.team_id
      where mine.user_id = auth.uid()
        and theirs.user_id = u.id
    )
$$;

revoke all on function public.team_author_label(uuid) from public, anon;
grant execute on function public.team_author_label(uuid) to authenticated;

-- 11.4 Trigger de bloqueio. Nao filtra por autor -- o irmao precisa ser avisado do lead que o
-- usuario ja cadastrou -- entao o filtro de escopo e a equipe da propria linha, e a projeção do
-- `for` expoe other_id/other_name/other_author: o `raise` consome os dois ultimos, e o id fica no
-- record para diagnosticar a linha em conflito sem reconsultar a tabela. O nome do autor vem de
-- public.team_author_label, nunca de um join em profiles.
-- security invoker e obrigatorio, mas e preciso dizer o que ele faz de verdade: dentro de um RPC
-- security definer o trigger passa a ler leads com os privilegios do dono da funcao, e RLS nao se
-- aplica ao dono da tabela. Por isso a clausula de equipe aqui e obrigatoria e nao redundante: e
-- ela que impede a mensagem de denunciar um lead de outra equipe. No caminho de insert/update
-- direto do usuario, quem limita a leitura e a policy leads_team_select da Seção 7.2 -- e um
-- security definer aqui leria leads de outras equipes pelo caminho do RPC, o que e justamente o
-- vazamento que a spec nao quer.
-- O ordinal `10` vem depois de leads_00_stamp_team e leads_01_guard_team porque, entre triggers
-- row-level do mesmo momento, o PostgreSQL dispara em ordem alfabetica de nome: o carimbo de
-- equipe ja encontrou valor em new.team_id quando este bloco roda.
-- Porque os candidatos saem das colunas CRUS recalculadas na mao, e nao das colunas geradas:
-- phone_canonical, whatsapp_canonical, email_canonical e instagram_canonical sao generated always
-- as stored, e o PostgreSQL calcula coluna gerada stored DEPOIS dos triggers BEFORE -- num INSERT o
-- NEW ainda devolve null nelas, e num UPDATE devolve o valor ANTIGO. Ler as geradas aqui calaria o
-- bloqueio nos dois caminhos: o insert novo nunca colidiria com nada, e a edicao denunciaria o
-- canônico velho em vez do novo. As tres funcoes de normalizacao sao immutable (exigencia da
-- propria coluna gerada, guardada pelo bloco 11.2), entao chamar as tres no trigger e legal e devolve
-- exatamente o texto que o indice enxerga. Do lado consultado, a leitura continua sendo da coluna
-- gerada ja gravada da linha existente -- ali o valor existe porque a linha foi escrita antes.
create or replace function public.block_lead_duplicate()
returns trigger
language plpgsql
security invoker
set search_path = ''
as $$
declare
  v_found record;
begin
  for v_found in
    select cand.field, other.id as other_id, other.name as other_name,
           other.author as other_author
    from (
      values
        ('phone', public.canonical_phone(new.phone)),
        ('phone', public.canonical_phone(new.whatsapp)),
        ('email', public.canonical_email(new.email)),
        ('instagram', public.canonical_instagram(new.instagram))
    ) as cand(field, value)
    cross join lateral (
      select l.id, l.name, public.team_author_label(l.owner_id) as author
      from public.leads as l
      where cand.value is not null
        and l.team_id = new.team_id
        and l.id is distinct from new.id
        and (
          (cand.field = 'phone'
             and (l.phone_canonical = cand.value or l.whatsapp_canonical = cand.value))
          or (cand.field = 'email' and l.email_canonical = cand.value)
          or (cand.field = 'instagram' and l.instagram_canonical = cand.value)
        )
      order by l.created_at
      limit 1
    ) as other
  loop
    raise exception 'Lead duplicado na equipe: % já cadastrado como "%" por %.',
      v_found.field, v_found.other_name,
      coalesce(nullif(pg_catalog.btrim(v_found.other_author), ''), '(desconhecido)')
      using errcode = '23505';
  end loop;
  return new;
end;
$$;

-- Mesmo padrao de stamp_team_columns/guard_team_immutable (0011:1167-1170): revogar de public e
-- anon e reforcar o grant para authenticated. Funcao de trigger nao abre superficie de chamada
-- (o PL/pgSQL recusa chamada fora do dispatch), entao o grant existe so para garantir que o
-- disparo funcione independentemente de o executor checar EXECUTE no dispatch.
revoke all on function public.block_lead_duplicate() from public, anon;
grant execute on function public.block_lead_duplicate() to authenticated;

drop trigger if exists leads_10_block_duplicate on public.leads;
-- A lista de colunas apos o `update of` limita o disparo aos quatro campos que alimentam as chaves,
-- e isso e decisao de escopo, nao micro-otimizacao. Motivos, nesta ordem:
-- 1) A tabela pode guardar pares que colidem APENAS entre os dois campos de contato -- numero X no
--    telefone de um lead e no WhatsApp de outro. Eles entram como heranca da fusao da Seção 6, que
--    carimba a equipe em lote com os triggers de usuario desligados, e nenhuma migracao de dados os
--    remove antes do primeiro dia de equipe. Auditar e abortar a aplicacao do 0011 por esse par seria
--    o unico motivo real para o usuario nao conseguir aplicar a migration -- e por isso a lista de
--    tuplas do bloco 11.3 nao tem uma entrada para a cruza: cinco indices unicos, cinco tuplas, e o
--    par cruzado fica de fora por decisao, nao por esquecimento. Entao o par legado fica na tabela
--    ate alguem editar um dos quatro campos -- que e exatamente quando a frase com nome e autor faz
--    falta, e e quando o bloqueio passa a valer.
-- 2) Um update que nao toca nenhum dos quatro tem de continuar passando. O melhor exemplo e a
--    conversao: o convert_lead_to_client atualiza status e valor contratado do lead (0011:1422-1424),
--    e travar a conversao por causa de um numero repetido de dois irmaos trocaria um bug de cadastro
--    por um bug de fluxo -- o lead nao pode deixar de virar cliente justamente porque ja e antigo.
-- 3) Cobertura: os quatro canonicos so mudam por esses quatro campos, porque as colunas geradas sao
--    funcao exclusiva deles, e troca de equipe nao existe como caminho -- o guard de imutabilidade
--    da Seção 8 recusa mexer na equipe da linha. Um insert novo sempre dispara, esteja ou nao a
--    linha em edicao: quem impede o conflito novo e o disparo em todo INSERT, somado aos indices.
create trigger leads_10_block_duplicate
  before insert or update of phone, whatsapp, email, instagram on public.leads
  for each row execute function public.block_lead_duplicate();

-- 11.5 Consulta de conflito para a UI, que avisa durante a digitacao e nao pode depender de um
-- erro estourado. security invoker: a RLS de equipe ja limita o resultado, e nao ha motivo para
-- expor autor de outra equipe. Um so RPC para os quatro campos de contato do formulario, para a UI
-- fazer uma chamada por debounce; a saida bate com o tipo LeadConflict de src/types/team.ts:55-62.
-- O telefone dividido em duas entradas nao e redundancia: o lead guarda phone e whatsapp em colunas
-- distintas e o trigger (11.4) trata as duas como a MESMA chave, rotulada 'phone'. Se a consulta so
-- recebisse p_phone, um numero repetido apenas no WhatsApp passaria limpo na pre-checcagem e o save
-- morreria no trigger -- exatamente o falso negativo que o aviso existe para evitar.
-- Diferenca deliberada em relacao ao trigger: o RPC nao recebe o id do lead em edicao, porque o
-- formulario chama uma unica vez e o `l.id is distinct from new.id` do trigger nao tem equivalente sem
-- um quinto parametro. Quem consome descarta o proprio lead_id (Task 11) -- assim editar o proprio
-- telefone continua permitido, exatamente como o trigger permite.
-- O distinct dentro do jsonb_agg nao e enfeite: com p_phone e p_whatsapp iguais, as duas linhas de
-- `values` casam o MESMO lead com o MESMO field='phone', e o consumidor usa `${field}-${lead_id}` como
-- chave de lista no React (src/components/leads/LeadForm.tsx). Sem distinct a chave repetiria.
drop function if exists public.find_lead_conflict(text, text, text);

create or replace function public.find_lead_conflict(
  p_phone text, p_whatsapp text, p_email text, p_instagram text
)
returns jsonb
language sql
stable
security invoker
set search_path = ''
as $$
  select coalesce(
    pg_catalog.jsonb_agg(distinct pg_catalog.jsonb_build_object(
      'field', c.field,
      'lead_id', l.id,
      'lead_name', l.name,
      'status', l.status,
      'owner_id', l.owner_id,
      'owner_name', public.team_author_label(l.owner_id)
    )),
    '[]'::jsonb
  )
  from (
    values
      ('phone', public.canonical_phone(p_phone)),
      ('phone', public.canonical_phone(p_whatsapp)),
      ('email', public.canonical_email(p_email)),
      ('instagram', public.canonical_instagram(p_instagram))
  ) as c(field, value)
  join public.leads as l
    on (
      c.value is not null
      and (
        (c.field = 'phone' and (l.phone_canonical = c.value or l.whatsapp_canonical = c.value))
        or (c.field = 'email' and l.email_canonical = c.value)
        or (c.field = 'instagram' and l.instagram_canonical = c.value)
      )
    )
  where l.team_id = public.current_user_team_id()
$$;

revoke all on function public.find_lead_conflict(text, text, text, text) from public, anon;
grant execute on function public.find_lead_conflict(text, text, text, text) to authenticated;

-- ===========================================================================
-- Fim da Seção 11 e fim da migration 0011.
-- Nada acima persiste sem esta linha: o arquivo abre `begin;` antes da Seção 1, e um rollback
-- involuntario no SQL Editor desfaz as Secoes 1 a 11 inteiras. Rodar a migration e o harness
-- (supabase/tests/etapa3_teams.sql, que termina em `rollback;`) na MESMA sessao descarta a
-- migration -- sao duas execucoes, duas sessoes.
-- ===========================================================================
commit;
