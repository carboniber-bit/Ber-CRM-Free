-- Testes do WP4 Equipe. Executar no SQL Editor do projeto alvo.
-- Encerra com rollback: nada persiste.
--
-- ===========================================================================
-- O QUE E ESPERADO PASSAR AGORA versus o que depende das Secoes 5 a 8.5 (Task 4)
-- e das RPCs reescritas (Task 5).
--
-- Com as Seções 5 a 8.5 deste mesmo arquivo aplicadas (Task 4), o isolamento das 16 tabelas de
-- negocio ja e por team_id: a Seção 7 derruba as 4 policies de leads de 0002_etapa2.sql:74-77 e
-- as outras 29 das tabelas de negocio e as recria sobre public.is_team_member(team_id); nos seis
-- ramos de insert a policy exige ainda public.is_team_member_of(team_id, owner_id), o substituto do
-- `auth.uid() = owner_id` legado (a garantia de que o autor e da equipe da linha). Os
-- unicos estados alcancaveis desta bateria sao entao (1) 0011 NAO aplicada -- os casos que citam
-- team_id abortam com "column team_id does not exist" e inutilizam o resto da sessao -- e
-- (2) 0011 aplicada ate a Seção 8.5, sem as Secoes 9 e 10 -- t3, t4b, t7, t8, t9, t11 e t13 devem
-- passar; t10, t12 e t14..t18 continuam vermelhos porque as RPCs de negocio filtram por owner_id
-- e os joins de relatorio por autor ate a Seção 9/10 deste mesmo arquivo. Com as Secoes 9 e 10
-- aplicadas, os 22 blocos (t1..t18, incl. t4b/t6b/t6c/t6d) passam a ser a expectativa estatica.
-- Os verbos acima sao expectativa estatica, nao resultado medido: nada deste arquivo foi executado
-- aqui, e a Regra de leitura abaixo diz o que limita a leitura de qualquer resultado.
--
-- Caso a caso:
--
--   t1   GREEN hoje  - conta sem equipe: current_user_team_id() null e zero leads.
--   t2   GREEN hoje  - create_own_team e a unicidade "uma pessoa, uma equipe" sao
--                      garantias da Secao 4 + indice da Secao 2.
--   t3   GREEN com a Seção 7 deste arquivo - "membro 2 enxerga o lead do membro 1" e a leitura
--                      de team_invites pelo membro 2 passam a valer pelo criterio de equipe
--                      (is_team_member), nao mais pelo owner_id. Este era o caso que a Task 4
--                      prometeia fechar. Continua RED se a 0011 nao foi aplicada ate a Seção 7
--                      (sem as policies de equipe o membro 2 nao ve o lead; sem a 0011 aplicada
--                      nem o insert inicial do caso roda).
--   t4   GREEN hoje  - exercita create_own_team + list_team_snapshot (RPCs definer
--                      da Secao 4), nenhuma dependencia de policy de negocio.
--   t4b  GREEN com a Seção 7 deste arquivo - deixa de ser verde-vazio: "equipe B nao ve leads da
--                      equipe A" passa a ser verdade porque a policy de select e
--                      is_team_member(team_id), e nao porque o lead pertence a outro owner_id.
--                      Mantido como anti-regressao da troca de policies.
--   t5   GREEN hoje  - expiracao (comparacao <=) e conferencia de e-mail vivem no
--                      corpo de accept_team_invite (Secao 4).
--   t6   GREEN hoje  - revogacao tambem e so a Secao 4.
--   t6b  GREEN hoje  - aceite duplicado idem.
--   t6c  GREEN hoje  - preview_team_invite e as grants anon/authenticated sao da
--                      Secao 4; a funcao e definer e nao depende de policy de negocio.
--   t6d  GREEN hoje  - cobrancas da re-visao da Task 3: status 'expired' DERIVADO
--                      (preview + snapshot) e is_mine false para autenticado que nao
--                      e o convidado. So depende das RPCs da Secao 4, por isso roda
--                      antes dos casos da Task 4.
--   t7   RED  hoje   - sem a coluna team_id nao ha o que bloquear; o insert é aceito
--                      pela policy legacy (owner_id = auth.uid()). Verde a partir da
--                      Secao 7 (policy de insert por equipe) + Secao 6 (not null).
--   t8   RED  hoje   - team_id default, updated_by e a leitura compartilhada so
--                      existem com as Secoes 6, 7 e 8. Exercita tambem o audit trail de
--                      status: o update nomeia `status` para disparar
--                      leads_log_status_change e asserta a linha de lead_activities com
--                      owner_id do pai e user_id do outro membro (o WCO legado nao passaria).
--   t9   RED  hoje   - o guard de imutabilidade nasce na Secao 8; hoje o update passa.
--   t11  VERDE VACUO hoje / GREEN depois da Secao 7 - hoje o lead da equipe C e
--                      invisivel porque e de outro owner_id, nao porque exista
--                      criterio de equipe. A assercao anti-vacuidade (fixture gravado)
--                      ja vale hoje.
--   t13  GREEN com a Seção 6.5.4 deste arquivo - filho de lead de equipe B apontando para
--                      lead da equipe A e barrado com 23503 pela FK composta
--                      (team_id, lead_id) -> leads (team_id, id). A policy de insert de 7.2
--                      NAO barra: as duas clausulas dela (is_team_member da propria linha e
--                      is_team_member_of(team_id, owner_id)) sao satisfeitas quando o atacante
--                      carimba a propria equipe e se declara autor dela -- quem barra e
--                      exclusivamente a constraint. Sem a Seção 6.5.4 a
--                      assercao 1 do caso e exatamente o ataque do C1 da revisao - ela passa a
--                      falhar com "insert aceito", porque a garantia era a policy
--                      owns_lead(lead_id) derrubada em 7.1. O caso e escrito **antes** de t10 e
--                      t12 de proposito: depende so das Secoes 5 a 8.5, e num arquivo que roda em
--                      transacao unica o que vem depois do primeiro RED pode nunca executar (ver
--                      Regra de leitura).
--   t10  RED  hoje e RED ate a Task 5 - a Seção 6.5 libera o banco, mas
--                      convert_lead_to_client ainda filtra por owner_id (0006:277) e
--                      aborta com 42501 antes de tocar a FK re-keyada.
--   t12  RED  hoje e RED ate a Task 5 - mesmo motivo em resolve_expense_client_id
--                      (0009:990). Este e o caso que a regra de linhagem da spec nao
--                      deixava escrever; a Seção 6.5 e condicional para ele, nao
--                      suficiente.
--
-- Regra de leitura: "todos os casos passaram" so prova isolamento de equipe quando t3 estiver
-- verde. A Seção 7 ja esta neste arquivo: aplicada a 0011 ate a Seção 8.5, t3, t4b e t11 sao
-- verdes pelo criterio de equipe - se voces vir t3 passar, a migration pegou, nao o contrario.
-- Sem a 0011 aplicada, t3 e RED e os casos que citam team_id dao "column team_id does not exist".
-- Como funciona a ordem: este arquivo e uma transacao unica, e um raise nao capturado poe a
-- transacao em estado abortado -- dai ate o rollback to savepoint do proprio caso as statements
-- seguintes falham com 25P02. Se o cliente recupera nesse ponto, vale a ordem fisica do arquivo;
-- se o cliente interrompe no primeiro erro, nada depois do primeiro RED executa. **Qual dos dois
-- ocorre depende do comportamento do cliente diante do primeiro erro e sera estabelecido pela
-- sessao da Task 16** - este cabecalho nao afirma nem uma coisa nem outra, entao "t13 verde" so
-- pode ser lido junto dessa observacao. Os casos que dependem da Task 5 (t10, t12 e
-- os casos 14..18, todos vermelhos ate a reescrita das RPCs) ficam depois do t13 de
-- proposito, justamente para que o erro deles nao seja a causa de o t13 (que prova
-- o C1 e depende so das Secoes 5 a 8.5) nunca executar.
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

