-- supabase/migrations/0012_etapa3_leave_team.sql
-- WP4 (complemento, Task 16 Opcao C) — saida voluntaria da propria equipe.
-- Dependente da 0011: usa public.current_user_team_id(), public.team_members,
-- public.team_invites e o indice unico por user_id que ela criou. Aditiva: nenhuma tabela,
-- policy, grant ou RPC da 0011 e alterada por este arquivo.
-- Aplicar SOMENTE com backup logico previo e confirmacao explicita do usuario.
-- O harness correspondente e supabase/tests/etapa3_leave_team.sql e termina em `rollback;`:
-- rodar migration e teste na MESMA sessao do SQL Editor faz o rollback descartar a migration.
-- Sao duas execucoes (duas sessoes) separadas, nesta ordem.

begin;

-- ===========================================================================
-- Seção 1 — PREMISSA REVOGADA na 0011 (leitor: comecar por aqui)
-- ===========================================================================
-- A 0011 decide nao implementar remocao de membro e apoia a decisao numa premissa de escopo.
-- O texto esta em 0011:1031-1033, no comentario da Seção 7.2 que recusa a clausula de autoria no
-- ramo UPDATE das policies de negocio, e diz, literal (0011 escreve os comentarios sem acento):
-- "hipotese que nao existe neste WP: remover membro nao esta implementado (a pagina `/equipe`,
-- Task 8, diz isso em texto) e o ciclo de vida do membro fica para o pacote de Seguranca". A
-- pagina afirmava isso mesmo, em src/pages/TeamPage.tsx:237-240: "Remover um membro não está
-- disponível nesta versão: excluir contas afetaria o histórico das linhas que ele criou. Isso
-- entra no pacote de Segurança."
--
-- Essa premissa foi derrubada por observacao, nao por decisao de design: sem saida, a linha
-- remanescente em team_members de uma conta que ja participou de uma equipe bloqueia o convite
-- novo dela, porque 0011:357-364 (guard inline dentro de create_team_invite, que nasce em
-- 0011:320) recusa com 'Esta conta já pertence a outra equipe.' (23505) sempre que o e-mail
-- casa com QUALQUER linha de team_members, de qualquer equipe. Foi o erro real que a Task 16
-- reproduziu no banco: o usuario convidou uma conta com historico de equipe e o convite morreu
-- ahi, sem haver para onde levar a conta. A garantia de "uma pessoa, uma equipe" do indice unico
-- (0011:62) segue de pe -- o que nao existia era o caminho de saida dela.
--
-- Esta migration abre esse caminho sem tocar na 0011 aplicada. As tres decisoes que ela toma
-- (e as tres que ela explicitamente NAO toma):
--   1. DELETE fisico da linha de team_members, sem coluna `left_at`. Soft-delete quebraria os
--      tres guards que leem team_members como "presenca" -- 0011:218-220 (create_own_team),
--      0011:357-364 (create_team_invite) e 0011:518-520 (accept_team_invite) -- e cada um deles
--      exigiria reescrever a 0011 ja aplicada, o que o plano nao autoriza. Custo: a saida nao
--      fica auditavel; nenhum plano vigente pede trilha de saida de membro.
--   2. Self-scoped: nenhuma assinatura de usuario ou de equipe. leave_team() sai de auth.uid()
--      exatamente como rename_team (0011:230) e revoke_team_invite (0011:411) ja operam sozinhos
--      sobre a equipe do chamador. Um p_email/p_user_id seria superficie para remover TERCEIRO,
--      e isso continua fora do escopo (o motivo de seguranca da 0011 -- excluir conta afeta o
--      historico das linhas que a pessoa criou -- permanece valido para terceiros).
--   3. Todo convite `pending` desta equipe cujo AUTOR e quem sai morre com a saida (alem do convite
--      que apontava para o e-mail dela). Nao e enfeite de higiene: accept_team_invite
--      (0011:477-529) valida token, status, expiracao, e-mail e a filiacao de quem aceita
--      (0011:518-520), mas nunca revalida se `invited_by` ainda e membro. Sem isto, o ultimo membro
--      que sai deixaria na equipe vazia -- que a decisao 4 abaixo mantem viva de proposito -- um
--      convite ainda valido, e quem o aceitasse entraria sozinho numa equipe dona das
--      linhas de quem saiu. Coberto por t10 do harness.
--   4. NAO apaga a equipe quando o ultimo membro sai: teams sobrevive vazia, com
--      founder_user_id (FK `on delete restrict`, 0011:46) apontando para uma conta que nao e mais
--      membro. Decisao D2 da Task 16: documentar, nao codificar apagamento -- seria destrutivo
--      e pede escolha explicita do usuario. Ver t7/t9 do harness.
--   5. NAO cria RPC de "reentrar" em uma equipe de que se saiu. O caminho de volta e o que ja
--      existe: create_own_team (0011:199) ou um convite novo aceito por accept_team_invite
--      (0011:477). Ruling 7 da Task 16.
--   6. NAO da ao chamador permissao de escrever em team_members por fora da RPC: os grants da 0011 sao
--      `grant select` (0011:110) e a unica policy da tabela e de SELECT (0011:188-190). E por
--      isso a funcao e `security definer` -- o delete acontece com o dono da tabela, dentro de
--      um corpo que so alcanca a propria linha (where user_id = v_user).
-- ===========================================================================
create or replace function public.leave_team()
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user uuid := auth.uid();
  v_team uuid := public.current_user_team_id();
  v_email text;
