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
-- (2) 0011 aplicada ate a Seção 8.5, sem as Secoes 9, 10 e 11 -- t3, t4b, t7, t8, t9, t11 e t13 devem
-- passar; t10, t12 e t14..t18 continuam vermelhos porque as RPCs de negocio filtram por owner_id
-- e os joins de relatorio por autor ate a Seção 9/10 deste mesmo arquivo, e t19..t23 continuam
-- vermelhos porque as colunas geradas de e-mail/Instagram, os indices unicos por equipe, o trigger
-- de bloqueio e o RPC de pre-checagem nascem na Seção 11. Com as Secoes 9, 10 e 11 aplicadas, os
-- 27 blocos (t1..t23, incl. t4b/t6b/t6c/t6d) passam a ser a expectativa estatica.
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
--                      Secao 7 (policy de insert por equipe) + Secao 6 (not null), e a
--                      partir do carimbo da Secao 8 o caso asserta tambem a FRASE humana
--                      ('Equipe não ativa: ...', 42501) e nao só o codigo: o trigger
--                      BEFORE decide a ordem, a incognita de planner saiu do contrato.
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
    raise exception 'Caso 6c falhou: preview anonimo com team_name errado: %', v_prev::text;
  end if;
  if (v_prev ->> 'email') is distinct from 'membro2@test.ber' then
    raise exception 'Caso 6c falhou: preview anonimo com email errado: %', v_prev::text;
  end if;
  if (v_prev ->> 'status') is distinct from 'pending' then
    raise exception 'Caso 6c falhou: preview anonimo com status errado: %', v_prev::text;
  end if;
  if (v_prev -> 'is_mine') is distinct from 'false'::jsonb then
    raise exception 'Caso 6c falhou: is_mine verdadeiro para chamada anonima: %', v_prev::text;
  end if;

  -- (b) o convidado correto ve is_mine true.
  set local role authenticated;
  perform set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000002', true);
  v_prev := public.preview_team_invite(v_invite ->> 'token');
  if (v_prev -> 'is_mine') is distinct from 'true'::jsonb then
    raise exception 'Caso 6c falhou: is_mine falso para o e-mail convidado: %', v_prev::text;
  end if;
  if (v_prev ->> 'status') is distinct from 'pending' then
    raise exception 'Caso 6c falhou: preview autenticado com status errado: %', v_prev::text;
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
    raise exception 'Caso 6d falhou: is_mine verdadeiro para autenticado nao convidado: %', v_prev::text;
  end if;
  if (v_prev ->> 'status') is distinct from 'pending' then
    raise exception 'Caso 6d falhou: preview deveria dizer pending: %', v_prev::text;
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
    raise exception 'Caso 6d falhou: preview nao derivou expired: %', v_prev::text;
  end if;
  if (v_prev -> 'is_mine') is distinct from 'false'::jsonb then
    raise exception 'Caso 6d falhou: is_mine verdadeiro apos expiracao: %', v_prev::text;
  end if;

  -- (c) a mesma derivacao vale para o admin no snapshot da pagina de equipe.
  perform set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000001', true);
  v_snap := public.list_team_snapshot();
  if (v_snap -> 'invites' -> 0 ->> 'status') is distinct from 'expired' then
    raise exception 'Caso 6d falhou: snapshot nao derivou expired: %', v_snap::text;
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
declare
  v_state text;
  v_msg text;