-- Caso 6d: os dois unicos pontos que a re-visao da Task 3 cobrou e que o resto do
-- arquivo nunca afirmou. (a) 'expired' E DERIVADO em SQL (status='pending' AND
-- expires_at <= now()) e nunca gravado -- sem envelhecer o convite nem ler a derivacao,
-- nenhuma assercao exercita esse case. (b) is_mine = false so estava provado para anon
-- (t6c); um autenticado que nao e o convidado tem de receber false igualmente.
-- Envelhecer o convite exige trocar de papel: a Seção 3 deixa so SELECT para
-- authenticated (mesmo padrao de t5 e de etapa3_reports.sql:772-778).
savepoint t6d;
set local role authenticated;
select set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000001', true);
do $$
declare v_invite jsonb; v_prev jsonb; v_snap jsonb;
begin
  perform public.create_own_team('Ber Studio');
  v_invite := public.create_team_invite('membro2@test.ber');

  -- (b) autenticado logado, e-mail diferente do convidado: is_mine false e pending.
  perform set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000003', true);
  v_prev := public.preview_team_invite(v_invite ->> 'token');
  if (v_prev -> 'is_mine') is distinct from 'false'::jsonb then
    raise exception 'Caso 6d falhou: is_mine verdadeiro para autenticado nao convidado: ' || v_prev::text;
  end if;
  if (v_prev ->> 'status') is distinct from 'pending' then
    raise exception 'Caso 6d falhou: preview deveria dizer pending: ' || v_prev::text;
  end if;

  -- (a) vencido no papel de dono da migration; a derivacao tem de aparecer no preview.
  set local role postgres;
  update public.team_invites
     set expires_at = pg_catalog.now() - interval '1 minute'
     where id = (v_invite ->> 'invite_id')::uuid;
  if (select status from public.team_invites
       where id = (v_invite ->> 'invite_id')::uuid) is distinct from 'pending' then
    raise exception 'Caso 6d falhou: gravar expired em vez de derivar (storage mudou)';
  end if;
  set local role authenticated;
  perform set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000003', true);
  v_prev := public.preview_team_invite(v_invite ->> 'token');
  if (v_prev ->> 'status') is distinct from 'expired' then
    raise exception 'Caso 6d falhou: preview nao derivou expired: ' || v_prev::text;
  end if;
  if (v_prev -> 'is_mine') is distinct from 'false'::jsonb then
    raise exception 'Caso 6d falhou: is_mine verdadeiro apos expiracao: ' || v_prev::text;
  end if;

  -- (c) a mesma derivacao vale para o admin no snapshot da pagina de equipe.
  perform set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000001', true);
  v_snap := public.list_team_snapshot();
  if (v_snap -> 'invites' -> 0 ->> 'status') is distinct from 'expired' then
    raise exception 'Caso 6d falhou: snapshot nao derivou expired: ' || v_snap::text;
  end if;
