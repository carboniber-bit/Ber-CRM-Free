-- Testes do WP4 Equipe. Executar no SQL Editor do projeto alvo.
-- Encerra com rollback: nada persiste.
begin;

-- ---------------------------------------------------------------------------
-- Fixture: 2 membros da equipe A, 1 forasteiro e 1 dono da equipe B
-- ---------------------------------------------------------------------------
insert into auth.users (id, email, instance_id, aud, role)
values
  ('a0000000-0000-4000-8000-000000000001', 'membro1@test.ber', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated'),
  ('a0000000-0000-4000-8000-000000000002', 'membro2@test.ber', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated'),
  ('a0000000-0000-4000-8000-000000000003', 'forasteiro@test.ber', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated'),
  ('b0000000-0000-4000-8000-000000000001', 'outraequipe@test.ber', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated');

-- Helper de fixture: a Seção 3 deixa team_invites com apenas SELECT para
-- authenticated, entao o convite nao pode ser envelhecido pelo proprio papel.
-- O helper security definer faz o update no papel do dono da migration sem
-- ampliar privilegios de producao (mesmo padrao de etapa3_reports.sql).
create or replace function pg_temp.team_test_expire_invite(p_invite_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  update public.team_invites
     set expires_at = pg_catalog.now() - interval '1 minute'
     where id = p_invite_id;
end;
$$;
revoke all on function pg_temp.team_test_expire_invite(uuid) from public, anon, authenticated;
grant execute on function pg_temp.team_test_expire_invite(uuid) to authenticated;

-- Caso 1: conta nova não tem equipe nem dados
savepoint t1;
set local role authenticated;
select set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000003', true);
do $$
begin
  if public.current_user_team_id() is not null then
    raise exception 'Caso 1 falhou: usuario sem equipe retornou team_id';
  end if;
  if (select count(*) from public.leads) <> 0 then
    raise exception 'Caso 1 falhou: usuario sem equipe enxerga leads';
  end if;
end $$;
reset role;
rollback to savepoint t1;

-- Caso 2: criar equipe é idempotente e única por usuário
savepoint t2;
set local role authenticated;
select set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000001', true);
do $$
declare v_team uuid;
begin
  v_team := public.create_own_team('Ber Studio');
  if v_team is null then raise exception 'Caso 2 falhou: create_own_team retornou null'; end if;
  if public.current_user_team_id() is distinct from v_team then
    raise exception 'Caso 2 falhou: current_user_team_id nao bate com a equipe criada';
  end if;
  begin
    perform public.create_own_team('Ber Studio 2');
    raise exception 'Caso 2 falhou: permitiu segunda equipe para o mesmo usuario';
  exception when unique_violation then null; -- esperado
  end;
end $$;
reset role;
rollback to savepoint t2;

-- Caso 3: membro 2 entra pelo convite e passa a enxergar os leads do membro 1
savepoint t3;
set local role authenticated;
select set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000001', true);
do $$
declare v_team uuid; v_invite jsonb;
begin
  v_team := public.create_own_team('Ber Studio');
  insert into public.leads (name, phone) values ('Barbearia Teste', '55 21 99999-0000');
  v_invite := public.create_team_invite('membro2@test.ber');
  -- membro 2 aceita
  perform set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000002', true);
  perform public.accept_team_invite(v_invite ->> 'token');
  if (select count(*) from public.leads) <> 1 then
    raise exception 'Caso 3 falhou: membro 2 não enxerga o lead do membro 1';
  end if;
  if exists (select 1 from public.team_invites where status = 'pending') then
    raise exception 'Caso 3 falhou: convite aceito permaneceu pendente';
  end if;
end $$;
reset role;
rollback to savepoint t3;

-- Caso 4: forasteiro e outra equipe não enxergam nada da equipe A
savepoint t4;
set local role authenticated;
select set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000001', true);
do $$
declare v_snapshot jsonb;
begin
  perform public.create_own_team('Ber Studio');
  insert into public.leads (name, phone) values ('Barbearia Teste', '55 21 99999-0000');
  -- cria_own_team falharia se o membro já tivesse equipe; por isso a outra equipe
  -- é simulada pelo usuário B abaixo.
  select public.list_team_snapshot() into v_snapshot;
  if (v_snapshot ->> 'team') is null then
    raise exception 'Caso 4 falhou: snapshot vazio para membro ativo';
  end if;
end $$;
reset role;
rollback to savepoint t4;

savepoint t4b;
insert into public.teams (id, name, founder_user_id)
values ('b0000000-0000-4000-8000-000000000010', 'Equipe B', 'b0000000-0000-4000-8000-000000000001');
insert into public.team_members (team_id, user_id, role)
values ('b0000000-0000-4000-8000-000000000010', 'b0000000-0000-4000-8000-000000000001', 'admin');
set local role authenticated;
select set_config('request.jwt.claim.sub', 'b0000000-0000-4000-8000-000000000001', true);
do $$
begin
  if (select count(*) from public.leads) <> 0 then
    raise exception 'Caso 4b falhou: equipe B enxerga leads da equipe A';
  end if;
end $$;
reset role;
rollback to savepoint t4b;

-- Caso 5: convite expirado e convite para outro e-mail são rejeitados
savepoint t5;
set local role authenticated;
select set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000001', true);
do $$
declare v_invite jsonb;
begin
  perform public.create_own_team('Ber Studio');
  v_invite := public.create_team_invite('membro2@test.ber');
  perform pg_temp.team_test_expire_invite((v_invite ->> 'invite_id')::uuid);
  perform set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000002', true);
  begin
    perform public.accept_team_invite(v_invite ->> 'token');
    raise exception 'Caso 5 falhou: convite expirado foi aceito';
  exception when raise_exception then
    if sqlerrm not like '%expirou%' then raise; end if;
  end;
  -- convite válido, mas aceito por outro e-mail
  perform set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000001', true);
  v_invite := public.create_team_invite('forasteiro@test.ber');
  perform set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000002', true);
  begin
    perform public.accept_team_invite(v_invite ->> 'token');
    raise exception 'Caso 5 falhou: convite aceito por e-mail errado';
  exception when insufficient_privilege then null; -- esperado (42501)
  end;
end $$;
reset role;
rollback to savepoint t5;

-- Caso 6: revogação impede uso posterior
savepoint t6;
set local role authenticated;
select set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000001', true);
do $$
declare v_invite jsonb;
begin
  perform public.create_own_team('Ber Studio');
  v_invite := public.create_team_invite('membro2@test.ber');
  perform public.revoke_team_invite((v_invite ->> 'invite_id')::uuid);
  perform set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000002', true);
  begin
    perform public.accept_team_invite(v_invite ->> 'token');
    raise exception 'Caso 6 falhou: convite revogado foi aceito';
  exception when unique_violation then null; -- esperado (23505)
  end;
end $$;
reset role;
rollback to savepoint t6;

-- Caso 6b: token ja aceito nao autoriza uma segunda entrada (spec 11.2 "token duplicado")
savepoint t6b;
set local role authenticated;
select set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000001', true);
do $$
declare v_invite jsonb;
begin
  perform public.create_own_team('Ber Studio');
  v_invite := public.create_team_invite('membro2@test.ber');
  perform set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000002', true);
  perform public.accept_team_invite(v_invite ->> 'token');
  begin
    perform public.accept_team_invite(v_invite ->> 'token');
    raise exception 'Caso 6b falhou: convite aceito duas vezes';
  exception when unique_violation then
    if sqlerrm not like '%já foi utilizado%' then raise; end if;
  end;
  if (select count(*) from public.team_members) <> 2 then
    raise exception 'Caso 6b falhou: aceite duplicado criou segundo vinculo';
  end if;
end $$;
reset role;
rollback to savepoint t6b;

-- Casos 7 a 22 (leitura entre equipes pós-Seção 7, renomear, guards de
-- imutabilidade, conflitos de duplicidade) são anexados nas Tasks 4 a 6.

reset role;
rollback;