begin
  begin
    insert into public.leads (name) values ('Sem equipe');
    raise exception 'Caso 7 falhou: insert sem equipe foi aceito';
  exception
    -- Quem recusa a linha e quando recusa mudou de dono: o carimbo stamp_team_columns (Seção 8)
    -- levanta a frase humana com 42501, e como trigger BEFORE roda antes do check de NOT NULL e
    -- antes do WITH CHECK da policy, a ordem deixou de ser incognita do planner. Os dois `when`
    -- ficam como defesa, nao como alternativa: se alguma porta mais rapida voltar a ganhar (o
    -- default de team_id cai, o trigger e desativado), o SQLSTATE muda mas a assercao de frase
    -- abaixo continua exigindo a mensagem humana -- o caso falha por frase, que e o produto.
    when insufficient_privilege then      -- esperado (42501), agora vindo do carimbo
      get stacked diagnostics v_state = returned_sqlstate; v_msg := sqlerrm;
    when not_null_violation then          -- defesa (23502), inalcancavel com o carimbo ativo
      get stacked diagnostics v_state = returned_sqlstate; v_msg := sqlerrm;
  end;
  -- Guard de vacuidade, nao redundancia: com v_msg nulo, `v_msg not like ...` da NULL e o IF abaixo
  -- nao dispara -- o caso ficaria verde sem nenhuma recusa observada.
  if v_msg is null then
    raise exception 'Caso 7 falhou: nenhuma recusa capturada (SQLSTATE?)';
  end if;
  if v_msg not like '%Equipe não ativa: crie sua equipe ou aceite um convite.%' then
    raise exception 'Caso 7 falhou: recusa % sem a frase humana: "%"', v_state, v_msg;
  end if;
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

-- Nota de numeracao (Tasks 5 e 6): os blocos que o plano escreve como casos 13-17 e 18-22 entram
-- aqui como t14..t18 e t19..t23, porque o 13 deste arquivo ja estava ocupado pelo caso de
-- fechamento do C1 acima. Os cabecalhos "-- Caso N" e as mensagens "Caso N falhou" seguem essa
-- numeracao. Os cinco casos da Task 6 (normalizacao de identificadores e bloqueio de duplicidade
-- por equipe) vao no fim do arquivo, depois de t18, na mesma ordem das Secoes do 0011: a unica
-- guarda de renomear equipe pedida ao WP4 vive na UI (Task 8), nao aqui.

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
  -- p_project_name e o 8o. parametro de convert_lead_to_client (0011:1336): sem ele a funcao
  -- nao cria projeto (0011:1462) e v_project volta null, derrubando o insert de tasks em 23502.
  v_res := public.convert_lead_to_client(v_lead, 'Site + SEO', 4200, current_date,
    null, null, null, 'Identidade Clinica Oeste');
  v_project := (v_res ->> 'project_id')::uuid;
  if v_project is null then
    raise exception 'Caso 17 falhou: conversao nao retornou project_id';
  end if;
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

-- ---------------------------------------------------------------------------
-- Casos 19 a 23 (Task 6, Seção 11 do 0011): normalizacao de identificadores e
-- bloqueio de duplicidade DENTRO da equipe. dependem das colunas geradas
-- leads.email_canonical / leads.instagram_canonical, do trigger
-- leads_10_block_duplicate, do rotulo public.team_author_label e do RPC
-- public.find_lead_conflict -- todos da Seção 11. Sem a Seção 11 aplicada, cada um
-- dos cinco aborta em RED: 19 e 23 porque o insert duplicado e aceito, 20 porque a
-- coluna gerada nao existe, 21 e 22 porque o RPC/o indice de equipe faltam.
-- ---------------------------------------------------------------------------

-- Caso 19: membro 2 cadastra o mesmo telefone (com formatacao diferente) do membro 1
savepoint t19;
set local role authenticated;
select set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000001', true);
do $$
declare v_invite jsonb;
begin
  perform public.create_own_team('Ber Studio');
  v_invite := public.create_team_invite('membro2@test.ber');
  insert into public.leads (name, phone) values ('Barbearia Norte', '5521988880000');
  perform set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000002', true);
  perform public.accept_team_invite(v_invite ->> 'token');
  begin
    insert into public.leads (name, phone) values ('Barbearia Norte Nova', '+55 (21) 98888-0000');
    raise exception 'Caso 19 falhou: duplicidade de telefone nao foi bloqueada';
  exception when unique_violation then
    -- O handler exige 23505 COM a frase do trigger: o indice unico de 11.3 tambem devolve 23505,
    -- mas com o nome do indice e a chave crua. Um bloqueio vindo do indice (trigger desligado ou
    -- fora de ordem) e regressao, nao passagem -- por isso o like no sqlerrm e a assercao real.
    if sqlerrm not like 'Lead duplicado na equipe: phone%' then
      raise exception 'Caso 19 falhou: mensagem de conflito inesperada "%"', sqlerrm;
    end if;
  end;
