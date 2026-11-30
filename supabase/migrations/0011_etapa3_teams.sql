-- WP4 — Equipe e colaboracao.
-- Aditiva em relacao a 0010. Altera policies/RPCs das tabelas de negocio.
-- Aplicar SOMENTE com backup logico previo e confirmacao explicita do usuario.
--
-- NAO APLICAR ISOLADO: este arquivo abre `begin;` (abaixo) e o `commit;` correspondente
-- so e escrito ao final da Seção 8 (Task 6). As Seções 1 a 4, sozinhas, nunca formam uma
-- migration aplicavel em isolamento.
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
-- Continuação contratual (Tasks 4, 5 e 6 anexam abaixo, na mesma transacao):
--   Seção 5 — team_id/updated_by nas tabelas de negocio
--   Seção 6 — backfill de equipes e owner_id
--   Seção 7 — policies de equipe substituindo as de dono
--   Seção 8 — triggers de imutabilidade (obrigatoriamente depois do backfill)
-- O commit; desta migration e escrito ao final da ultima secao: as Seções 1 a 4
-- ainda nao formam um arquivo aplicavel isoladamente (deixa o isolamento em
-- owner_id ativo enquanto team_id nao existe).
-- ===========================================================================