end $$;
reset role;
rollback to savepoint t6d;

-- ---------------------------------------------------------------------------
-- Casos 7 a 13 (Task 4): team_id, autoria compartilhada e integridade re-keyada.
-- Ordem de execucao deliberada: primeiro os casos que ficam VERDES com as Secoes
-- 5 a 8.5 desta Task (7, 8, 9, 11, 13); por ultimo os que dependem das RPCs da Task 5
-- (10, 12). Um ERRO nao tratado dentro de uma transacao aborta o bloco e todas as
-- statements seguintes, entao caso vermelho na frente significa o resto da bateria
-- nao executada (leia a Regra de leitura no cabecalho: qual dos dois efeitos vale
-- depende do cliente e e estabelecido na Task 16).
-- ---------------------------------------------------------------------------

-- Caso 7: inserção sem equipe ativa é bloqueada
savepoint t7;
set local role authenticated;
select set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000003', true);
do $$
begin
  begin
    insert into public.leads (name) values ('Sem equipe');
    raise exception 'Caso 7 falhou: insert sem equipe foi aceito';
  exception
    -- Duas portas recusam a linha e nenhuma delas grava nada: a policy de insert
    -- (42501) e o not null de team_id (23502), que o default current_user_team_id()
    -- devolve nulo para quem nao tem equipe. A ordem relativa das duas nao e
    -- documentada pelo PostgreSQL, entao as duas sao aceitas aqui; a assercao de
    -- ausencia de linha abaixo e o que realmente fecha o caso.
    when insufficient_privilege then null; -- esperado (42501)
    when not_null_violation then null;     -- esperado (23502)
  end;
end $$;
-- Confirma na tabela, pelo papel dono e portanto imune ao RLS, que nenhuma linha entrou:
-- como authenticated sem equipe nao enxerga nada, a mesma checagem seria verde por vacuidade.
set local role postgres;
do $$
begin
  if exists (select 1 from public.leads where name = 'Sem equipe') then
    raise exception 'Caso 7 falhou: a linha sem equipe foi gravada';
  end if;
end $$;
reset role;
rollback to savepoint t7;

-- Caso 8: membros compartilham a linha, a autoria fica em owner_id/updated_by e o audit trail
-- de status (trigger com owner_id do pai) sobrevive às policies novas
savepoint t8;
set local role authenticated;
select set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000001', true);
do $$
declare v_lead uuid; v_team uuid; v_invite jsonb;
begin
  v_team := public.create_own_team('Ber Studio');
  -- updated_at entra com carimbo sentinel de proposito. leads_set_updated_at (0002:79) e
  -- `before update`, entao o insert preserva o valor escrito e o update do caso tem de troca-lo.
  -- Sem sentinel a assercao seria vacua: now() e o timestamp da transacao e a bateria inteira
  -- roda dentro de uma unica transacao, entao "antes" e "depois" seriam o mesmo instante.
  insert into public.leads (name, phone, updated_at)
    values ('Barbearia Teste', '5521999990000', '2000-01-01T00:00:00+00')
    returning id into v_lead;
  if (select updated_at from public.leads where id = v_lead)
     is distinct from '2000-01-01T00:00:00+00'::timestamptz then
    raise exception 'Caso 8 falhou: updated_at nao veio preenchido no insert';
  end if;
  if (select team_id from public.leads where id = v_lead) is distinct from v_team then
    raise exception 'Caso 8 falhou: team_id nao preenchido pelo default ou pelo trigger de carimbo (a SQL nao distingue as origens)';
  end if;
  if (select owner_id from public.leads where id = v_lead)
     is distinct from 'a0000000-0000-4000-8000-000000000001'::uuid then
    raise exception 'Caso 8 falhou: owner_id nao e o autor da linha';
  end if;
  v_invite := public.create_team_invite('membro2@test.ber');
  perform set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000002', true);
  perform public.accept_team_invite(v_invite ->> 'token');
  if (select count(*) from public.leads) <> 1 then
    raise exception 'Caso 8 falhou: membro 2 nao enxerga o lead do membro 1';
  end if;
  -- `status` entra no update de proposito: leads_log_status_change (0002:183) e `after update of
  -- status`, entao so esta coluna faz o audit trail rodar. O trigger (security invoker) insere
  -- lead_activities com owner_id = new.owner_id = membro 1 sendo auth.uid() = membro 2, que e
  -- exatamente a linha que o `with check (auth.uid() = owner_id)` legado de 7.1 barraria. Se o
  -- WCO de insert do 7.2 fosse demasiado estreito, o 42501 viria daqui, nao tratado, e o caso
  -- aborta; a assercao abaixo e o outro lado -- o trigger escreveu com o autor do pai.
  update public.leads
     set notes = 'contatado', status = 'interessado'
   where id = v_lead;
  if (select updated_by from public.leads where id = v_lead)
     is distinct from 'a0000000-0000-4000-8000-000000000002'::uuid then
    raise exception 'Caso 8 falhou: updated_by nao registra quem editou (default ou trigger de carimbo; a SQL nao distingue as origens)';
  end if;
  if (select updated_at from public.leads where id = v_lead)
     is not distinct from '2000-01-01T00:00:00+00'::timestamptz then
    raise exception 'Caso 8 falhou: o update nao reescreveu updated_at, ou seja, leads_set_updated_at (0002:79) nao disparou';
  end if;
  if (select owner_id from public.leads where id = v_lead)
     is distinct from 'a0000000-0000-4000-8000-000000000001'::uuid then
    raise exception 'Caso 8 falhou: edicao de outro membro mudou owner_id';
  end if;
  if not exists (select 1 from public.lead_activities
                  where lead_id = v_lead
                    and type = 'mudanca_status'
                    and owner_id = 'a0000000-0000-4000-8000-000000000001'::uuid
                    and user_id = 'a0000000-0000-4000-8000-000000000002'::uuid) then
    raise exception 'Caso 8 falhou: o audit trail de status nao gravou (trigger sumiu, ou o WCO de insert do 7.2 barrou a linha do outro membro)';
  end if;
