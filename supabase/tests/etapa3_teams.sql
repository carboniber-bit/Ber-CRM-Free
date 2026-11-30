-- Testes do WP4 Equipe. Executar no SQL Editor do projeto alvo.
-- Encerra com rollback: nada persiste.
--
-- ===========================================================================
-- O QUE E ESPERADO PASSAR AGORA (so as Secoes 1 a 4 de 0011 existem) versus
-- DEPOIS da Secao 7 (policies por team_id, anexadas nas Tasks 4 a 6).
--
-- Enquanto o isolamento de leads/clientes/financeiro for por owner_id
-- (0002_etapa2.sql:72-77), o resultado desta bateria NAO diz nada sobre
-- isolamento de equipe. Caso a caso:
--
--   t1   GREEN hoje  - conta sem equipe: current_user_team_id() null e zero leads.
--   t2   GREEN hoje  - create_own_team e a unicidade "uma pessoa, uma equipe" sao
--                      garantias da Secao 4 + indice da Secao 2.
--   t3   RED  hoje   - unicos pontos que dependem de team_id: "membro 2 enxerga o
--                      lead do membro 1" e a leitura de team_invites pelo membro 2.
--                      Este caso SO fica verde quando as policies por team_id da
--                      Secao 7 existirem. Falhar hoje e o comportamento esperado.
--   t4   GREEN hoje  - exercita create_own_team + list_team_snapshot (RPCs definer
--                      da Secao 4), nenhuma dependencia de policy de negocio.
--   t4b  VERDE VACUO hoje - a assercao "equipe B nao ve leads da equipe A" passa
--                      porque o lead e do membro 1 (owner_id), NAO porque exista
--                      isolamento por equipe. So passa a significar o que o nome
--                      diz depois da Secao 7. Manter como anti-regressao.
--   t5   GREEN hoje  - expiracao (comparacao <=) e conferencia de e-mail vivem no
--                      corpo de accept_team_invite (Secao 4).
--   t6   GREEN hoje  - revogacao tambem e so a Secao 4.
--   t6b  GREEN hoje  - aceite duplicado idem.
--   t6c  GREEN hoje  - preview_team_invite e as grants anon/authenticated sao da
--                      Secao 4; a funcao e definer e nao depende de policy de negocio.
--
-- Regra de leitura: "todos os casos passaram" so prova isolamento de equipe quando
-- t3 estiver verde. Ate a Secao 7 aterrissar, t3 deve falhar e t4b deve ser tratado
-- como vacuo - nao como evidencia de que a equipe B ficou de fora.
-- ===========================================================================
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
  -- Envelhece o convite no papel do dono da migration: a Seção 3 deixa apenas SELECT
  -- para authenticated, entao o proprio papel nao pode gravar em team_invites. SET LOCAL
  -- ROLE e transacional e o reset role; + rollback to savepoint t5; abaixo devolvem o
  -- papel ao final do caso (mesmo padrao de etapa3_reports.sql:772-778).
  set local role postgres;
  update public.team_invites
     set expires_at = pg_catalog.now() - interval '1 minute'
     where id = (v_invite ->> 'invite_id')::uuid;
  set local role authenticated;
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

-- Caso 6c: preview_team_invite, a unica RPC executavel por anon (grant no fim da Secao 4).
-- O token existe apenas em claro no JSON devolvido por create_team_invite (a tabela guarda
-- so o hash), entao os tres papeis rodam dentro do mesmo bloco, alternando com SET LOCAL
-- ROLE (padrao de etapa3_reports.sql:772-778). Sem as grants da Secao 4 o caso aborta com
-- permission denied, nunca fica verde por vacuidade.
savepoint t6c;
set local role authenticated;
select set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000001', true);
do $$
declare v_invite jsonb; v_prev jsonb;
begin
  perform public.create_own_team('Ber Studio');
  v_invite := public.create_team_invite('membro2@test.ber');

  -- (a) anonimato real: sem sub claim, auth.uid() e null e a pagina publica ve o convite.
  set local role anon;
  perform set_config('request.jwt.claim.sub', '', true);
  v_prev := public.preview_team_invite(v_invite ->> 'token');
  if v_prev is null then
    raise exception 'Caso 6c falhou: preview anonimo retornou null';
  end if;
  if (v_prev ->> 'team_name') is distinct from 'Ber Studio' then
    raise exception 'Caso 6c falhou: preview anonimo com team_name errado: ' || v_prev::text;
  end if;
  if (v_prev ->> 'email') is distinct from 'membro2@test.ber' then
    raise exception 'Caso 6c falhou: preview anonimo com email errado: ' || v_prev::text;
  end if;
  if (v_prev ->> 'status') is distinct from 'pending' then
    raise exception 'Caso 6c falhou: preview anonimo com status errado: ' || v_prev::text;
  end if;
  if (v_prev -> 'is_mine') is distinct from 'false'::jsonb then
    raise exception 'Caso 6c falhou: is_mine verdadeiro para chamada anonima: ' || v_prev::text;
  end if;

  -- (b) o convidado correto ve is_mine true.
  set local role authenticated;
  perform set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000002', true);
  v_prev := public.preview_team_invite(v_invite ->> 'token');
  if (v_prev -> 'is_mine') is distinct from 'true'::jsonb then
    raise exception 'Caso 6c falhou: is_mine falso para o e-mail convidado: ' || v_prev::text;
  end if;
  if (v_prev ->> 'status') is distinct from 'pending' then
    raise exception 'Caso 6c falhou: preview autenticado com status errado: ' || v_prev::text;
  end if;

  -- (c) token valido no formato, inexistente no banco: o corpo da funcao RAISE
  -- 'Convite inválido.' com errcode P0001 (classe raise_exception), nao devolve null.
  begin
    perform public.preview_team_invite('0000000000000000000000000000000000000000');
    raise exception 'Caso 6c falhou: preview de token desconhecido nao abortou';
  exception when raise_exception then
    if sqlerrm not like '%Convite inv%' then raise; end if; -- esperado
  end;
end $$;
reset role;
rollback to savepoint t6c;

-- Casos 7 a 22 (leitura entre equipes pós-Seção 7, renomear, guards de
-- imutabilidade, conflitos de duplicidade) são anexados nas Tasks 4 a 6.

reset role;
rollback;