end $$;
reset role;
rollback to savepoint t19;

-- Caso 20: mesmo telefone em EQUIPES diferentes continua permitido (isolamento nao virou global)
savepoint t20;
-- Fixture da equipe C gravado como dono da mesa, antes da troca de role (mesmo padrao do t4b):
-- a Seção 3 so da SELECT de team_members a authenticated, entao sem isso nao ha como montar uma
-- terceira equipe sem passar por create_own_team.
insert into public.teams (id, name, founder_user_id)
values ('c0000000-0000-4000-8000-000000000010', 'Equipe C', 'b0000000-0000-4000-8000-000000000001');
insert into public.team_members (team_id, user_id, role)
values ('c0000000-0000-4000-8000-000000000010', 'b0000000-0000-4000-8000-000000000001', 'admin');
set local role authenticated;
-- Contraparte na equipe A: o rollback to savepoint t19 desfez o telefone identico daquele caso,
-- entao sem esta linha o caso seria vacuo (a equipe C nao teria com quem colidir) e passaria ate
-- com um indice unico global. O canonical igual so prova algo se as duas linhas coexistirem.
select set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000001', true);
do $$
begin
  perform public.create_own_team('Ber Studio');
  insert into public.leads (name, phone) values ('Barbearia Norte', '5521988880000');
end $$;
select set_config('request.jwt.claim.sub', 'b0000000-0000-4000-8000-000000000001', true);
do $$
begin
  -- O insert nao pode levantar nada: se a unicidade virou global, ele estoura aqui.
  insert into public.leads (name, phone) values ('Outra Barbearia Norte', '+55 21 98888-0000');
  -- Vista do membro C, vale o que a RLS dele mostra: exatamente a linha da equipe C.
  if (select count(*) from public.leads) <> 1 then
    raise exception 'Caso 20 falhou: a equipe C ve % leads em vez de 1',
      (select count(*) from public.leads);
  end if;
end $$;
reset role;
-- Leitura como dono da mesa (sem RLS) para conferir os dois lados da fronteira.
do $$
begin
  if (select count(*) from public.leads where phone_canonical = '5521988880000') <> 2 then
    raise exception 'Caso 20 falhou: o mesmo telefone nao coexistiu em duas equipes (% linhas)',
      (select count(*) from public.leads where phone_canonical = '5521988880000');
  end if;
  if (select count(distinct team_id) from public.leads
        where phone_canonical = '5521988880000') <> 2 then
    raise exception 'Caso 20 falhou: as duas linhas do mesmo telefone cairam na mesma equipe';
  end if;
end $$;
rollback to savepoint t20;