end $$;
reset role;
rollback to savepoint t8;

-- Caso 9: owner_id e team_id são imutáveis após a criação
-- As atribuicoes tem de mudar o VALOR: o guard compara new is distinct from old, entao
-- "regravar o mesmo team_id" e um update legal e o teste seria verde por vacuidade. Para
-- team_id usa-se uma equipe estranha (o rejeito vem do guard, 42501); para owner_id, o
-- uuid do outro membro da fixture.
savepoint t9;
set local role postgres;
insert into public.teams (id, name, founder_user_id)
values ('c0000000-0000-4000-8000-000000000020', 'Equipe Estranha', 'b0000000-0000-4000-8000-000000000001');
set local role authenticated;
select set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000001', true);
do $$
declare v_lead uuid; v_team uuid;
begin
  perform public.create_own_team('Ber Studio');
  insert into public.leads (name) values ('Barbearia Teste') returning id into v_lead;
  v_team := public.current_user_team_id();
  begin
    update public.leads set team_id = 'c0000000-0000-4000-8000-000000000020'::uuid
      where id = v_lead;
    raise exception 'Caso 9 falhou: team_id reescrito para outra equipe';
  exception when insufficient_privilege then null; -- esperado (42501)
  end;
  begin
    update public.leads set owner_id = 'a0000000-0000-4000-8000-000000000002'::uuid
      where id = v_lead;
    raise exception 'Caso 9 falhou: owner_id reescrito para outro autor';
  exception when insufficient_privilege then null; -- esperado (42501)
  end;
  if (select team_id from public.leads where id = v_lead) is distinct from v_team then
    raise exception 'Caso 9 falhou: o team_id gravado mudou';
  end if;
  if (select owner_id from public.leads where id = v_lead)
     is distinct from 'a0000000-0000-4000-8000-000000000001'::uuid then
    raise exception 'Caso 9 falhou: o owner_id gravado mudou';
  end if;
end $$;
reset role;
rollback to savepoint t9;

-- Caso 11: leitura de outra equipe permanece vazia depois das policies de time
savepoint t11;
-- Lead da equipe C criado pelo papel dono da migration (bypassa o RLS). Sem esta linha o
-- caso seria verde por vacuidade: nao haveria nada para vazar.
set local role postgres;
insert into public.teams (id, name, founder_user_id)
values ('c0000000-0000-4000-8000-000000000010', 'Equipe C', 'b0000000-0000-4000-8000-000000000001');
insert into public.team_members (team_id, user_id, role)
values ('c0000000-0000-4000-8000-000000000010', 'b0000000-0000-4000-8000-000000000001', 'admin');
insert into public.leads (owner_id, team_id, name)
values ('b0000000-0000-4000-8000-000000000001', 'c0000000-0000-4000-8000-000000000010', 'Lead da equipe C');
do $$
begin
  -- Assercao anti-vacuidade escopada na linha do fixture (nao um count(*) da tabela
  -- inteira): no projeto alvo ja existem leads reais e um count global falharia aqui.
  if not exists (
    select 1 from public.leads
    where team_id = 'c0000000-0000-4000-8000-000000000010'
      and name = 'Lead da equipe C'
  ) then
    raise exception 'Caso 11 falhou: o fixture da equipe C nao gravou o lead';
  end if;