begin
  if v_user is null then
    raise exception 'Sessão autenticada necessária.' using errcode = '42501';
  end if;
  -- Mesma frase e mesmo codigo que rename_team levanta em 0011:240 e que revoke_team_invite
  -- levanta em 0011:421 (P0001, nao 42501: o 42501 da casa e o da sessao ausente, acima). A
  -- frase ja e conhecida das duas bordas do cliente -- src/services/teamService.ts:12 e a lista
  -- PASSTHROUGH_MARKERS de src/lib/db.ts:20 -- entao reutiliza-la e o que impede a saida sem
  -- equipe de cair no tradutor genérico ('Não foi possível concluir a operação.').
  if v_team is null then
    raise exception 'Nenhuma equipe ativa para esta conta.' using errcode = 'P0001';
  end if;
  -- Lock por usuario, no MESMO desenho das RPCs da 0011: uma chave propria por operacao --
  -- ':create_team' em create_own_team (0011:215-217) e ':accept' em accept_team_invite
  -- (0011:494-497). Ela serializa leave_team contra leave_team da mesma conta, e nada alem disso:
  -- namespaces diferentes nao se esperam, entao a corrida contra um create/accept concorrente da
  -- mesma pessoa e resolvida pelo indice unico total team_members_one_team_idx (0011:62), que nao
  -- deixa a conta ter duas linhas, e nao por esta trava. Coberto por teste apenas no t6 do harness
  -- (sair duas vezes), o unico cenario alcancavel por uma sessao unica -- ver o item 10 do
  -- cabecalho de etapa3_leave_team.sql.
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_user::text || ':leave_team', 0)
  );
  -- E-mail proprio vem de auth.users, como em 0011:460 e 0011:514, com a MESMA normalizacao de
  -- create_team_invite (0011:342: pg_catalog.lower(pg_catalog.btrim(coalesce(p_email, '')))),
  -- que e o valor gravado em team_invites.email (0011:67). Numa migration com
  -- `set search_path = ''` nada de trim()/lower() cru: tudo qualificado em pg_catalog.
  select pg_catalog.lower(pg_catalog.btrim(u.email)) into v_email
    from auth.users as u where u.id = v_user;
  -- Morrem com quem sai os convites `pending` desta equipe nos dois papeis da pessoa: autora
  -- (`invited_by = v_user`) ou destinataria do convite. O ramo de autoria e o que fecha a porta
  -- que a saida abre -- accept_team_invite (0011:477-529) confere token, status, expiracao, e-mail
  -- e a filiacao de quem aceita (0011:518-520), mas nunca reconfere se `invited_by` ainda e
  -- membro da equipe. Sem revogar, o ultimo membro que sai deixaria na equipe vazia (que a
  -- decisao 4 do cabecalho mantem viva de proposito) um convite vivo cuja aceitacao poria um
  -- estranho dentro da equipe dona das linhas dele. O ramo de destinatario existe porque
  -- `invited_by = v_user` nao o cobre: um colega pode ter convidado o e-mail da pessoa que sai, e
  -- sem isto a linha pendente sobreviveria apontando para um e-mail que nao e mais da equipe e o
  -- reenvio depois de sair cairia em 'Já existe um convite pendente para esse e-mail.'
  -- (0011:371). 'accepted' nao e tocado de proposito -- preserva accepted_user_id/accepted_at, a
  -- unica memoria de quem entrou por convite (check de status em 0011:70).
  update public.team_invites
     set status = 'revoked'
   where team_id = v_team
     and status = 'pending'
     and (invited_by = v_user
          or (v_email is not null and pg_catalog.lower(email) = v_email));
  -- A linha da pessoa, e so ela: predicate por user_id, nunca por team_id. Quem fica (inclusive
  -- o fundador que sai depois) nao e tocado. Consequencia aceita, ruling 5 da Task 16: as linhas
  -- que a pessoa criou permanecem com team_id da equipe e owner_id dela -- o ex-membro perde a
  -- leitura delas (as policies de negocio da 0011:1089-1097 sao por is_team_member(team_id), sem
  -- clausula de autoria) e quem fica continua editando-as. Nao ha delete em cascade aqui:
  -- team_members.user_id referencia auth.users com `on delete cascade` (0011:53), mas este
  -- caminho apaga a linha de membership, nao a conta.
  delete from public.team_members where user_id = v_user;
end;
$$;

-- ACL no padrao da casa (mesmo par de revoke/grant de team_author_label em 0011:5358-5359).
-- A 0011 nao usa `comment on` (grep: 0 ocorrencias) nem `notify pgrst, 'reload schema';`
-- (grep: 0 ocorrencias) -- esta migration mantem o par com a anterior e nao introduz nenhum dos
-- dois.
revoke all on function public.leave_team() from public, anon;
grant execute on function public.leave_team() to authenticated;

commit;