-- Caso 21: canonical_instagram normaliza @, URL e maiusculas; find_lead_conflict enxerga
-- o instagram, o telefone e o WHATSAPP (mesmo rotulo 'phone' do trigger) e deduplica pelo distinct
savepoint t21;
set local role authenticated;
select set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000001', true);
do $$
declare v_found jsonb;
begin
  perform public.create_own_team('Ber Studio');
  insert into public.leads (name, instagram) values ('Studio Pilates', 'https://instagram.com/StudioPilates/');
  if (select instagram_canonical from public.leads
      where name = 'Studio Pilates') is distinct from 'studiopilates' then
    raise exception 'Caso 21 falhou: canonical_instagram nao normalizou a URL';
  end if;
  v_found := public.find_lead_conflict(null, null, null, '@studiopilates');
  if jsonb_array_length(v_found) <> 1 then
    raise exception 'Caso 21 falhou: find_lead_conflict nao encontrou o handle (got %)', v_found;
  end if;
  if v_found -> 0 ->> 'field' <> 'instagram' then
    raise exception 'Caso 21 falhou: campo reportado errado';
  end if;

  -- Numero repetido apenas no WhatsApp: o trigger bloqueia ('phone', canonical_phone(new.whatsapp)),
  -- entao a consulta precisa enxergar a mesma chave, ou o aviso mente para a UI.
  insert into public.leads (name, whatsapp) values ('Barbearia Sul', '(11) 98888-7777');
  v_found := public.find_lead_conflict(null, '11988887777', null, null);
  if jsonb_array_length(v_found) <> 1 then
    raise exception 'Caso 21 falhou: whatsapp duplicado nao apareceu na consulta (got %)', v_found;
  end if;
  if v_found -> 0 ->> 'field' <> 'phone' then
    raise exception 'Caso 21 falhou: whatsapp foi rotulado como % em vez de phone', v_found -> 0 ->> 'field';
  end if;
  if v_found -> 0 ->> 'lead_name' <> 'Barbearia Sul' then
    raise exception 'Caso 21 falhou: a consulta devolveu outro lead';
  end if;

  -- phone e whatsapp iguais no mesmo lead casam duas linhas de `values`; o distinct e o que impede a
  -- chave de lista do React de repetir no formulario.
  insert into public.leads (name, phone, whatsapp)
    values ('Duplicado Interno', '21 97777-6666', '(21) 97777-6666');
  v_found := public.find_lead_conflict('21977776666', '21 97777-6666', null, null);
  if jsonb_array_length(v_found) <> 1 then
    raise exception 'Caso 21 falhou: distinct nao deduplicou a mesma linha (got %)', v_found;
  end if;
end $$;
reset role;
rollback to savepoint t21;

-- Caso 22: CNPJ e categoria de gasto agora colidem por equipe
savepoint t22;
set local role authenticated;
select set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000001', true);
do $$
declare v_invite jsonb; v_cnpj text := '12345678000199';
begin
  perform public.create_own_team('Ber Studio');
  v_invite := public.create_team_invite('membro2@test.ber');
  -- create_client cria cliente + contrato inicial: alem de nome e CNPJ, exige service,
  -- total_value e contracted_at (as duas checagens em 0011:1508-1514), senao aborta com 22023
  -- antes de chegar na guarda de CNPJ. creation_key muda a cada chamada porque ela e a chave de
  -- idempotencia do RPC: repetir a chave devolveria already_existed sem olhar o CNPJ, e o caso
  -- nao testaria nada.
  perform public.create_client(jsonb_build_object(
    'creation_key', gen_random_uuid(), 'name', 'Cliente A', 'cnpj', v_cnpj,
    'service', 'Hospedagem do site', 'total_value', '60.00',
    'contracted_at', to_char(current_date, 'YYYY-MM-DD')
  ));
  perform public.create_expense_category('Hospedagem');
  perform set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000002', true);
  perform public.accept_team_invite(v_invite ->> 'token');
  -- O segundo cadastro deve falhar (23505 do indice de equipe, ou a guarda equivalente do RPC,
  -- que devolve CLIENT_CNPJ_DUPLICATE com o nome do cliente antes do insert -- 0011:1531-1537).
  -- O erro e engolido de proposito: a assercao abaixo e que prova a ausencia da linha, e nao o
  -- sqlerrm. Levantar o "Caso 22 falhou" aqui dentro seria capturado pelo proprio handler.
  begin
    perform public.create_client(jsonb_build_object(
      'creation_key', gen_random_uuid(), 'name', 'Cliente A duplicado', 'cnpj', v_cnpj,
      'service', 'Hospedagem do site', 'total_value', '60.00',
      'contracted_at', to_char(current_date, 'YYYY-MM-DD')
    ));
  exception when others then null;
  end;
  if (select count(*) from public.clients where cnpj_digits = v_cnpj) <> 1 then
    raise exception 'Caso 22 falhou: CNPJ repetido na equipe criou % clientes',
      (select count(*) from public.clients where cnpj_digits = v_cnpj);
  end if;
  begin
    perform public.create_expense_category('  hospedagem ');
  exception when others then null;
  end;
  if (select count(*) from public.expense_categories
        where lower(btrim(name)) = 'hospedagem') <> 1 then
    raise exception 'Caso 22 falhou: categoria repetida na equipe foi aceita';
  end if;