end $$;
set local role authenticated;
select set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000001', true);
do $$
declare v_team uuid;
begin
  v_team := public.create_own_team('Ber Studio');
  insert into public.leads (name) values ('Lead da equipe A');
  if exists (
    select 1 from public.leads
    where team_id = 'c0000000-0000-4000-8000-000000000010'
  ) then
    raise exception 'Caso 11 falhou: vazamento entre equipes';
  end if;
  if (select count(*) from public.leads) <> 1 then
    raise exception 'Caso 11 falhou: membro da equipe A nao ve exatamente um lead';
  end if;
  if (select team_id from public.leads limit 1) is distinct from v_team then
    raise exception 'Caso 11 falhou: o lead visivel nao pertence a equipe A';
  end if;
end $$;
reset role;
rollback to savepoint t11;

-- Caso 13: filho de lead cross-team e barrado pela FK composta de 6.5.4 (fechamento do C1)
-- GREEN com a Seção 6.5.4 deste arquivo (mesmo instante das demais Seções 5-8.5). Sem 6.5.4 a
-- assercao 1 e o proprio ataque do C1: a policy de insert de 7.2 deixa passar, porque so olha
-- is_team_member(team_id) da linha nova -- e team_id vem do default/trigger, sempre a equipe do
-- chamador. Barreira 23503, nao 42501: aceitar 42501 aqui seria falso verde sobre o fix.
-- Cada handler de 23503 qualifica o constraint_name: o caso prova que a FK que barrou e a
-- lead_digital_checks_lead_team_fk criada em 6.5.4, nao "uma FK qualquer".
-- Criterio das assercoes: so ficam as que podem falhar por motivo proprio. Um `if not
-- v_barrado` logo abaixo de um handler e inalcancavel -- o unico caminho que nao passa pelo
-- handler e o raise interno, que ja encerra o caso -- e um `if exists` sobre linha que nunca foi
-- gravada e vacuo pela mesma razao. O que resta sao os dois bloqueios qualificados; o controle
-- positivo (insert legitimo) e assercao por si, porque qualquer erro seu nao e tratado e encerra o
-- caso, e as colunas que ele preenche vem de defaults que o caso nao varia.
savepoint t13;
-- Fixture em uuids literais (mesmo padrao dos teams de t9 e t11, criados no papel dono da
-- migration): equipe A com o seu lead, equipe B com o seu, e um check legitimo da equipe B para
-- a assercao 2 ter o que repointar. O item 'website' do fixture e o 'instagram' dos ataques vem
-- do check de itens de 0002:226; unique (lead_id, item) de 0002:230 fica intacto de proposito.
set local role postgres;
insert into public.teams (id, name, founder_user_id)
values ('d0000000-0000-4000-8000-000000000010', 'Equipe A do caso 13', 'a0000000-0000-4000-8000-000000000001'),
       ('d0000000-0000-4000-8000-000000000020', 'Equipe B do caso 13', 'b0000000-0000-4000-8000-000000000001');
insert into public.team_members (team_id, user_id, role)
values ('d0000000-0000-4000-8000-000000000010', 'a0000000-0000-4000-8000-000000000001', 'admin'),
       ('d0000000-0000-4000-8000-000000000020', 'b0000000-0000-4000-8000-000000000001', 'admin');
insert into public.leads (id, owner_id, team_id, name)
values ('d0000000-0000-4000-8000-000000000101', 'a0000000-0000-4000-8000-000000000001', 'd0000000-0000-4000-8000-000000000010', 'Lead da equipe A (caso 13)'),
       ('d0000000-0000-4000-8000-000000000201', 'b0000000-0000-4000-8000-000000000001', 'd0000000-0000-4000-8000-000000000020', 'Lead da equipe B (caso 13)');
insert into public.lead_digital_checks (id, owner_id, team_id, lead_id, item)
values ('d0000000-0000-4000-8000-000000000901', 'b0000000-0000-4000-8000-000000000001', 'd0000000-0000-4000-8000-000000000020', 'd0000000-0000-4000-8000-000000000201', 'website');
set local role authenticated;
select set_config('request.jwt.claim.sub', 'b0000000-0000-4000-8000-000000000001', true);
do $$
declare
  v_con text;
