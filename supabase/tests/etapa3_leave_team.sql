-- Testes do leave_team (Task 16, Opção C do WP4 Equipe).
-- Executar no SQL Editor do projeto alvo, DEPOIS de aplicar supabase/migrations/
-- 0012_etapa3_leave_team.sql. Encerra com rollback: nada persiste.
--
-- ===========================================================================
-- ESTADO DESTE ARQUIVO (leia antes de interpretar qualquer linha): EXECUTADO, VERDE.
-- Bateria rodada no SQL Editor do projeto alvo em 2026-12-02, depois de aplicar a 0012. A pagina nao
-- mostrou `Failed to run sql query` nem a palavra ERROR e o ultimo conjunto devolvido foi a linha de
-- `set_config` -- que e o sinal de verde deste veiculo (mesmo criterio de etapa3_teams.sql). O
-- inventario read-only de antes e de depois da execucao e identico (team_members = 4, team_invites = 3,
-- zero linhas de fixture), entao o `rollback` final segurou: nada da bateria ficou no banco. Medicao em
-- .superpowers/sdd/2026-11-30-etapa3-equipe-colaboracao/t16-k-harness-green-log.md.
--
-- Duas assercoes so ficaram verdes depois de corrigidas contra o contrato real, e as duas correcoes
-- continuam sendo o que o arquivo testa:
--   * `->>` em vez de `->` no Caso 1 e no Caso 8 -- a 0011:264-269 e 0011:5493 sempre devolvem a chave
--     preenchida com JSON null, e o escalar jsonb null NAO e SQL NULL (medido em
--     t16-g-jsonb-null-semantics.sql: arrow_is_not_null = true);
--   * a contagem de team_members do Caso 1 e do Caso 7 escopada pela equipe da fixture -- `role
--     postgres` nao passa pelo RLS e o banco live ja tem os 4 membros da equipe real, entao contar a
--     tabela inteira dava 5 e o caso falharia sem o bug existir (medido em t16-j-live-inventory.sql).
--
-- Pre-condicao: 0011 aplicada (tables/grants/RPCs de equipe) E 0012 aplicada (leave_team + ACL).
-- Com a 0011 so, todos os casos abortam em `perform public.leave_team()` com
-- "function public.leave_team() does not exist" -- que e o RED honesto desta bateria, nao uma
-- falha de isolamento.
--
-- Ordem: cada caso abre `savepoint tN` e fecha com `rollback to savepoint tN`, entao um RED nao
-- contamina o seguinte (padrao da bateria da 0011). Continua valendo o aviso de
-- etapa3_teams.sql:92-101: num raise nao capturado a transacao cai em 25P02 e o que o cliente faz
-- diante do primeiro erro determina se os casos seguintes rodam.
--
-- O que cada caso trava:
--   t1  leave_team apaga SO a linha do chamador (ex-membro cai para team null; o outro membro
--       passa de 2 para 1 na lista do snapshot).
--   t2  Quem sai perde a leitura do que criou, e quem fica continua editando a mesma linha
--       (as policies de 0011:1089-1097 sao por equipe, sem clausula de autoria) -- ruling 5.
--   t3  Contrafactual do bug real: antes de sair o e-mail NAO e convidavel ('Esta conta já
--       pertence a outra equipe.', 0011:363); depois de sair, o mesmo convite passa.
--   t4  Convite pending do proprio e-mail vira 'revoked'; convite 'accepted' nao e tocado
--       (accepted_user_id/accepted_at preservados).
--   t5  leave_team() sem equipe -> P0001 com a frase 'Nenhuma equipe ativa para esta conta.'
--       (codigo medido em 0011:240 e 0011:421, os dois unicos precedentes da frase).
--   t6  Sair duas vezes -> a segunda recusa com a mesma frase; a primeira apaga uma linha.
--   t7  Ultimo membro sai -> a linha de teams sobrevive e os leads mantem team_id (ruling 4).
--   t8  team_author_label(ex-membro) e NULL para quem ficou e o find_lead_conflict da linha
--       orfa devolve owner_name: null (amarra a consequencia §3.1/§8.2 do lado SQL).
--   t9  Fundador que sai: teams.founder_user_id continua apontando para a conta que saiu e o
--       snapshot de quem ficou ja nao contem esse usuario (o rotulo "Fundador · " de
--       src/pages/TeamPage.tsx:230 deixa de aparecer). Documentado, nao corrigido.
--   t10 Convite pending EMITIDO por quem sai vira 'revoked' (ramo invited_by do UPDATE da 0012),
--       e o convite emitido por quem fica continua 'pending' -- a revogacao e por autoria. Fecha a
--       porta que a saida abre: accept_team_invite nao revalida a filiacao do invited_by.
-- ===========================================================================
begin;

-- ---------------------------------------------------------------------------
-- Fixture: 2 membros possiveis da equipe A, 1 forasteiro e 1 dono de outra equipe
-- (mesmos ids de etapa3_teams.sql:108-113 para que as duas baterias se leiam juntas)
-- ---------------------------------------------------------------------------
insert into auth.users (id, email, instance_id, aud, role)
values
  ('a0000000-0000-4000-8000-000000000001', 'membro1@test.ber', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated'),
  ('a0000000-0000-4000-8000-000000000002', 'membro2@test.ber', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated'),
  ('a0000000-0000-4000-8000-000000000003', 'forasteiro@test.ber', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated'),
  ('b0000000-0000-4000-8000-000000000001', 'outraequipe@test.ber', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated');

-- ---------------------------------------------------------------------------
-- Caso 1: sair remove apenas a propria linha de team_members
-- ---------------------------------------------------------------------------
savepoint t1;
set local role authenticated;
select set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000001', true);
do $$
declare
  v_team uuid;
  v_invite jsonb;
  v_snap jsonb;
begin
  v_team := public.create_own_team('Ber Studio');
  v_invite := public.create_team_invite('membro2@test.ber');
  perform set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000002', true);
  perform public.accept_team_invite(v_invite ->> 'token');
  if jsonb_array_length(public.list_team_snapshot() -> 'members') <> 2 then
    raise exception 'Caso 1 falhou: pre-condicao (2 membros) nao segurou';
  end if;

  -- A saida, pela propria pessoa.
  perform public.leave_team();
  if public.current_user_team_id() is not null then
    raise exception 'Caso 1 falhou: ex-membro ainda tem current_user_team_id()';
  end if;
  v_snap := public.list_team_snapshot();
  -- `->>` e nao `->`: a 0011:264-269 sempre devolve a chave `team`, preenchida com JSON null para
  -- quem nao tem equipe. `-> 'team'` entrega o escalar jsonb null, que NAO e SQL NULL, entao
  -- `is not null` seria verdadeiro para todo mundo (medido: arrow_is_not_null = true).
  if (v_snap ->> 'team') is not null then
    raise exception 'Caso 1 falhou: o snapshot do ex-membro ainda traz a equipe';
  end if;
  if jsonb_array_length(v_snap -> 'members') <> 0 then
    raise exception 'Caso 1 falhou: o snapshot do ex-membro ainda traz membros';
  end if;

  -- O que ficou mantem a equipe e passa a ver 1 membro, nao 2.
  perform set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000001', true);
  if public.current_user_team_id() is distinct from v_team then
    raise exception 'Caso 1 falhou: a saida do outro membro trocou a equipe de quem ficou';
  end if;
  v_snap := public.list_team_snapshot();
  if jsonb_array_length(v_snap -> 'members') <> 1 then
    raise exception 'Caso 1 falhou: membro que ficou ve % membros depois da saida',
      jsonb_array_length(v_snap -> 'members');
  end if;
  if (v_snap -> 'members' -> 0 ->> 'user_id')::uuid <> 'a0000000-0000-4000-8000-000000000001'::uuid then
    raise exception 'Caso 1 falhou: quem saiu e que continuou na lista';
  end if;
end $$;
-- Confirmacao pelo papel dono, imune ao RLS: a linha do chamador sumiu e a de quem ficou ficou.
-- Sem isto, a assercao acima seria lida so pelo canto do snapshot (que e definer).
set local role postgres;
do $$
begin
  -- Escopado pela equipe da fixture porque `role postgres` nao passa pelo RLS e o banco live ja tem
  -- membros de outras equipes (medido em t16-j-live-inventory.sql: team_members = 4, todos da equipe
  -- 'Carboni Digital', e fixture_name_taken = 0). Contar a tabela inteira daria 5 e o caso falharia
  -- sem o bug existir -- mesma razao de a assercao de cima usar o snapshot, que e por equipe.
  if (select count(*) from public.team_members as m
        join public.teams as t on t.id = m.team_id
       where t.name = 'Ber Studio') <> 1 then
    raise exception 'Caso 1 falhou: a equipe da fixture tem % membros, esperado 1',
      (select count(*) from public.team_members as m
         join public.teams as t on t.id = m.team_id
        where t.name = 'Ber Studio');
  end if;
  if exists (select 1 from public.team_members where user_id = 'a0000000-0000-4000-8000-000000000002') then
    raise exception 'Caso 1 falhou: a linha de quem saiu continua gravada';
  end if;
  if not exists (select 1 from public.teams where name = 'Ber Studio') then
    raise exception 'Caso 1 falhou: a equipe desapareceu junto com o membro';
  end if;
end $$;
reset role;
rollback to savepoint t1;

-- ---------------------------------------------------------------------------
-- Caso 2: quem sai perde a leitura do que criou; quem fica continua editando a linha
-- ---------------------------------------------------------------------------
savepoint t2;
set local role authenticated;
select set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000001', true);
do $$
declare
  v_lead uuid;
  v_invite jsonb;
begin
  perform public.create_own_team('Ber Studio');
  insert into public.leads (name, phone) values ('Barbearia Teste', '5521999990000')
    returning id into v_lead;
  v_invite := public.create_team_invite('membro2@test.ber');
  perform set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000002', true);
  perform public.accept_team_invite(v_invite ->> 'token');
  perform set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000001', true);
  if (select count(*) from public.leads) <> 1 then
    raise exception 'Caso 2 falhou: antes de sair o autor nao ve o proprio lead';
  end if;

  perform public.leave_team();
  -- Ruling 5 da Task 16: a leitura era por equipe, e a equipe acabou para ele.
  if (select count(*) from public.leads) <> 0 then
    raise exception 'Caso 2 falhou: ex-membro ainda enxerga o lead que criou';
  end if;

  -- O outro lado da mesma moeda: a policy de UPDATE (0011:1089-1097) nao exige autoria, só
  -- equipe. Se ela exigisse, este update seria o que quebraria -- e o lead ficaria orbitando
  -- sem ninguém poder editá-lo.
  perform set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000002', true);
  if (select count(*) from public.leads) <> 1 then
    raise exception 'Caso 2 falhou: quem ficou perdeu a linha que o outro criou';
  end if;
  update public.leads set notes = 'editado por quem ficou' where id = v_lead;
  if (select notes from public.leads where id = v_lead) <> 'editado por quem ficou' then
    raise exception 'Caso 2 falhou: o update de quem ficou nao foi gravado';
  end if;
end $$;
reset role;
rollback to savepoint t2;

-- ---------------------------------------------------------------------------
-- Caso 3: contrafactual do bug real -- depois de sair, o mesmo e-mail volta a ser convidavel
-- ---------------------------------------------------------------------------
savepoint t3;
set local role authenticated;
select set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000001', true);
do $$
declare
  v_invite jsonb;
  v_state text;
  v_msg text;
  v_passou boolean;
begin
  perform public.create_own_team('Ber Studio');
  v_invite := public.create_team_invite('membro2@test.ber');
  perform set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000002', true);
  perform public.accept_team_invite(v_invite ->> 'token');

  -- O estado em que a Task 16 chegou ao usuario: uma equipe B qualquer tentando convidar o
  -- e-mail de quem ja tem linha em team_members. Guard de 0011:357-364.
  perform set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000003', true);
  perform public.create_own_team('Equipe do forasteiro');
  v_passou := false;
  begin
    perform public.create_team_invite('membro2@test.ber');
    v_passou := true;
  exception when others then
    get stacked diagnostics v_state = returned_sqlstate; v_msg := sqlerrm;
  end;
  if v_passou then
    raise exception 'Caso 3 falhou: o contrafactual nao segurou -- convidar membro2 enquanto ele esta na equipe A foi aceito';
  end if;
  if v_state <> '23505' or v_msg <> 'Esta conta já pertence a outra equipe.' then
    raise exception 'Caso 3 falhou: recusa inesperada antes da saida (%): "%"', v_state, v_msg;
  end if;

  -- A saida existe exatamente para este passo: o mesmo convite, agora, tem de passar.
  perform set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000002', true);
  perform public.leave_team();
  perform set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000003', true);
  v_invite := public.create_team_invite('membro2@test.ber');
  if v_invite is null or (v_invite ->> 'token') is null then
    raise exception 'Caso 3 falhou: create_team_invite nao devolveu token depois da saida';
  end if;
  if (v_invite ->> 'email') <> 'membro2@test.ber' then
    raise exception 'Caso 3 falhou: convite reaberto para o e-mail errado: "%"', v_invite ->> 'email';
  end if;
end $$;
reset role;
rollback to savepoint t3;

-- ---------------------------------------------------------------------------
-- Caso 4: convite pending do proprio e-mail vira revoked; convite accepted nao e tocado
-- ---------------------------------------------------------------------------
savepoint t4;
set local role authenticated;
select set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000001', true);
do $$
declare v_invite jsonb;
begin
  perform public.create_own_team('Ber Studio');
  v_invite := public.create_team_invite('membro2@test.ber');
  perform set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000002', true);
  perform public.accept_team_invite(v_invite ->> 'token');
end $$;
-- O ramo de revogacao do leave_team so e alcancavel por um estado que o proprio
-- create_team_invite nao produz: convidar membro2 de novo, estando ele na equipe, cai em
-- 'Essa pessoa já é membro da equipe.' (0011:348-355). A linha pending entra entao pelo papel
-- dono, como etapa3_teams.sql:530-532 faz com teams. O e-mail entra MISTO PARA PROVAR o
-- pg_catalog.lower(email) do UPDATE: um `where email = v_email` cru deixaria a linha pendente.
set local role postgres;
do $$
begin
  insert into public.team_invites (team_id, email, role, token_hash, invited_by, expires_at)
  select t.id, 'Membro2@Test.ber', 'admin',
         pg_catalog.encode(
           pg_catalog.sha256(pg_catalog.convert_to('leave-team-fixture-token-4', 'utf8')), 'hex'),
         'a0000000-0000-4000-8000-000000000001',
         pg_catalog.now() + interval '7 days'
    from public.teams as t where t.name = 'Ber Studio';
  if not found then
    raise exception 'Caso 4 falhou: a fixture pending nao encontrou a equipe';
  end if;
end $$;
set local role authenticated;
select set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000002', true);
do $$
begin
  perform public.leave_team();
end $$;
set local role postgres;
do $$
begin
  if exists (
    select 1 from public.team_invites
     where pg_catalog.lower(email) = 'membro2@test.ber' and status = 'pending'
  ) then
    raise exception 'Caso 4 falhou: sobrou convite pending para o e-mail de quem saiu';
  end if;
  if not exists (
    select 1 from public.team_invites
     where email = 'Membro2@Test.ber' and status = 'revoked'
  ) then
    raise exception 'Caso 4 falhou: o convite pending misto para maiuscula nao foi revogado (o lower() do WHERE e o que testamos aqui)';
  end if;
  -- O aceite original nao se toca: accepted_user_id/accepted_at sao a unica memoria de quem
  -- entrou por convite, e revoga-los seria apagar auditoria para economizar uma clausula.
  if not exists (
    select 1 from public.team_invites
     where email = 'membro2@test.ber' and status = 'accepted'
       and accepted_user_id = 'a0000000-0000-4000-8000-000000000002'::uuid
       and accepted_at is not null
  ) then
    raise exception 'Caso 4 falhou: o convite aceito foi reescrito/apagado pela saida';
  end if;
end $$;
reset role;
rollback to savepoint t4;

-- ---------------------------------------------------------------------------
-- Caso 5: leave_team() sem equipe ativa recusa com P0001 e a frase da casa
-- ---------------------------------------------------------------------------
savepoint t5;
set local role authenticated;
select set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000003', true);
do $$
declare
  v_state text;
  v_msg text;
  v_recusou boolean := false;
begin
  begin
    perform public.leave_team();
  exception when others then
    v_recusou := true;
    get stacked diagnostics v_state = returned_sqlstate; v_msg := sqlerrm;
  end;
  if not v_recusou then
    raise exception 'Caso 5 falhou: leave_team() sem equipe nao recusou nada';
  end if;
  if v_state <> 'P0001' then
    raise exception 'Caso 5 falhou: SQLSTATE "%" em vez de P0001 (medido em 0011:240 e 0011:421)', v_state;
  end if;
  if v_msg <> 'Nenhuma equipe ativa para esta conta.' then
    raise exception 'Caso 5 falhou: frase "%" em vez da frase reutilizada', v_msg;
  end if;
end $$;
reset role;
rollback to savepoint t5;

-- ---------------------------------------------------------------------------
-- Caso 6: sair duas vezes -- a segunda recusa com a mesma frase
-- ---------------------------------------------------------------------------
savepoint t6;
set local role authenticated;
select set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000001', true);
do $$
declare
  v_state text;
  v_msg text;
  v_recusou boolean := false;
begin
  perform public.create_own_team('Ber Studio');
  perform public.leave_team();
  if public.current_user_team_id() is not null then
    raise exception 'Caso 6 falhou: a primeira saida nao tirou a equipe';
  end if;
  begin
    perform public.leave_team();
  exception when others then
    v_recusou := true;
    get stacked diagnostics v_state = returned_sqlstate; v_msg := sqlerrm;
  end;
  if not v_recusou then
    raise exception 'Caso 6 falhou: a segunda saida foi aceita (o guard de equipe ativa nao roda?)';
  end if;
  if v_state <> 'P0001' or v_msg <> 'Nenhuma equipe ativa para esta conta.' then
    raise exception 'Caso 6 falhou: segunda saida recusou com "%" / "%"', v_state, v_msg;
  end if;
end $$;
-- A segunda saida nao pode ter levado a equipe junto. Lida pelo papel dono porque, depois de
-- sair, o proprio chamador nao tem policy que lhe mostre a linha de teams (0011:185-186).
set local role postgres;
do $$
begin
  if not exists (select 1 from public.teams where name = 'Ber Studio') then
    raise exception 'Caso 6 falhou: a segunda tentativa de saida apagou a equipe';
  end if;
  if exists (select 1 from public.team_members where user_id = 'a0000000-0000-4000-8000-000000000001') then
    raise exception 'Caso 6 falhou: a conta voltou a ter linha em team_members';
  end if;
end $$;
reset role;
rollback to savepoint t6;

-- ---------------------------------------------------------------------------
-- Caso 7: ultimo membro sai -- a equipe sobrevive vazia e os leads mantem team_id (ruling 4)
-- ---------------------------------------------------------------------------
savepoint t7;
set local role authenticated;
select set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000001', true);
do $$
declare v_lead uuid; v_team uuid;
begin
  v_team := public.create_own_team('Ber Studio');
  insert into public.leads (name, phone) values ('Barbearia Solitaria', '5521977770000')
    returning id into v_lead;
  perform public.leave_team();
  if public.current_user_team_id() is not null then
    raise exception 'Caso 7 falhou: o ultimo membro ainda tem equipe';
  end if;
  if (select count(*) from public.leads) <> 0 then
    raise exception 'Caso 7 falhou: quem saiu ainda enxerga o proprio lead';
  end if;
end $$;
-- Leitura pelo dono da tabela: quem saiu nao ve nada, entao so o papel dono distingue
-- "a linha sumiu" de "a linha la, mas invisivel" (mesmo motivo de etapa3_teams.sql:447-455).
set local role postgres;
do $$
begin
  if not exists (select 1 from public.teams where name = 'Ber Studio') then
    raise exception 'Caso 7 falhou: a equipe foi apagada junto com o ultimo membro (ruling 4 diz o contrario)';
  end if;
  if (select count(*) from public.team_members as m
        join public.teams as t on t.id = m.team_id
       where t.name = 'Ber Studio') <> 0 then
    raise exception 'Caso 7 falhou: sobrou membro numa equipe que ficou vazia';
  end if;
  if (select l.team_id from public.leads as l where l.name = 'Barbearia Solitaria')
       is distinct from (select t.id from public.teams as t where t.name = 'Ber Studio') then
    raise exception 'Caso 7 falhou: o lead perdeu o team_id quando o ultimo membro saiu';
  end if;
  if (select owner_id from public.leads where name = 'Barbearia Solitaria')
       is distinct from 'a0000000-0000-4000-8000-000000000001'::uuid then
    raise exception 'Caso 7 falhou: a saida reescreveu owner_id (a autoria tinha de ficar)';
  end if;
end $$;
reset role;
rollback to savepoint t7;

-- ---------------------------------------------------------------------------
-- Caso 8: o rotulo de autor do ex-membro cai para NULL e o conflito da linha orfa fica sem nome
-- ---------------------------------------------------------------------------
savepoint t8;
set local role authenticated;
select set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000001', true);
do $$
declare
  v_lead uuid;
  v_invite jsonb;
  v_out jsonb;
begin
  perform public.create_own_team('Ber Studio');
  insert into public.leads (name, phone) values ('Barbearia Autor Ausente', '5521966660000')
    returning id into v_lead;
  v_invite := public.create_team_invite('membro2@test.ber');
  perform set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000002', true);
  perform public.accept_team_invite(v_invite ->> 'token');

  -- Anti-vacuidade: com os dois na equipe, o rotulo EXISTE (sem profile, vem o prefixo do
  -- e-mail -- 0011:5342-5345). Se esta assercao falhar, o NULL abaixo e vacuo.
  if public.team_author_label('a0000000-0000-4000-8000-000000000001'::uuid) is null then
    raise exception 'Caso 8 falhou: team_author_label ja era null ANTES da saida';
  end if;

  perform set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000001', true);
  perform public.leave_team();

  -- Quem ficou: a linha continua visivel, o autor nao.
  perform set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000002', true);
  if (select count(*) from public.leads where id = v_lead) <> 1 then
    raise exception 'Caso 8 falhou: a linha orfa sumiu da leitura de quem ficou';
  end if;
  if public.team_author_label('a0000000-0000-4000-8000-000000000001'::uuid) is not null then
    raise exception 'Caso 8 falhou: team_author_label do ex-membro ainda devolve rotulo';
  end if;
  v_out := public.find_lead_conflict('5521966660000', null, null, null);
  if jsonb_array_length(v_out) <> 1 then
    raise exception 'Caso 8 falhou: find_lead_conflict da linha orfa devolveu % itens', jsonb_array_length(v_out);
  end if;
  if (v_out -> 0 ->> 'lead_id')::uuid <> v_lead then
    raise exception 'Caso 8 falhou: o conflito encontrado nao e a linha orfa';
  end if;
  -- Mesmo `->>` do Caso 1: 0011:5493 monta `'owner_name', team_author_label(...)` dentro de
  -- jsonb_build_object, entao um rotulo NULL vira JSON null com a chave presente.
  if (v_out -> 0 ->> 'owner_name') is not null then
    raise exception 'Caso 8 falhou: owner_name veio como "%" em vez de null', v_out -> 0 ->> 'owner_name';
  end if;
end $$;
reset role;
rollback to savepoint t8;

-- ---------------------------------------------------------------------------
-- Caso 9: fundador que sai -- founder_user_id permanece, a lista de membros nao
-- ---------------------------------------------------------------------------
savepoint t9;
set local role authenticated;
select set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000001', true);
do $$
declare
  v_team uuid;
  v_invite jsonb;
  v_snap jsonb;
begin
  v_team := public.create_own_team('Ber Studio');
  v_invite := public.create_team_invite('membro2@test.ber');
  perform set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000002', true);
  perform public.accept_team_invite(v_invite ->> 'token');
  -- Pre-condicao positiva, como t1:71-73. Sem ela, uma fixture que nao chegou a 2 membros faria as
  -- tres assercoes abaixo passarem em silencio: `v_snap -> 'members'` ausente devolve zero linhas
  -- para o jsonb_array_elements e `->> 'founder_user_id'` sobre objeto null da NULL, que nunca
  -- <> o uuid do fundador.
  if jsonb_array_length(public.list_team_snapshot() -> 'members') <> 2 then
    raise exception 'Caso 9 falhou: pre-condicao (2 membros) nao segurou';
  end if;

  -- O fundador sai, nao o convidado.
  perform set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000001', true);
  perform public.leave_team();

  perform set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000002', true);
  if public.current_user_team_id() is distinct from v_team then
    raise exception 'Caso 9 falhou: a saida do fundador tirou a equipe de quem ficou';
  end if;
  v_snap := public.list_team_snapshot();
  if (v_snap -> 'team' ->> 'founder_user_id')::uuid
       <> 'a0000000-0000-4000-8000-000000000001'::uuid then
    raise exception 'Caso 9 falhou: founder_user_id deixou de apontar para a conta que saiu';
  end if;
  if exists (
    select 1 from pg_catalog.jsonb_array_elements(v_snap -> 'members') as e
     where (e ->> 'user_id')::uuid = 'a0000000-0000-4000-8000-000000000001'::uuid
  ) then
    raise exception 'Caso 9 falhou: o fundador que saiu continua na lista de membros';
  end if;
end $$;
set local role postgres;
do $$
begin
  -- A FK de 0011:46 e `on delete restrict` em auth.users e o delete de team_members nao toca
  -- teams: a linha segue apontando para uma conta que nao e mais membro. E isso que o rotulo
  -- "Fundador · " de src/pages/TeamPage.tsx:230 deixa de aparecer -- o id nao esta mais em
  -- members, entao o map nunca recebe o par. Documentado aqui, nao corrigido.
  if not exists (
    select 1 from public.teams as t
     where t.name = 'Ber Studio'
       and t.founder_user_id = 'a0000000-0000-4000-8000-000000000001'::uuid
  ) then
    raise exception 'Caso 9 falhou: teams.founder_user_id foi alterado/apagado pela saida';
  end if;
end $$;
reset role;
rollback to savepoint t9;

-- ---------------------------------------------------------------------------
-- Caso 10: convite pendente EMITIDO por quem sai morre com ele; o de quem fica
-- ---------------------------------------------------------------------------
-- e a contraparte do t4. La o convite morto e o que apontava para o e-mail da pessoa; aqui e o que
-- a pessoa emitiu para terceiro, ramo `invited_by = v_user` do UPDATE da 0012. A porta que ele fecha:
-- accept_team_invite (0011:477-529) nao reconfere se o autor do convite ainda e membro, entao um
-- ultimo membro que sai deixaria na equipe um convite vivo entregando as linhas dele a quem o
-- aceitasse. A segunda assercao -- o convite de quem FICA continua pending -- e o que impede este
-- caso de passar com um update que revogasse a equipe inteira por engano.
savepoint t10;
set local role authenticated;
select set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000001', true);
do $$
declare
  v_convite_m2 jsonb;
begin
  perform public.create_own_team('Ber Studio');
  -- Pendente cujo AUTOR e o fundador: tem de sobreviver à saida do outro membro.
  perform public.create_team_invite('forasteiro@test.ber');
  v_convite_m2 := public.create_team_invite('membro2@test.ber');
  perform set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000002', true);
  perform public.accept_team_invite(v_convite_m2 ->> 'token');
  -- Pendente cujo AUTOR e o convidado que acaba de entrar: e este que a saida tem de revogar.
  perform public.create_team_invite('convidado2@test.ber');
  if jsonb_array_length(public.list_team_snapshot() -> 'members') <> 2 then
    raise exception 'Caso 10 falhou: pre-condicao (2 membros) nao segurou';
  end if;
  if (select count(*) from public.team_invites where status = 'pending') <> 2 then
    raise exception 'Caso 10 falhou: pre-condicao (2 convites pending) nao segurou';
  end if;

  -- Sai o convidado, que e o autor de um dos dois pendentes.
  perform public.leave_team();
end $$;
set local role postgres;
do $$
begin
  if exists (
    select 1 from public.team_invites
     where email = 'convidado2@test.ber' and status = 'pending'
  ) then
    raise exception 'Caso 10 falhou: o convite emitido por quem saiu continua pendente';
  end if;
  if not exists (
    select 1 from public.team_invites
     where email = 'convidado2@test.ber' and status = 'revoked'
       and invited_by = 'a0000000-0000-4000-8000-000000000002'::uuid
  ) then
    raise exception 'Caso 10 falhou: o convite do autor que saiu nao virou revoked';
  end if;
  -- Quem fica mantem o convite que emitiu: a revogacao e por autoria, nao por equipe.
  if not exists (
    select 1 from public.team_invites
     where email = 'forasteiro@test.ber' and status = 'pending'
       and invited_by = 'a0000000-0000-4000-8000-000000000001'::uuid
  ) then
    raise exception 'Caso 10 falhou: a saida revogou o convite de quem ficou';
  end if;
end $$;
reset role;
rollback to savepoint t10;

-- ---------------------------------------------------------------------------
-- Item 10 (comentario, nao caso): o papel sob o qual esta bateria roda
-- ---------------------------------------------------------------------------
-- Toda assercao de comportamento de leave_team acontece sob `set local role authenticated`,
-- porque e o unico papel com EXECUTE na funcao (o par revoke/grant de 0012, no padrao de
-- 0011:5358-5359) e o unico em que auth.uid() tem significado -- a identidade da RPC e a claim
-- request.jwt.claim.sub, que so existe no caminho do PostgREST. `set local role postgres` aparece
-- em t1/t4/t6/t7/t9/t10 exclusivamente para LER linhas que o RLS esconde de qualquer membro restante
-- (confirmar o delete, o status dos convites, o team_id orfao e o founder_user_id), no mesmo
-- papel que etapa3_teams.sql:449 e :530 tem la -- nunca para chamar leave_team().
-- Ficam declaradamente FORA desta bateria, por limitacao do veiculo e nao por decisao:
--   * o ramo 'Sessão autenticada necessária.' (42501, leave_team chamada sem claim) -- exigir
--     sessao sem claim e o caminho do service_role/anon, que o gate desta tarefa proibe;
--   * o caminho `anon` (sem EXECUTE depois do revoke) -- a bateria da 0011 tambem nao o cobre,
--     e pelo mesmo motivo: alcancar anon exige chave de API e sessao HTTP, nao SQL Editor;
--   * a corrida de duas sessoes concorrentes no advisory lock de 0012 (mesmo motivo de
--     etapa3_teams.sql:1211-1216 com os locks das RPCs de negocio): o t6 cobre o efeito visivel
--     (a segunda saida recusa), nao a concurrencia real, que precisa de duas sessoes.
-- ---------------------------------------------------------------------------

reset role;
rollback;