end $$;
reset role;
-- Segunda passada do caso 22 (fix round 1, I5): o bloco acima NAO exercita o clients_team_cnpj_idx.
-- O create_client levanta a guarda propria CLIENT_CNPJ_DUPLICATE antes de inserir, e o handler de
-- cima engole tudo o que vier -- com o indice de equipe apagado, as assercoes acima continuariam
-- verdes. Entao agora a linha entra direto, sem RPC, como dono da mesa (sem RLS): mesma equipe,
-- AUTORES diferentes e o mesmo CNPJ. Autor diferente e o que faz do indice de equipe a unica barreira
-- possivel -- o legado old, por autor, nao casa quando os autores diferem, e e justamente o par que a
-- fusao da Seção 6 produz -- e o CNPJ novo (diferente do usado no RPC acima) impede que o primeiro
-- insert ja morra em outra constraint. Handler em `when others` com bandeira, e nao no tipo fixo como
-- o caso 13, de proposito: so assim a checagem do codigo de erro tem conteudo, porque um 42501 ou um
-- 23503 chegando aqui precisa ser nomeado, e nao lido como passagem.
do $$
declare
  v_team uuid;
  v_cnpj text := '99887766000155';
  v_barrado boolean := true;
  v_con text;
  v_state text;
begin
  select m.team_id into v_team
    from public.team_members as m
   where m.user_id = 'a0000000-0000-4000-8000-000000000001';
  if v_team is null then
    raise exception 'Caso 22 falhou: a equipe dos membros nao existe para o insert direto';
  end if;
  insert into public.clients (id, owner_id, team_id, creation_key, name, cnpj)
    values ('e0000000-0000-4000-8000-000000002201', 'a0000000-0000-4000-8000-000000000001',
            v_team, gen_random_uuid(), 'Cliente legado do caso 22', v_cnpj);
  begin
    insert into public.clients (id, owner_id, team_id, creation_key, name, cnpj)
      values ('e0000000-0000-4000-8000-000000002202', 'a0000000-0000-4000-8000-000000000002',
              v_team, gen_random_uuid(), 'Cliente legado do caso 22 bis', v_cnpj);
    v_barrado := false;
  exception when others then
    get stacked diagnostics v_state = returned_sqlstate, v_con = constraint_name;
  end;
  if not v_barrado then
    raise exception 'Caso 22 falhou: insert direto com CNPJ repetido na equipe foi aceito';
  end if;
  if v_state <> '23505' or v_con is distinct from 'clients_team_cnpj_idx' then
    raise exception 'Caso 22 falhou: o bloqueio veio de %/% em vez de 23505/clients_team_cnpj_idx',
      v_state, v_con;
  end if;
  if (select count(*) from public.clients where cnpj_digits = v_cnpj) <> 1 then
    raise exception 'Caso 22 falhou: o insert direto aceitou % linhas do mesmo CNPJ na equipe',
      (select count(*) from public.clients where cnpj_digits = v_cnpj);
  end if;
end $$;
rollback to savepoint t22;