begin
  -- 1) Ataque: membro da equipe B cria check sobre lead da equipe A. owner_id (default
  -- auth.uid()) e team_id (default current_user_team_id()) sao os dois do atacante, entao as
  -- duas clauses da policy de insert de 7.2 sao satisfeitas: quem barra e a FK de 6.5.4.
  begin
    insert into public.lead_digital_checks (lead_id, item)
      values ('d0000000-0000-4000-8000-000000000101', 'instagram');
    raise exception 'Caso 13 falhou: insert cross-team de filho de lead foi aceito (C1 aberto)';
  exception when foreign_key_violation then
    get stacked diagnostics v_con = constraint_name;
    if v_con is distinct from 'lead_digital_checks_lead_team_fk' then
      raise exception 'Caso 13 falhou: o 23503 do ataque veio da FK errada (%)', v_con;
    end if;
  end;
  -- 2) Repoint: mover o check legitimo da equipe B para o lead da equipe A.
  begin
    update public.lead_digital_checks
       set lead_id = 'd0000000-0000-4000-8000-000000000101'
     where id = 'd0000000-0000-4000-8000-000000000901';
    raise exception 'Caso 13 falhou: repoint cross-team de filho de lead foi aceito';
  exception when foreign_key_violation then
    get stacked diagnostics v_con = constraint_name;
    if v_con is distinct from 'lead_digital_checks_lead_team_fk' then
      raise exception 'Caso 13 falhou: o 23503 do repoint veio da FK errada (%)', v_con;
    end if;
  end;
  -- 3) Controle positivo: o mesmo insert mirando lead da PROPRIA equipe tem de gravar. Nao ha
  -- assercao aqui de proposito -- o sinal e o erro nao tratado: um 23503 (FK de 6.5.4 escrita com o
  -- par trocado) ou um 42501 (clausula de autoria do 7.2 demasiado estreita) aborta o bloco antes do
  -- `reset role` e a bateria grita. Checar team_id/owner_id da linha gravada seria vacuo: os dois
  -- valores vem de defaults da propria tabela (current_user_team_id() e auth.uid()) que este caso nao
  -- varia, entao nenhuma mudanca de fix os faria falhar por motivo proprio.
  insert into public.lead_digital_checks (lead_id, item)
    values ('d0000000-0000-4000-8000-000000000201', 'instagram');
end $$;
reset role;
rollback to savepoint t13;

-- Caso 10: FK composta re-keyada permite derivar registro de outro membro
-- RED ate a Task 5: o re-key da Seção 6.5 libera o banco, mas convert_lead_to_client
-- ainda filtra o lead por owner_id (0006:277 `where id = p_lead_id and owner_id = v_owner`)
-- e aborta com 42501 'Lead não encontrado ou acesso negado.' antes de chegar na FK.
savepoint t10;
set local role authenticated;
select set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000001', true);
do $$
declare v_invite jsonb; v_lead uuid; v_result jsonb; v_client uuid;
begin
  perform public.create_own_team('Ber Studio');
  v_invite := public.create_team_invite('membro2@test.ber');
  insert into public.leads (name, phone) values ('Barbearia Teste', '5521999990000')
    returning id into v_lead;
  perform set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000002', true);
  perform public.accept_team_invite(v_invite ->> 'token');
  -- membro 2 converte o lead do membro 1. Antes do re-key isto violava
  -- lead_client_links(owner_id, lead_id) -> leads(owner_id, id).
  v_result := public.convert_lead_to_client(
    v_lead, 'Identidade visual', 1500, current_date
  );
  v_client := (v_result ->> 'client_id')::uuid;
  if v_client is null then
    raise exception 'Caso 10 falhou: conversao nao retornou client_id';
  end if;
  if (select owner_id from public.lead_client_links where lead_id = v_lead)
     is distinct from 'a0000000-0000-4000-8000-000000000002'::uuid then
    raise exception 'Caso 10 falhou: o link nao registrou quem converteu como owner_id';
  end if;
  if (select team_id from public.lead_client_links where lead_id = v_lead)
     is distinct from (select team_id from public.leads where id = v_lead) then
    raise exception 'Caso 10 falhou: team_id divergente entre lead e link';
  end if;
  if (select count(*) from public.clients c
        join public.contracts k on k.client_id = c.id
       where c.id = v_client) <> 1 then
    raise exception 'Caso 10 falhou: contrato nao foi criado junto do cliente';
  end if;
end $$;
reset role;
rollback to savepoint t10;

-- Caso 12: gasto do membro 2 sobre contrato do membro 1 com categoria do membro 2
-- (o caso que derrubou a regra de linhagem da spec)
-- RED ate a Task 5: resolve_expense_client_id filtra o contrato por owner_id
-- (0009:990) e aborta com 42501 'Contrato inválido.' antes do insert. O payload usa
-- expense_date, a coluna que create_expense le (0009:1089, 0009:1130) -- 'occurred_on'
-- nao existe na RPC nem na tabela, e status e default 'pending' (0009:105) e nao e
-- parameterizado pela RPC.
savepoint t12;
set local role authenticated;
select set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000001', true);
do $$
declare v_invite jsonb; v_lead uuid; v_contract uuid; v_category uuid; v_expense uuid;
begin
  perform public.create_own_team('Ber Studio');
  v_invite := public.create_team_invite('membro2@test.ber');
  insert into public.leads (name, phone) values ('Barbearia Teste', '5521999990000')
    returning id into v_lead;
  v_contract := (public.convert_lead_to_client(v_lead, 'Site', 2000, current_date)
                 ->> 'contract_id')::uuid;
  perform set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000002', true);
  perform public.accept_team_invite(v_invite ->> 'token');
  -- create_expense_category(text) e create_expense(jsonb) retornam to_jsonb(linha),
  -- portanto a chave do identificador e 'id' (verificado em 0009:1007-1033 e 0009:1060-1145).
  v_category := (public.create_expense_category('Hospedagem') ->> 'id')::uuid;
  v_expense := (public.create_expense(jsonb_build_object(
    'description', 'Hospedagem do site',
    'amount', 60,
    'expense_date', current_date,
    'category_id', v_category,
    'contract_id', v_contract
  )) ->> 'id')::uuid;
  if v_expense is null then
    raise exception 'Caso 12 falhou: gasto com pai de dono diferente foi rejeitado';
  end if;
  if (select team_id from public.financial_expenses where id = v_expense)
     is distinct from public.current_user_team_id() then
    raise exception 'Caso 12 falhou: o gasto nao caiu na equipe compartilhada';
  end if;