-- Caso 23: editar o proprio lead nao gera falso positivo (spec 11.1)
savepoint t23;
set local role authenticated;
select set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000001', true);
do $$
declare v_lead uuid; v_invite jsonb;
begin
  perform public.create_own_team('Ber Studio');
  v_invite := public.create_team_invite('membro2@test.ber');
  insert into public.leads (name, phone, email)
    values ('Barbearia Norte', '5521988880000', 'ber@exemplo.com')
    returning id into v_lead;
  -- Os canonicos continuam os mesmos: sem `l.id is distinct from new.id` no trigger,
  -- o proprio update se denuncia e a edicao e abortada.
  update public.leads set name = 'Barbearia Norte Ltda' where id = v_lead;
  if (select name from public.leads where id = v_lead) <> 'Barbearia Norte Ltda' then
    raise exception 'Caso 23 falhou: edicao do proprio lead foi bloqueada';
  end if;
  -- A guarda e por linha, nao por autor: outro membro tambem edita o mesmo registro
  -- sem se denunciar (e nao por isso o conflito deixa de existir para uma outra linha).
  perform set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000002', true);
  perform public.accept_team_invite(v_invite ->> 'token');
  update public.leads set name = 'Barbearia Norte Ltda ME' where id = v_lead;
  if (select name from public.leads where id = v_lead) <> 'Barbearia Norte Ltda ME' then
    raise exception 'Caso 23 falhou: membro 2 nao conseguiu editar o lead do membro 1';
  end if;
  begin
    insert into public.leads (name, phone) values ('Clone', '5521988880000');
    raise exception 'Caso 23 falhou: a guarda por linha abriu espaco para duplicidade real';
  exception when unique_violation then
    if sqlerrm not like 'Lead duplicado na equipe: phone%' then
      raise exception 'Caso 23 falhou: mensagem de conflito inesperada "%"', sqlerrm;
    end if;
  end;
end $$;
reset role;
-- Extensao do caso 23 (fix round 1). Duas frentes novas, cada uma so provavel neste caminho:
--
-- (a) O lado do UPDATE do C1. O trigger recalcula os candidatos a partir das colunas cruas, porque
-- coluna gerada stored e preenchida DEPOIS dos triggers BEFORE: se ele lesse a gerada, o candidato de
-- um UPDATE seria o valor ANTERIOR -- aqui o anterior e null, entao a edicao que CRIA o conflito
-- passaria sem protesto. Um insert bloqueado nao prova nada disso (o t19 ja cobre o insert, e nele a
-- gerada lida do NEW seria null e o caso gritaria por outro motivo); o que discrimina e justamente
-- mudar um campo para um valor que outra linha da equipe ja tem.
set local role authenticated;
select set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000001', true);
do $$
declare v_other uuid;
begin
  insert into public.leads (name, phone) values ('Lead Editado do caso 23', '5521933334444')
    returning id into v_other;
  begin
    update public.leads set email = 'ber@exemplo.com' where id = v_other;
    raise exception 'Caso 23 falhou: update de e-mail para valor ja em uso na equipe foi aceito';
  exception when unique_violation then
    if sqlerrm not like 'Lead duplicado na equipe: email%' then
      raise exception 'Caso 23 falhou: mensagem de conflito do update inesperada "%"', sqlerrm;
    end if;
  end;
end $$;
reset role;
-- (b) O lado do I3: o par legado que colide APENAS na cruza dos dois campos de contato. Esse estado
-- nao nasce de um insert -- o proprio trigger barra o segundo numero nos dois sentidos, que e o
-- comportamento certo para o usuario. Ele existe na tabela porque a fusao da Seção 6 carimba a equipe
-- em lote com os triggers de usuario desligados, entao o fixture reproduz o mesmo mecanismo: desliga
-- o trigger pelo nome, gravam-se as duas linhas, religa-se em seguida. ALTER TABLE e transacional, e
-- tudo vive dentro do savepoint do caso -- o rollback desfaz as linhas e devolve o trigger ligado.
do $$
declare v_team uuid;
begin
  select team_id into v_team from public.leads
    where name = 'Barbearia Norte Ltda ME';
  if v_team is null then
    raise exception 'Caso 23 falhou: a equipe do lead do caso nao foi encontrada';
  end if;
  execute 'alter table public.leads disable trigger leads_10_block_duplicate';
  insert into public.leads (id, owner_id, team_id, name, phone, whatsapp)
    values ('e0000000-0000-4000-8000-000000002301', 'a0000000-0000-4000-8000-000000000001', v_team,
            'Legado A do caso 23', '5521977770000', null),
           ('e0000000-0000-4000-8000-000000002302', 'a0000000-0000-4000-8000-000000000001', v_team,
            'Legado B do caso 23', null, '5521977770000');
  execute 'alter table public.leads enable trigger leads_10_block_duplicate';
end $$;
-- As assercoes correm pelo membro 1, autor das duas linhas: o que se testa e o disparo do trigger,
-- nao a RLS. Criterio: cada assercao pode falhar por motivo proprio -- a primeira cai se o trigger
-- voltar a disparar em update que nao toca os campos de chave, as quatro do meio caem se algum dos
-- quatro entrar na lista e nao disparar, e a ultima cai se o bloqueio depender de outra coisa que nao
-- o par em conflito.
set local role authenticated;
select set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000001', true);
do $$
begin
  -- 1) Update de status nao nomeia nenhum dos quatro campos de chave: passa, mesmo com o par legado
  -- na mesa. E o caminho do convert_lead_to_client, que mexe status e valor contratado do lead.
  update public.leads set status = 'contato_realizado'
    where id = 'e0000000-0000-4000-8000-000000002301';
  if (select status from public.leads
        where id = 'e0000000-0000-4000-8000-000000002301') <> 'contato_realizado' then
    raise exception 'Caso 23 falhou: o update de status travou no par legado';
  end if;
  -- 2) a 5) Cada um dos quatro campos nomeados dispara o bloqueio, com a frase do trigger e o campo
  -- phone: o conflito denunciado e o do proprio par -- A carrega o numero no telefone, B no WhatsApp.
  begin
    update public.leads set phone = '5521911112222'
      where id = 'e0000000-0000-4000-8000-000000002302';
    raise exception 'Caso 23 falhou: update de phone num dos dois do par legado foi aceito';
  exception when unique_violation then
    if sqlerrm not like 'Lead duplicado na equipe: phone%' then
      raise exception 'Caso 23 falhou: mensagem do update de phone inesperada "%"', sqlerrm;
    end if;
  end;
  begin
    update public.leads set email = 'novo@exemplo.com'
      where id = 'e0000000-0000-4000-8000-000000002301';
    raise exception 'Caso 23 falhou: update de email num dos dois do par legado foi aceito';
  exception when unique_violation then
    if sqlerrm not like 'Lead duplicado na equipe: phone%' then
      raise exception 'Caso 23 falhou: mensagem do update de email inesperada "%"', sqlerrm;
    end if;
  end;
  begin
    update public.leads set instagram = 'legadob'
      where id = 'e0000000-0000-4000-8000-000000002302';
    raise exception 'Caso 23 falhou: update de instagram num dos dois do par legado foi aceito';
  exception when unique_violation then
    if sqlerrm not like 'Lead duplicado na equipe: phone%' then
      raise exception 'Caso 23 falhou: mensagem do update de instagram inesperada "%"', sqlerrm;
    end if;
  end;
  begin
    update public.leads set whatsapp = '5521988880000'
      where id = 'e0000000-0000-4000-8000-000000002301';
    raise exception 'Caso 23 falhou: update de whatsapp num dos dois do par legado foi aceito';
  exception when unique_violation then
    if sqlerrm not like 'Lead duplicado na equipe: phone%' then
      raise exception 'Caso 23 falhou: mensagem do update de whatsapp inesperada "%"', sqlerrm;
    end if;
  end;
  -- 6) Tirar o numero de B resolve o par, e o MESMO update de email que a assercao 3 barrava passa a
  -- valer: prova que quem barrava era a cruza entre as duas linhas, e nao um predicado que denuncia
  -- a propria linha ou qualquer update da equipe.
  update public.leads set whatsapp = '5521922223333'
    where id = 'e0000000-0000-4000-8000-000000002302';
  update public.leads set email = 'novo@exemplo.com'
    where id = 'e0000000-0000-4000-8000-000000002301';
  if (select email from public.leads
        where id = 'e0000000-0000-4000-8000-000000002301') <> 'novo@exemplo.com' then
    raise exception 'Caso 23 falhou: editar o par resolvido continuou bloqueado';
  end if;
end $$;
reset role;
rollback to savepoint t23;

reset role;
rollback;