end $$;
reset role;
rollback to savepoint t12;

-- Casos 19 a 23 (renomear equipe, guards de duplicidade na UI e o resto da bateria)
-- sao anexados na Task 6. A numeracao comeca no 14 porque o 13 deste arquivo ja esta
-- ocupado pelo caso de fechamento do C1 acima: os blocos da Task 5 e da Task 6 do plano, que
-- estao escritos como 13-17 e 18-22, entram aqui como t14..t18 e t19..t23 (renumere tambem os
-- cabecalhos "-- Caso N" e as mensagens "Caso N falhou" ao colar).

-- Caso 14: membro 2 edita cliente do membro 1 (update_client é definer e filtrava por owner)
savepoint t14;
set local role authenticated;
select set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000001', true);
do $$
declare v_invite jsonb; v_lead uuid; v_res jsonb; v_client uuid; v_contract uuid;
  v_name text; v_service text; v_total numeric; v_contracted_at date;
begin
  perform public.create_own_team('Ber Studio');
  v_invite := public.create_team_invite('membro2@test.ber');
  insert into public.leads (name, phone) values ('Barbearia Norte', '5521988880000')
    returning id into v_lead;
  v_res := public.convert_lead_to_client(v_lead, 'Site institucional', 1800, current_date);
  v_client := (v_res ->> 'client_id')::uuid;
  v_contract := (v_res ->> 'contract_id')::uuid;
  perform set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000002', true);
  perform public.accept_team_invite(v_invite ->> 'token');
  -- update_client (0009:533) exige contract_id, name, service, total_value e contracted_at
  -- e recusa CONTRACT_ADJUST_REQUIRED quando o total muda com parcelas existentes: o fixture
  -- relê o contrato e devolve os mesmos valores, mudando só as notes. O payload do plano,
  -- com apenas 'notes', abortava em 22023 antes de qualquer teste de equipe.
  select cl.name, ct.service, ct.total_value, ct.contracted_at
    into v_name, v_service, v_total, v_contracted_at
    from public.contracts ct
    join public.clients cl on cl.id = ct.client_id
    where ct.id = v_contract;
  v_res := public.update_client(v_client, jsonb_build_object(
    'contract_id', v_contract,
    'name', v_name,
    'service', v_service,
    'total_value', to_char(v_total, 'FM999999999990.00'),
    'contracted_at', to_char(v_contracted_at, 'YYYY-MM-DD'),
    'notes', 'Negociado pelo irmão'
  ));
  -- update_client devolve jsonb_build_object('client', …, 'contract', …) (0009:698)
  if (v_res -> 'client' ->> 'notes') is distinct from 'Negociado pelo irmão' then
    raise exception 'Caso 14 falhou: update_client do membro 2 não persistiu';
  end if;
  if (select owner_id from public.clients where id = v_client)
     is distinct from 'a0000000-0000-4000-8000-000000000001'::uuid then
    raise exception 'Caso 14 falhou: update_client reatribuiu o autor da linha';
  end if;
  if (select updated_by from public.clients where id = v_client)
     is distinct from 'a0000000-0000-4000-8000-000000000002'::uuid then
    raise exception 'Caso 14 falhou: updated_by não registrou o membro 2';
  end if;
end $$;
reset role;
rollback to savepoint t14;

-- Caso 15: membro 2 grava recebimento no contrato do membro 1 e a view financeira vê o dinheiro.
-- Antes do re-key, report_financial_entries fazia
--   join contracts ct on ct.id = p.contract_id and ct.owner_id = p.owner_id
-- com INNER JOIN: o recibo do membro 2 simplesmente desaparecia do relatório.
savepoint t15;
set local role authenticated;
select set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000001', true);
do $$
declare v_invite jsonb; v_lead uuid; v_res jsonb; v_client uuid; v_contract uuid; v_payment jsonb;
begin
  perform public.create_own_team('Ber Studio');
  v_invite := public.create_team_invite('membro2@test.ber');
  insert into public.leads (name, phone, niche, city)
    values ('Barbearia Sul', '5521977770000', 'barbearia', 'Rio de Janeiro')
    returning id into v_lead;
  v_res := public.convert_lead_to_client(v_lead, 'Landing page', 900, current_date);
  v_client := (v_res ->> 'client_id')::uuid;
  v_contract := (v_res ->> 'contract_id')::uuid;
  perform set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000002', true);
  perform public.accept_team_invite(v_invite ->> 'token');
  v_payment := public.record_payment(jsonb_build_object(
    'contract_id', v_contract, 'type', 'receipt', 'amount', '900.00',
    'received_at', to_char(now(), 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
    'idempotency_key', gen_random_uuid()
  ));
  if not exists (
    select 1 from public.report_financial_entries f
    where f.kind = 'receipt' and f.entry_id = (v_payment ->> 'id')::uuid and f.amount = 900
  ) then
    raise exception 'Caso 15 falhou: recibo de outro autor sumiu do relatório por join em owner_id';
  end if;
  if (select cd.niche from public.report_client_dimensions cd where cd.client_id = v_client)
     is distinct from 'barbearia' then
    raise exception 'Caso 15 falhou: dimensions do cliente de autor diferente se perdeu';
  end if;
end $$;
reset role;
rollback to savepoint t15;

-- Caso 16: RPC financeira do membro 2 sobre pai do membro 1 (o cenário que derrubou a linhagem)
savepoint t16;
set local role authenticated;
select set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000001', true);
do $$
declare v_invite jsonb; v_lead uuid; v_res jsonb; v_contract uuid; v_category uuid; v_expense jsonb;
begin
  perform public.create_own_team('Ber Studio');
  v_invite := public.create_team_invite('membro2@test.ber');
  insert into public.leads (name, phone) values ('Petshop Leste', '5521966660000')
    returning id into v_lead;
  v_contract := (public.convert_lead_to_client(v_lead, 'Sistema', 3000, current_date)
                 ->> 'contract_id')::uuid;
  perform set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000002', true);
  perform public.accept_team_invite(v_invite ->> 'token');
  v_category := (public.create_expense_category('Hospedagem') ->> 'id')::uuid;
  v_expense := public.create_expense(jsonb_build_object(
    'description', 'Hospedagem do site do petshop', 'amount', '60.00',
    'expense_date', current_date, 'category_id', v_category, 'contract_id', v_contract
  ));
  if not exists (
    select 1 from public.report_financial_entries f
    where f.kind = 'expense' and f.entry_id = (v_expense ->> 'id')::uuid
      and f.contract_id = v_contract and f.category_name = 'Hospedagem'
  ) then
    raise exception 'Caso 16 falhou: despesa de outro autor não chegou ao consolidado';
  end if;
end $$;
reset role;
rollback to savepoint t16;

-- Caso 17: membro 2 cria tarefa no projeto do membro 1. Tasks não têm RPC: o caminho
-- é INSERT direto pela RLS + o trigger de statement lock_project_task_mutations (0008:722).
savepoint t17;
set local role authenticated;
select set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000001', true);
do $$
declare v_invite jsonb; v_lead uuid; v_res jsonb; v_project uuid; v_task uuid;
begin
  perform public.create_own_team('Ber Studio');
  v_invite := public.create_team_invite('membro2@test.ber');
  insert into public.leads (name, phone) values ('Clinica Oeste', '5521955550000')
    returning id into v_lead;
  v_res := public.convert_lead_to_client(v_lead, 'Site + SEO', 4200, current_date);
  v_project := (v_res ->> 'project_id')::uuid;
  perform set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000002', true);
  perform public.accept_team_invite(v_invite ->> 'token');
  insert into public.project_tasks (project_id, title)
    values (v_project, 'Entregar cores finais')
    returning id into v_task;
  if (select team_id from public.project_tasks where id = v_task)
     is distinct from (select team_id from public.projects where id = v_project) then
    raise exception 'Caso 17 falhou: tarefa nasceu em outra equipe';
  end if;
  if (select owner_id from public.project_tasks where id = v_task)
     is distinct from 'a0000000-0000-4000-8000-000000000002'::uuid then
    raise exception 'Caso 17 falhou: o autor da tarefa não é quem inseriu';
  end if;
  perform public.reorder_project_tasks(v_project, array[v_task]);
end $$;
reset role;
rollback to savepoint t17;

-- Caso 18: usuário autenticado sem equipe recebe a mensagem de equipe inativa, não um erro opaco
savepoint t18;
-- O fixture do topo deste arquivo cria os quatro usuários sintéticos em auth.users; não existe
-- helper/table de seed separado (o auth_users_seed_probe do plano nunca foi criado na Task 3),
-- então o nono UUID entra pelo mesmo mecanismo: insert direto em auth.users, ainda como dono da
-- sessao, antes de trocar o role. O requisito e só existir um usuário autenticado sem team_members.
insert into auth.users (id, email, instance_id, aud, role)
values ('a0000000-0000-4000-8000-000000000009', 'semquipe@test.ber', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated');
set local role authenticated;
select set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000009', true);
do $$
begin
  begin
    perform public.create_client(jsonb_build_object('name', 'Cliente sem equipe'));
    raise exception 'Caso 18 falhou: create_client deveria ter bloqueado sem equipe';
  exception when insufficient_privilege then
    if sqlerrm not like 'Equipe não ativa%' then
      raise exception 'Caso 18 falhou: mensagem inesperada "%"', sqlerrm;
    end if;
  end;
end $$;
reset role;
rollback to savepoint t18;

reset role;
rollback;
