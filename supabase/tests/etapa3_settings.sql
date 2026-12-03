-- supabase/tests/etapa3_settings.sql
-- Testes do WP Configurações e Backup, Tasks 3 e 4 (preferences persistidas + RPC
-- de salvamento + categorias de receita e categoria textual de tarefa). Executar no
-- SQL Editor do projeto alvo, DEPOIS de aplicar
-- supabase/migrations/0013_etapa3_settings.sql. Encerra com rollback: nada persiste.
--
-- ===========================================================================
-- ESTADO DESTE ARQUIVO: verde em 03/12/2026 num PostgreSQL 16 LOCAL, com um
-- substituto mínimo do schema `auth` e dos papéis do Supabase, depois de aplicar
-- 0001..0013. AINDA NAO EXECUTADO no projeto Supabase real. O gate remoto segue
-- sendo: sondagens G1/G2/G3 do cabeçalho da 0013, aplicar a 0013, rodar este
-- arquivo sem `ERROR`.
--
-- RED por construção: com a 0013 ausente, o primeiro
-- `public.default_user_preferences()` aborta em `function does not exist` (42883)
-- e a transação cai em 25P02. Isso é esperado e não é falha de isolamento.
--
-- Pré-condição: 0013 aplicada (funções + coluna `preferences` + as três CHECKs +
-- os grants + as seções 8 e 9: `revenue_categories`, os dois RPCs de categoria,
-- `financial_payments.revenue_category_id`, `project_tasks.category` e
-- `record_payment_with_revenue_category`). `user_settings` é tabela viva desde
-- 0002_etapa2.sql:247, então todo
-- `exists`/contagem abaixo é escopado por owner_id -- pelo mesmo motivo registrado
-- em etapa3_leave_team.sql:13-17 (papel com privilégio de dono não passa pelo RLS
-- e o banco já tem linhas reais; contar a tabela inteira daria falso positivo).
--
-- Escopo: `user_settings` continua escopada por `owner_id = auth.uid()`
-- (0002_etapa2.sql:258-261), NÃO por team_id: é preferência pessoal, e o próprio
-- plano o diz (docs/superpowers/plans/2026-11-26-etapa3-configuracoes-backup.md:28).
-- Por isso t1..t11 funcionam sem equipe nenhuma e não tocam em `team_members`.
--
-- A partir de t12 a bateria muda de lado: `revenue_categories`, `clients`,
-- `contracts`, `projects`, `project_tasks` e `financial_payments` são tabelas de
-- negócio pós-0011, e sem equipe ativa todo RPC delas levanta
-- 42501 'Equipe não ativa: crie sua equipe ou aceite um convite.' (0011:1147 via
-- public.current_user_team_id(), que NÃO cria equipe). O bloco de fixture abaixo
-- cria exatamente uma equipe por dono, no idioma de etapa3_teams.sql:195-198, e
-- cada asserção de isolamento de t12..t17 é medida por `team_id`, não por dono.
--
-- O que cada caso trava:
--   t1  `default_user_preferences()` passa no validador E no wrapper sem raise,
--       inclusive com `referenceValueCents: null`; `null` cai nas duas portas; e o
--       `company.niches` do default é exatamente a lista canônica de 19
--       (src/types/lead.ts:22). O subconjunto de 12 que o plano trazia -- que
--       passaria no t1 original e faria toda gravacao real morrer na CHECK --
--       morre aqui.
--   t2  Fronteira de texto nos quatro caminhos medidos (company.name 120,
--       company.commercialNotes 2000, company.services/0/label 60,
--       projects.checklistTemplates/0/name 80): 60 pontos de código visíveis
--       cercados de whitespace Unicode passam; o limite exato passa; um acima
--       falha; `a`+U+0301 x60 é normalizado para NFC; emoji fora do BMP conta como
--       um ponto de código; e whitespace-only é recusado SÓ onde o TS recusa.
--   t3  Acordo TS->SQL na direção que quebra a página: whitespace-only em
--       `company.name` e `company.commercialNotes` é ACEITO (preferences.ts:91,94
--       usam allowEmpty=true) e persiste verbatim (preferences.ts:178 devolve
--       structuredClone, que não reescreve nada). O `full_name` do PERFIL continua
--       aparado: outro campo, outra regra.
--   t4  Dinheiro: `-1`, `1.5` e `100000000000000` CENTAVOS recusados,
--       MAX_MONEY_CENTS aceito; `1.001` (três casas), `"1.001"` (texto) e
--       1000000000000.00 REAIS recusados. No SQL o hazard do milhar brasileiro de
--       parseMoneyInput (src/lib/money.ts:17-19) não existe -- a regex de duas
--       casas é a contraparte da guarda de ida e volta do TS (preferences.ts:195-199).
--   t5  Colisão de categorias depois do aparamento + case folding ASCII, e
--       categoria composta só de whitespace.
--   t6  `save_configuration` grava as três colunas em uma chamada, aparando o
--       nome e convertendo cada preço em centavos POR SERVIÇO (1200.50 -> 120050,
--       750 -> 75000, null -> json null, 0 -> 0), devolvendo o owner_id da sessão.
--   t7  Template com 4001 caracteres -> 22023 (invalid_parameter_value), não a
--       frase do Postgres para a CHECK de 4000.
--   t8  `version: 2` -> 22023.
--   t9  `whatsapp_template` que não é string -> 22023; sem a guarda de tipo da
--       0013 o null cairia em 23502 (not-null) com a mensagem do banco.
--   t10 RLS cruzada: owner B não lê a linha do owner A, salva a própria, e continua
--       sem ver a do A depois.
--   t11 `revoke insert, update, delete on public.user_settings` tem efeito: a
--       escrita direta do papel authenticated morre em 42501, que é o que aposenta
--       o `client.from('user_settings').upsert(...)` que a settingsService fazia.
--       A leitura direta continua, porque getSettings() depende dela.
--
-- Casos da Task 4 (mesmo bloco `do $$`, acrescentados depois de t11):
--   t12 `create_revenue_category`: nome de 61 pontos de código ACEITO (sem teto --
--       Tasks 9/10 tratam 61 como válido, plano:5726/5756/6810, e um cap de 60
--       romperia o pacote de backup), whitespace-only e null morrem em 22023 com a
--       frase do produto, o insert sai na `team_id`/`owner_id` da sessão, e a
--       duplicidade sobe `unique_violation` (divergência deliberada de
--       `create_expense_category`, que devolve a linha existente) -- inclusive para
--       `'  CONSULTORIA '` depois de `'Consultoria'`, porque o índice único é
--       `(team_id, lower(btrim(name)))`. Antes dos dados, t12 assina a estrutura da
--       seção 8: as três constraints novas, a matriz de grants e o trigger
--       `revenue_categories_set_updated_at` (row-level, before update) -- sem ele
--       `archive_revenue_category` deixa o `updated_at` de criação, e isso não é
--       detectável por comportamento dentro de uma única transação (`now()` é o
--       timestamp da transação), por isso a asserção é de catálogo.
--   t13 Isolamento por equipe, não por dono: a equipe B não enxerga nem arquiva a
--       categoria de A (P0002 com a frase do produto), o mesmo nome é aceito nas
--       duas equipes, `archive_revenue_category` grava `archived_at` na própria, e
--       a escrita direta do papel authenticated morre em 42501 porque a tabela é
--       select-only -- a gravação existe só dentro das duas RPCs definer. O nome de
--       uma categoria arquivada continua queimado na equipe (índice único não parcial,
--       espelhando `expense_categories_team_name_key`), e reusá-lo morre em 23505 com
--       a frase do produto -- não com o texto cru do Postgres.
--   t14 `record_payment_with_revenue_category` recusa categoria de outra equipe,
--       categoria arquivada (23514) e texto que não é uuid (22023) sempre com
--       `'Categoria de receita inválida ou inativa.'`. Depois dos três rejects, uma
--       asserção de ausência de linha confere que nenhuma recusa deixou pagamento
--       visível -- mas ela prova que o erro **propagou** (não foi engolido) e que o
--       savepoint do sub-bloco `begin ... exception` desfez o insert, NÃO uma
--       qualidade do wrapper: PL/pgSQL desfaz o sub-bloco que levanta exceção
--       independentemente do que a função faça. A atomicidade da chamada real vem do
--       rollback de statement do PostgREST e só o gate remoto manual a exercita.
--   t14b Estorno (`type` = `refund`) com categoria morre em 22023 com
--       `'Categoria de receita só vale para recebimento.'`: a tabela agrega receita
--       por `type` (0011:2384), então um refund carimbado contaria como receita de
--       uma categoria que ele não é. O recibo original é estornado de verdade até o
--       gate, e a asserção de ausência tem o mesmo alcance (e a mesma limitação) de
--       t14.
--   t15 Replay do mesmo `idempotency_key` depois de arquivar a categoria devolve a
--       linha existente (`already_existed` true, mesmo `id`, mesmo
--       `revenue_category_id`) em vez de um 23514 novo -- é a saída antecipada do
--       wrapper, que preserva a idempotência canônica da 0011.
--   t16 O caminho legado continua intacto: `record_payment` sem a chave grava
--       `revenue_category_id` null, e com a chave presente a ignora (a RPC não tem
--       gate de conjunto de chaves). É o que torna a camada aditiva e o que
--       `contractService.test.ts` exige: a chave só entra no payload quando há
--       categoria.
--   t17 `project_tasks.category`: texto livre de 1..40 pontos de código, não FK --
--       41 chars e vazio/whitespace-only morrem em `check_violation`, 40 passa, e o
--       insert direto continua viável para o papel authenticated (o trigger
--       `lock_project_task_mutations` da 0008:704 é advisory e retorna null).
--
-- As variáveis v_client_id / v_contract_id / v_project_id / v_category_id /
-- v_foreign_category_id / v_payment_id / v_state, reservadas pela Task 3, são
-- consumidas aqui; t12..t17 acrescentam v_team_a / v_team_b (os uuids do fixture),
-- v_consultoria_id e v_arquivo_id.
-- ===========================================================================
begin;

-- ---------------------------------------------------------------------------
-- Fixture: dois donos (mesma forma de etapa3_clients.sql:30) + UMA equipe por
-- dono (mesma forma de etapa3_teams.sql:195-198). A equipe é obrigatória a partir
-- de t12: `revenue_categories` e as tabelas que t14..t17 precisam criar são de
-- negócio pós-0011 e todo RPC delas levanta 42501 'Equipe não ativa' sem uma
-- sessão com equipe. t1..t11 não leem nada disso -- `user_settings` é escopada por
-- dono -- então o acréscimo não muda nenhuma asserção da Task 3.
-- As duas equipes usam uuids fixos para o isolamento ser medido por comparação
-- direta, não por subconsulta.
-- ---------------------------------------------------------------------------
do $$
begin
  insert into auth.users (id, email) values
    ('00000000-0000-4000-8000-000000000001', 'etapa3-settings-owner@example.test'),
    ('00000000-0000-4000-8000-000000000002', 'etapa3-settings-other@example.test');

  insert into public.teams (id, name, founder_user_id) values
    ('d0000000-0000-4000-8000-000000000001', 'Equipe Settings A',
     '00000000-0000-4000-8000-000000000001'),
    ('d0000000-0000-4000-8000-000000000002', 'Equipe Settings B',
     '00000000-0000-4000-8000-000000000002');

  insert into public.team_members (team_id, user_id, role) values
    ('d0000000-0000-4000-8000-000000000001',
     '00000000-0000-4000-8000-000000000001', 'admin'),
    ('d0000000-0000-4000-8000-000000000002',
     '00000000-0000-4000-8000-000000000002', 'admin');
end
$$;

set local role authenticated;

do $$
declare
  v_owner uuid := '00000000-0000-4000-8000-000000000001';
  v_other uuid := '00000000-0000-4000-8000-000000000002';
  v_team_a uuid := 'd0000000-0000-4000-8000-000000000001';
  v_team_b uuid := 'd0000000-0000-4000-8000-000000000002';
  v_default jsonb;
  v_prefs jsonb;
  v_payload jsonb;
  v_result jsonb;
  v_name text;
  v_client_id uuid;
  v_contract_id uuid;
  v_project_id uuid;
  v_category_id uuid;
  v_consultoria_id uuid;
  v_arquivo_id uuid;
  v_foreign_category_id uuid;
  v_foreign_other_id uuid;
  v_payment_id uuid;
  v_state text;
  v_text text;
  v_path text[];
  v_max integer;
begin
  perform set_config('request.jwt.claim.sub', v_owner::text, true);

  -- -------------------------------------------------------------------------
  -- t1: default canonico, nas duas portas, com a lista canônica de nichos
  -- inteira. DEFAULT_PREFERENCES.company.niches e [...NICHES]
  -- (src/types/settings.ts:60), entao 19 e o unico tamanho que a UI manda.
  -- -------------------------------------------------------------------------
  v_default := public.default_user_preferences();
  if not public.validate_user_preferences(v_default)
    or not public.backup_preferences_valid(v_default) then
    raise exception 'Default de preferences inválido, inclusive para referenceValueCents null.';
  end if;
  if public.validate_user_preferences(null) or public.backup_preferences_valid(null) then
    raise exception 'Preferences null passou nas duas portas.';
  end if;
  if (v_default -> 'company' -> 'niches') <> to_jsonb(public.preferences_canonical_niches()) then
    raise exception 'O default nao espelha a lista canônica de nichos (src/types/lead.ts:22).';
  end if;
  if jsonb_array_length(v_default -> 'company' -> 'niches') <> 19 then
    raise exception 'Lista canônica de nichos com % itens em vez de 19.',
      jsonb_array_length(v_default -> 'company' -> 'niches');
  end if;
  -- Contrafactual do defeito: a lista de 12 que o plano carregava. Um literal
  -- unico, sem || -- `text || jsonb` resolve para anynonarray e devolve text, que
  -- jsonb_set recusaria.
  v_payload := jsonb_set(v_default, '{company,niches}',
    '["barbearia","manicure","nail_designer","salao_beleza","restaurante","pizzaria","hamburgueria","lanchonete","cafeteria","clinica_estetica","comercio","outros"]'::jsonb,
    true);
  if public.validate_user_preferences(v_payload) then
    raise exception 'Preferences aceitou o subconjunto de 12 nichos do plano.';
  end if;
  if v_default -> 'company' -> 'services' -> 0 -> 'referenceValueCents' <> 'null'::jsonb then
    raise exception 'Default de referenceValueCents nao e JSON null.';
  end if;

  -- -------------------------------------------------------------------------
  -- t2: fronteira de texto nos quatro caminhos que o contrato mede.
  -- -------------------------------------------------------------------------
  for v_path, v_max in select * from (values
    (array['company','name']::text[], 120),
    (array['company','commercialNotes']::text[], 2000),
    (array['company','services','0','label']::text[], 60),
    (array['projects','checklistTemplates','0','name']::text[], 80)
  ) as fixture(path, max_length) loop
    v_text := pg_catalog.chr(9) || pg_catalog.chr(10) || pg_catalog.chr(11) || pg_catalog.chr(12)
      || pg_catalog.chr(13) || ' ' || pg_catalog.chr(160) || pg_catalog.chr(5760)
      || pg_catalog.chr(8192) || pg_catalog.chr(8193) || pg_catalog.chr(8194) || pg_catalog.chr(8195)
      || pg_catalog.chr(8196) || pg_catalog.chr(8197) || pg_catalog.chr(8198) || pg_catalog.chr(8199)
      || pg_catalog.chr(8200) || pg_catalog.chr(8201) || pg_catalog.chr(8202) || pg_catalog.chr(8232)
      || pg_catalog.chr(8233) || pg_catalog.chr(8239) || pg_catalog.chr(8287) || pg_catalog.chr(12288)
      || pg_catalog.chr(65279);
    v_payload := jsonb_set(v_default, v_path, to_jsonb(v_text || repeat('a', 60) || v_text), true);
    if not public.validate_user_preferences(v_payload) then
      raise exception 'Preferences rejeitou 60 pontos de código visíveis com whitespace Unicode: %.', v_path;
    end if;
    v_payload := jsonb_set(v_default, v_path, to_jsonb(repeat('a', v_max)), true);
    if not public.validate_user_preferences(v_payload) then
      raise exception 'Preferences rejeitou o limite exato no caminho %.', v_path;
    end if;
    v_payload := jsonb_set(v_default, v_path, to_jsonb(repeat('a', v_max + 1)), true);
    if public.validate_user_preferences(v_payload) then
      raise exception 'Preferences aceitou acima do limite no caminho %.', v_path;
    end if;
    v_payload := jsonb_set(v_default, v_path, to_jsonb(v_text || repeat('a' || pg_catalog.chr(769), 60) || v_text), true);
    if not public.validate_user_preferences(v_payload) then
      raise exception 'Preferences não normalizou o caminho % para NFC.', v_path;
    end if;
    v_payload := jsonb_set(v_default, v_path, to_jsonb(repeat('😀', v_max)), true);
    if not public.validate_user_preferences(v_payload) then
      raise exception 'Preferences rejeitou o limite exato em emojis fora do BMP no caminho %.', v_path;
    end if;
    v_payload := jsonb_set(v_default, v_path, to_jsonb(repeat('😀', v_max + 1)), true);
    if public.validate_user_preferences(v_payload) then
      raise exception 'Preferences aceitou acima do limite em emojis fora do BMP no caminho %.', v_path;
    end if;
    -- O aparamento so e cobrado onde o TS cobra: label (60) e checklist name (80)
    -- vao com allowEmpty=false; name (120) e commercialNotes (2000) vao com
    -- allowEmpty=true e o whitespace-only deles tem de passar (t3).
    v_payload := jsonb_set(v_default, v_path, to_jsonb(v_text), true);
    if v_max in (60, 80) then
      if public.validate_user_preferences(v_payload) then
        raise exception 'Preferences aceitou whitespace-only onde vazio não é permitido: %.', v_path;
      end if;
    else
      if not public.validate_user_preferences(v_payload) then
        raise exception 'Preferences recusou whitespace-only onde validatePreferences aceita: %.', v_path;
      end if;
    end if;
  end loop;

  -- -------------------------------------------------------------------------
  -- t3: a direcao do acordo que quebraria a pagina de Configuracoes. Se a CHECK
  -- tivesse `btrim(x) <> ''` no nome da empresa, getSettings() passaria a lancar
  -- 'Preferências salvas são inválidas. Atualize as migrations.' para todo usuario
  -- que salvou o nome em branco -- e e isso que a UI faz por default.
  -- -------------------------------------------------------------------------
  v_prefs := jsonb_set(
    jsonb_set(v_default, '{company,name}', to_jsonb(pg_catalog.chr(160) || pg_catalog.chr(32)), true),
    '{company,commercialNotes}', to_jsonb(pg_catalog.chr(8195)), true);
  if not public.validate_user_preferences(v_prefs) then
    raise exception 'Preferences recusou o whitespace-only que validatePreferences aceita.';
  end if;
  v_payload := jsonb_build_object(
    'service_prices', jsonb_build_object('site', 0, 'landing', 0, 'cardapio', 0, 'catalogo', 0, 'outros', 0),
    'whatsapp_template', '',
    'preferences', v_prefs
  );
  v_result := public.save_configuration('  Beatriz  ', v_payload);
  -- Verbatim: nem aparamento, nem NFC reescrito na saida -- mesmo comportamento do
  -- structuredClone do lado TS.
  if (v_result -> 'preferences' -> 'company' ->> 'name') <> (pg_catalog.chr(160) || pg_catalog.chr(32)) then
    raise exception 'Whitespace-only de company.name foi reescrito ao persistir; o TS guarda verbatim.';
  end if;
  if (v_result -> 'preferences' -> 'company' -> 'commercialNotes') <> to_jsonb(pg_catalog.chr(8195)) then
    raise exception 'Whitespace-only de commercialNotes foi reescrito ao persistir.';
  end if;
  -- ... e o nome de PERFIL continua aparado pela RPC (regra outra, com outra frase).
  select full_name into v_name from public.profiles where id = v_owner;
  if v_name <> 'Beatriz' then raise exception 'Nome de perfil não foi aparado/persistido.'; end if;

  -- -------------------------------------------------------------------------
  -- t5: colisoes depois de aparamento + case folding ASCII.
  -- -------------------------------------------------------------------------
  v_payload := jsonb_set(v_default, '{projects,taskCategories}', '["Ana"," ANA "]'::jsonb, true);
  if public.validate_user_preferences(v_payload) then
    raise exception 'Preferences aceitou duplicidade Ana / ANA após aparamento e case folding ASCII.';
  end if;
  v_payload := jsonb_set(v_default, '{projects,taskCategories}',
    jsonb_build_array(pg_catalog.chr(8194) || pg_catalog.chr(12288)), true);
  if public.validate_user_preferences(v_payload) then
    raise exception 'Preferences aceitou categoria de tarefa composta somente de whitespace.';
  end if;

  -- -------------------------------------------------------------------------
  -- t4: dinheiro nas duas unidades. referenceValueCents e CENTAVO (teto
  -- MAX_MONEY_CENTS); service_prices e REAL (teto 999999999999.99 = o mesmo teto
  -- dividido por 100). As duas guardas da 0013 sao o mesmo numero escrito em
  -- unidades diferentes -- nao ha dois tetos.
  -- -------------------------------------------------------------------------
  for v_text in select unnest(array['-1', '1.5', '100000000000000']) loop
    v_payload := jsonb_set(v_default, '{company,services,0,referenceValueCents}', to_jsonb(v_text::numeric), true);
    if public.validate_user_preferences(v_payload) then
      raise exception 'Preferences aceitou referenceValueCents inválido: %.', v_text;
    end if;
  end loop;
  v_prefs := jsonb_set(v_default, '{company,services,0,referenceValueCents}',
    to_jsonb(99999999999999::numeric), true);
  if not public.validate_user_preferences(v_prefs) then
    raise exception 'Preferences recusou MAX_MONEY_CENTS como valor de referência.';
  end if;
  v_payload := jsonb_build_object(
    'service_prices', jsonb_build_object('site', 1200.50, 'landing', 750, 'cardapio', null, 'catalogo', 0, 'outros', 0),
    'whatsapp_template', 'Olá!',
    'preferences', v_default
  );
  begin
    perform public.save_user_settings(jsonb_set(v_payload, '{preferences,company,services,0,referenceValueCents}',
      to_jsonb(100000000000000::numeric), true));
    raise exception 'referenceValueCents acima de MAX_MONEY_CENTS foi aceito.';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform public.save_user_settings(jsonb_set(v_payload, '{service_prices,site}', to_jsonb(1.001::numeric), true));
    raise exception 'Preço com três casas decimais foi aceito.';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform public.save_user_settings(jsonb_set(v_payload, '{service_prices,site}', to_jsonb('1.001'::text), true));
    raise exception 'Preço enviado como texto foi aceito.';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform public.save_user_settings(jsonb_set(v_payload, '{service_prices,site}',
      to_jsonb(1000000000000.00::numeric), true));
    raise exception 'Preço acima do teto de 12 digitos foi aceito.';
  exception when invalid_parameter_value then null;
  end;
  -- 1200.50 e 750 viram centavos exatos: a virgula decimal do `service_prices`
  -- legado e preservada sem o parse regional do cliente (t6 mede a saida).

  -- -------------------------------------------------------------------------
  -- t6: uma chamada, tres colunas, conversao por servico.
  -- -------------------------------------------------------------------------
  v_result := public.save_configuration('  Ana Lima  ', v_payload);
  if (v_result ->> 'owner_id') <> v_owner::text then raise exception 'Dono incorreto.'; end if;
  if (v_result ->> 'whatsapp_template') <> 'Olá!' then raise exception 'Template não persistido.'; end if;
  if v_result -> 'preferences' -> 'company' -> 'services' -> 0 ->> 'referenceValueCents' <> '120050'
    or v_result -> 'preferences' -> 'company' -> 'services' -> 1 ->> 'referenceValueCents' <> '75000'
    or v_result -> 'preferences' -> 'company' -> 'services' -> 2 -> 'referenceValueCents' <> 'null'::jsonb
    or v_result -> 'preferences' -> 'company' -> 'services' -> 3 ->> 'referenceValueCents' <> '0' then
    raise exception 'Conversão de reais para centavos não preservou cada serviço.';
  end if;
  select full_name into v_name from public.profiles where id = v_owner;
  if v_name <> 'Ana Lima' then raise exception 'Nome não foi aparado/persistido.'; end if;

  -- -------------------------------------------------------------------------
  -- t7, t8: os dois 22023 que o plano nomeia.
  -- -------------------------------------------------------------------------
  begin
    perform public.save_user_settings(v_payload || jsonb_build_object('whatsapp_template', repeat('x', 4001)));
    raise exception 'Template acima do limite foi aceito.';
  exception when invalid_parameter_value then null;
  end;

  begin
    perform public.save_user_settings(v_payload || jsonb_build_object(
      'preferences', v_default || jsonb_build_object('version', 2)
    ));
    raise exception 'Versão inválida foi aceita.';
  exception when invalid_parameter_value then null;
  end;

  -- -------------------------------------------------------------------------
  -- t9: template que nao e string -> 22023 da RPC, nao 23502 do not-null.
  -- -------------------------------------------------------------------------
  begin
    perform public.save_user_settings(v_payload || jsonb_build_object('whatsapp_template', null));
    raise exception 'Template JSON null foi aceito.';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform public.save_user_settings(v_payload || jsonb_build_object('whatsapp_template', 42));
    raise exception 'Template numérico foi aceito.';
  exception when invalid_parameter_value then null;
  end;

  -- -------------------------------------------------------------------------
  -- t10: RLS cruzada entre os dois donos.
  -- -------------------------------------------------------------------------
  perform set_config('request.jwt.claim.sub', v_other::text, true);
  if exists (select 1 from public.user_settings where owner_id = v_owner) then
    raise exception 'RLS vazou settings de outro dono.';
  end if;
  v_result := public.save_configuration('Outro', v_payload);
  if (v_result ->> 'owner_id') <> v_other::text
    or not exists (select 1 from public.user_settings where owner_id = v_other) then
    raise exception 'Owner B não salvou as próprias settings.';
  end if;
  if exists (select 1 from public.user_settings where owner_id = v_owner) then
    raise exception 'RLS vazou settings do owner A após salvamento do owner B.';
  end if;
  if (v_result ->> 'whatsapp_template') <> 'Olá!' then
    raise exception 'Owner B não gravou o próprio template (colisão com a linha de A).';
  end if;

  -- -------------------------------------------------------------------------
  -- t11: a escrita direta morreu junto com o upsert de cliente; a leitura ficou.
  -- -------------------------------------------------------------------------
  perform set_config('request.jwt.claim.sub', v_owner::text, true);
  begin
    insert into public.user_settings (owner_id, service_prices, whatsapp_template)
    values (v_owner, '{"site":0,"landing":0,"cardapio":0,"catalogo":0,"outros":0}', 'x');
    raise exception 'Insert direto em user_settings foi aceito.';
  exception when insufficient_privilege then null;
  end;
  begin
    update public.user_settings set whatsapp_template = 'y' where owner_id = v_owner;
    raise exception 'Update direto em user_settings foi aceito.';
  exception when insufficient_privilege then null;
  end;
  begin
    delete from public.user_settings where owner_id = v_owner;
    raise exception 'Delete direto em user_settings foi aceito.';
  exception when insufficient_privilege then null;
  end;
  if not exists (select 1 from public.user_settings where owner_id = v_owner) then
    raise exception 'Owner A não lê a própria linha depois das revogações.';
  end if;
  -- A leitura do proprio dono continua mostrando o template salvo pela RPC, nao o
  -- 'y' do update recusado.
  if (select whatsapp_template from public.user_settings where owner_id = v_owner) <> 'Olá!' then
    raise exception 'Update direto alterou a linha apesar do revoke.';
  end if;

  -- =========================================================================
  -- Task 4: categorias de receita (t12..t16) e categoria textual de tarefa (t17).
  -- =========================================================================

  -- -------------------------------------------------------------------------
  -- t12: contratos estruturais da seção 8 + comportamento de
  --      create_revenue_category. Os checks estruturais vêm antes porque sem a
  --      0013 aplicada a mensagem seria um 42883 confuso lá embaixo.
  -- -------------------------------------------------------------------------
  if (select count(*) from pg_catalog.pg_constraint
        where conrelid = 'public.revenue_categories'::regclass
          and conname = 'revenue_categories_team_id_id_key') <> 1
    or (select count(*) from pg_catalog.pg_constraint
          where conrelid = 'public.financial_payments'::regclass
            and conname = 'financial_payments_team_revenue_category_fk') <> 1
    or (select count(*) from pg_catalog.pg_constraint
          where conrelid = 'public.project_tasks'::regclass
            and conname = 'project_tasks_category_check') <> 1 then
    raise exception 'Seção 8 da 0013 ausente: falta a FK composta de categoria de receita ou o CHECK de project_tasks.category.';
  end if;
  if not has_table_privilege('authenticated', 'public.revenue_categories', 'SELECT')
    or has_table_privilege('authenticated', 'public.revenue_categories', 'INSERT')
    or has_table_privilege('authenticated', 'public.revenue_categories', 'UPDATE')
    or has_table_privilege('authenticated', 'public.revenue_categories', 'DELETE') then
    raise exception 'revenue_categories não é select-only para o papel authenticated.';
  end if;
  if not has_function_privilege('authenticated', 'public.create_revenue_category(text)', 'EXECUTE')
    or not has_function_privilege('authenticated', 'public.archive_revenue_category(uuid)', 'EXECUTE')
    or not has_function_privilege('authenticated', 'public.record_payment_with_revenue_category(jsonb)', 'EXECUTE')
    or has_function_privilege('anon', 'public.create_revenue_category(text)', 'EXECUTE')
    or has_function_privilege('anon', 'public.record_payment_with_revenue_category(jsonb)', 'EXECUTE') then
    raise exception 'Grants de EXECUTE das RPCs novas fora da matriz (revoke all + grant authenticated).';
  end if;

  -- O trigger de `updated_at` é contrato da seção 8, não detalhe de implementação:
  -- `stamp_team_columns()` carimba `updated_by` mas nunca `updated_at` (0011:1147-1161) e
  -- `archive_revenue_category` só escreve `archived_at`, então sem ele a linha arquivada
  -- continua com o `updated_at` de criação -- que é o carimbo a UI de autoria e o backup
  -- das Tasks 9/10 apresentam como última modificação. Não dá para assinar isso por
  -- comportamento dentro deste bloco: `now()` é o timestamp da transação, então o
  -- `updated_at` gravado pelo trigger seria idêntico ao de criação. A asserção é
  -- estrutural. Bits de `pg_trigger.tgtype` (trigger.h): 1 = row, 2 = before, 16 = update;
  -- `tgconstraint = 0` exclui trigger de constraint e `tgenabled = 'O'` exclui desabilitado.
  if (select count(*) from pg_catalog.pg_trigger
        where tgrelid = 'public.revenue_categories'::regclass
          and tgname = 'revenue_categories_set_updated_at'
          and tgconstraint = 0
          and (tgtype & 1) = 1
          and (tgtype & 2) <> 0
          and (tgtype & 16) <> 0
          and tgenabled = 'O') <> 1 then
    raise exception 'revenue_categories sem o trigger row-level "before update" revenue_categories_set_updated_at: arquivar categoria deixaria updated_at de criação.';
  end if;

  v_result := public.create_revenue_category(pg_catalog.repeat('x', 61));
  if pg_catalog.char_length(v_result ->> 'name') <> 61 then
    raise exception 'Nome de 61 pontos de código foi recusado ou truncado (Tasks 9/10 tratam 61 como válido).';
  end if;
  if (v_result ->> 'team_id') <> v_team_a::text or (v_result ->> 'owner_id') <> v_owner::text then
    raise exception 'Categoria saiu fora da equipe/dono da sessão (stamp_team_columns não rodou).';
  end if;
  v_category_id := (v_result ->> 'id')::uuid;
  begin
    perform public.create_revenue_category('   ');
    raise exception 'Categoria só de whitespace foi aceita.';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform public.create_revenue_category(null);
    raise exception 'Categoria null foi aceita.';
  exception when invalid_parameter_value then null;
  end;
  v_consultoria_id := (public.create_revenue_category('Consultoria') ->> 'id')::uuid;
  begin
    perform public.create_revenue_category('  CONSULTORIA ');
    raise exception 'Duplicidade de categoria foi aceita: a UI precisa distinguir "criei" de "já existia".';
  exception when unique_violation then null;
  end;

  -- -------------------------------------------------------------------------
  -- t13: isolamento por EQUIPE. A equipe B não vê nem arquiva a de A, o mesmo
  --      nome é legal nas duas, e a escrita direta morre no revoke.
  -- -------------------------------------------------------------------------
  perform set_config('request.jwt.claim.sub', v_other::text, true);
  if exists (select 1 from public.revenue_categories where team_id = v_team_a) then
    raise exception 'RLS vazou categorias de receita da equipe A para a equipe B.';
  end if;
  v_foreign_category_id := (public.create_revenue_category('Consultoria') ->> 'id')::uuid;
  if v_foreign_category_id = v_consultoria_id then
    raise exception 'Nome repetido colidiu entre equipes: o índice único não é (team_id, lower(btrim(name))).';
  end if;
  if (select team_id from public.revenue_categories where id = v_foreign_category_id) <> v_team_b then
    raise exception 'Categoria criada pela equipe B caiu em outra equipe.';
  end if;
  v_foreign_other_id := (public.create_revenue_category('Assinatura') ->> 'id')::uuid;
  v_result := public.archive_revenue_category(v_foreign_other_id);
  if (v_result ->> 'archived_at') is null then
    raise exception 'archive_revenue_category não marcou archived_at na própria equipe.';
  end if;
  v_text := v_result ->> 'archived_at';
  v_result := public.archive_revenue_category(v_foreign_other_id);
  if (v_result ->> 'archived_at') <> v_text then
    raise exception 'Rearquivar a categoria moveu archived_at (falta o coalesce).';
  end if;
  -- Nome arquivado continua ocupando a chave: o índice único não é parcial de
  -- propósito, espelhando expense_categories_team_name_key (0011:5322), porque a
  -- agregação "receita por categoria" precisa de um id por rótulo -- reusar o nome
  -- criaria duas linhas 'Assinatura' com históricos diferentes. O que este caso
  -- exige é a frase de produto: sem o handler de unique_violation na RPC, a UI
  -- mostraria o texto cru do Postgres (`duplicate key value violates unique
  -- constraint ...`), ilegível e fora do passthrough de src/lib/db.ts.
  begin
    perform public.create_revenue_category('Assinatura');
    raise exception 'Nome de categoria arquivada foi reusado: o índice único deveria cobrir linhas arquivadas.';
  exception when unique_violation then
    if sqlerrm not like 'Já existe uma categoria de receita %' then
      raise exception 'Duplicidade subiu com a mensagem crua do Postgres em vez da frase do produto: %', sqlerrm;
    end if;
  end;
  begin
    perform public.archive_revenue_category(v_consultoria_id);
    raise exception 'archive_revenue_category arquivou categoria de outra equipe.';
  exception when others then
    if sqlerrm = 'archive_revenue_category arquivou categoria de outra equipe.' then raise; end if;
    if sqlstate <> 'P0002' or sqlerrm not like 'Categoria de receita %' then raise; end if;
  end;
  begin
    insert into public.revenue_categories (owner_id, name) values (v_other, 'Direto');
    raise exception 'Insert direto em revenue_categories foi aceito.';
  exception when insufficient_privilege then null;
  end;
  begin
    update public.revenue_categories set name = 'Direto' where id = v_foreign_category_id;
    raise exception 'Update direto em revenue_categories foi aceito.';
  exception when insufficient_privilege then null;
  end;
  begin
    delete from public.revenue_categories where id = v_foreign_category_id;
    raise exception 'Delete direto em revenue_categories foi aceito.';
  exception when insufficient_privilege then null;
  end;
  if (select name from public.revenue_categories where id = v_foreign_category_id) <> 'Consultoria' then
    raise exception 'Escrita direta alterou a linha apesar dos revokes.';
  end if;

  perform set_config('request.jwt.claim.sub', v_owner::text, true);
  if (select count(*) from public.revenue_categories) <> 2 then
    raise exception 'A equipe A não vê exatamente as duas próprias categorias.';
  end if;

  -- -------------------------------------------------------------------------
  -- t14: record_payment_with_revenue_category recusa categoria de outra equipe
  --      (ativa), da própria equipe arquivada, e texto que não é uuid. As três
  --      recusas correm dentro de `begin ... exception`, então o `exists` abaixo
  --      confere que o erro propagou e que o savepoint do sub-bloco desfez o
  --      insert -- propriedade do PL/pgSQL, não do wrapper (ver cabeçalho t14).
  -- -------------------------------------------------------------------------
  -- O payload mínimo funciona porque `create_client` (0011:1497) NÃO gera parcelas: sem
  -- `contract_installments`, a regra "a soma das alocações deve bater" (0011:2669) é
  -- satisfeita por `'allocations': '[]'`. Quem acrescentar parcelas a esta fixture tem de
  -- passar a mandar alocações, ou t14..t16 quebram por motivo alheio ao que testam.
  v_result := public.create_client(jsonb_build_object(
    'creation_key', '00000000-0000-4000-8000-000000000300',
    'name', 'Cliente da categoria de receita',
    'service', 'Site',
    'total_value', '500.00',
    'contracted_at', current_date
  ));
  v_client_id := ((v_result ->> 'client')::jsonb ->> 'id')::uuid;
  v_contract_id := ((v_result ->> 'contract')::jsonb ->> 'id')::uuid;
  v_arquivo_id := (public.create_revenue_category('Avulso') ->> 'id')::uuid;
  perform public.archive_revenue_category(v_arquivo_id);

  begin
    perform public.record_payment_with_revenue_category(jsonb_build_object(
      'contract_id', v_contract_id,
      'idempotency_key', '00000000-0000-4000-8000-000000000301',
      'type', 'receipt', 'amount', '100.00', 'received_at', now(),
      'payment_method', 'pix', 'notes', 'Categoria de outra equipe',
      'related_payment_id', null, 'allocations', '[]'::jsonb,
      'revenue_category_id', v_foreign_category_id
    ));
    raise exception 'O wrapper aceitou categoria de outra equipe.';
  exception when others then
    if sqlerrm = 'O wrapper aceitou categoria de outra equipe.' then raise; end if;
    if sqlstate <> '23514' or sqlerrm not like 'Categoria de receita %' then raise; end if;
  end;
  begin
    perform public.record_payment_with_revenue_category(jsonb_build_object(
      'contract_id', v_contract_id,
      'idempotency_key', '00000000-0000-4000-8000-000000000302',
      'type', 'receipt', 'amount', '100.00', 'received_at', now(),
      'payment_method', 'pix', 'notes', 'Categoria arquivada',
      'related_payment_id', null, 'allocations', '[]'::jsonb,
      'revenue_category_id', v_arquivo_id
    ));
    raise exception 'O wrapper aceitou categoria arquivada da própria equipe.';
  exception when others then
    if sqlerrm = 'O wrapper aceitou categoria arquivada da própria equipe.' then raise; end if;
    if sqlstate <> '23514' or sqlerrm not like 'Categoria de receita %' then raise; end if;
  end;
  begin
    perform public.record_payment_with_revenue_category(jsonb_build_object(
      'contract_id', v_contract_id,
      'idempotency_key', '00000000-0000-4000-8000-000000000303',
      'type', 'receipt', 'amount', '100.00', 'received_at', now(),
      'payment_method', 'pix', 'notes', 'Categoria não-uuid',
      'related_payment_id', null, 'allocations', '[]'::jsonb,
      'revenue_category_id', 'nao-e-uuid'
    ));
    raise exception 'O wrapper aceitou categoria que não é uuid.';
  exception when others then
    if sqlerrm = 'O wrapper aceitou categoria que não é uuid.' then raise; end if;
    if sqlstate <> '22023' or sqlerrm not like 'Categoria de receita %' then raise; end if;
  end;
  if exists (select 1 from public.financial_payments
             where idempotency_key in (
               '00000000-0000-4000-8000-000000000301',
               '00000000-0000-4000-8000-000000000302',
               '00000000-0000-4000-8000-000000000303')) then
    raise exception 'Pagamento recusado ficou visível: o erro não propagou como deveria (o savepoint do sub-bloco teria desfeito o insert).';
  end if;

  v_result := public.record_payment_with_revenue_category(jsonb_build_object(
    'contract_id', v_contract_id,
    'idempotency_key', '00000000-0000-4000-8000-000000000304',
    'type', 'receipt', 'amount', '100.00', 'received_at', now(),
    'payment_method', 'pix', 'notes', 'Com categoria',
    'related_payment_id', null, 'allocations', '[]'::jsonb,
    'revenue_category_id', v_consultoria_id
  ));
  v_payment_id := (v_result ->> 'id')::uuid;
  if (v_result ->> 'already_existed') is distinct from 'false'
    or (v_result ->> 'revenue_category_id') is distinct from v_consultoria_id::text
    or jsonb_typeof(v_result -> 'allocations') is distinct from 'array' then
    raise exception 'O wrapper não devolveu o pagamento no formato de record_payment com a categoria.';
  end if;
  if (select revenue_category_id from public.financial_payments where id = v_payment_id)
       is distinct from v_consultoria_id then
    raise exception 'financial_payments.revenue_category_id não espelha o retorno do wrapper.';
  end if;

  -- -------------------------------------------------------------------------
  -- t14b: estorno com categoria é recusado pelo gate de tipo do wrapper. A tabela
  --      agrega receita como `case when type = 'receipt' then amount else -amount`
  --      (0011:2384), então um refund carimbado entraria no total com uma
  --      classificação que ele não é. O recibo 304 existe a esta altura e o estorno
  --      de 10,00 passa em todas as validações de record_payment (relatório
  --      existente, saldo suficiente, recebido líquido não negativo), então o erro
  --      vem do gate novo -- e a subtransação do begin/exception desfaz o insert que
  --      record_payment acabou de fazer.
  --
  --      A frase tem acento ('só'), e o SQL Editor já embaralhou UTF-8 de frase de
  --      RPC no gate do WP4; por isso o teste casa o prefixo ASCII com o sufixo
  --      ASCII 'recebimento', que só existe nesta frase -- 'Categoria de receita
  --      inválida ou inativa.' (o ramo de uuid/exists do wrapper) é o outro 22023 e
  --      não o contém.
  -- -------------------------------------------------------------------------
  begin
    perform public.record_payment_with_revenue_category(jsonb_build_object(
      'contract_id', v_contract_id,
      'idempotency_key', '00000000-0000-4000-8000-000000000307',
      'type', 'refund', 'amount', '10.00', 'received_at', now(),
      'payment_method', 'pix', 'notes', 'Estorno com categoria',
      'related_payment_id', v_payment_id, 'allocations', '[]'::jsonb,
      'revenue_category_id', v_consultoria_id
    ));
    raise exception 'O wrapper aceitou categoria de receita em estorno.';
  exception when others then
    if sqlerrm = 'O wrapper aceitou categoria de receita em estorno.' then raise; end if;
    if sqlstate <> '22023' or sqlerrm not like 'Categoria de receita %'
       or position('recebimento' in sqlerrm) = 0 then raise; end if;
  end;
  if exists (select 1 from public.financial_payments
             where idempotency_key = '00000000-0000-4000-8000-000000000307') then
    raise exception 'Estorno recusado ficou visível: o erro não propagou como deveria (o savepoint do sub-bloco teria desfeito o insert).';
  end if;

  -- -------------------------------------------------------------------------
  -- t15: replay do mesmo idempotency_key DEPOIS de arquivar a categoria tem de
  --      sair pela identidade canônica (already_existed true, mesma linha), e não
  --      por um 23514 novo -- é a saída antecipada do wrapper.
  -- -------------------------------------------------------------------------
  perform public.archive_revenue_category(v_consultoria_id);
  v_result := public.record_payment_with_revenue_category(jsonb_build_object(
    'contract_id', v_contract_id,
    'idempotency_key', '00000000-0000-4000-8000-000000000304',
    'type', 'receipt', 'amount', '999.00', 'received_at', now(),
    'payment_method', 'cartao', 'notes', 'Outro texto',
    'related_payment_id', null, 'allocations', '[]'::jsonb,
    'revenue_category_id', v_consultoria_id
  ));
  if (v_result ->> 'already_existed') is distinct from 'true'
    or (v_result ->> 'id') <> v_payment_id::text then
    raise exception 'Replay do mesmo idempotency_key não devolveu o pagamento existente.';
  end if;
  if (select revenue_category_id from public.financial_payments where id = v_payment_id)
       is distinct from v_consultoria_id then
    raise exception 'Replay revalidou a categoria e alterou o pagamento existente.';
  end if;

  -- -------------------------------------------------------------------------
  -- t16: o caminho legado continua intacto -- sem chave, null; com a chave
  --      presente, a RPC canônica IGNORA (não há gate de conjunto de chaves em
  --      record_payment, 0011:2552-2772). É isso que permite ao contractService
  --      manter o payload exato de antes quando não há categoria.
  -- -------------------------------------------------------------------------
  v_result := public.record_payment(jsonb_build_object(
    'contract_id', v_contract_id,
    'idempotency_key', '00000000-0000-4000-8000-000000000305',
    'type', 'receipt', 'amount', '100.00', 'received_at', now(),
    'payment_method', 'pix', 'notes', 'Legado sem categoria',
    'related_payment_id', null, 'allocations', '[]'::jsonb
  ));
  if exists (select 1 from public.financial_payments
             where idempotency_key = '00000000-0000-4000-8000-000000000305'
               and revenue_category_id is not null) then
    raise exception 'record_payment passou a escrever revenue_category_id por conta própria.';
  end if;
  v_result := public.record_payment(jsonb_build_object(
    'contract_id', v_contract_id,
    'idempotency_key', '00000000-0000-4000-8000-000000000306',
    'type', 'receipt', 'amount', '100.00', 'received_at', now(),
    'payment_method', 'pix', 'notes', 'Legado com chave extra',
    'related_payment_id', null, 'allocations', '[]'::jsonb,
    'revenue_category_id', v_category_id
  ));
  if exists (select 1 from public.financial_payments
             where idempotency_key = '00000000-0000-4000-8000-000000000306'
               and revenue_category_id is not null) then
    raise exception 'record_payment começou a consumir a chave extra: o payload legado passou a ter efeito.';
  end if;
  if (select count(*) from public.financial_payments where contract_id = v_contract_id) <> 3 then
    raise exception 'A contagem de pagamentos do contrato não bate (esperado: 304, 305 e 306).';
  end if;

  -- -------------------------------------------------------------------------
  -- t17: project_tasks.category -- texto livre de 1..40 pontos de código, o mesmo
  --      teto de projects.taskCategories nas preferências, e insert direto do
  --      papel authenticated continua viável (lock_project_task_mutations é
  --      advisory e retorna null, 0008:704-722).
  -- -------------------------------------------------------------------------
  v_result := public.create_project(jsonb_build_object(
    'client_id', v_client_id,
    'contract_id', v_contract_id,
    'name', 'Projeto da categoria de tarefa',
    'service', 'Site',
    'contracted_value', '200.00',
    'start_date', current_date,
    'due_date', current_date + 7,
    'priority', 'medium'
  ));
  v_project_id := (v_result ->> 'id')::uuid;
  insert into public.project_tasks (owner_id, project_id, title, category)
    values (v_owner, v_project_id, 'Tarefa com categoria', pg_catalog.repeat('y', 40));
  if (select category from public.project_tasks
        where project_id = v_project_id and title = 'Tarefa com categoria')
       is distinct from pg_catalog.repeat('y', 40) then
    raise exception 'Categoria de tarefa de 40 pontos de código não persistiu.';
  end if;
  begin
    insert into public.project_tasks (owner_id, project_id, title, category)
      values (v_owner, v_project_id, 'Tarefa longa', pg_catalog.repeat('y', 41));
    raise exception 'project_tasks.category aceitou 41 pontos de código.';
  exception when check_violation then null;
  end;
  begin
    insert into public.project_tasks (owner_id, project_id, title, category)
      values (v_owner, v_project_id, 'Tarefa em branco', '   ');
    raise exception 'project_tasks.category aceitou whitespace-only.';
  exception when check_violation then null;
  end;
  begin
    insert into public.project_tasks (owner_id, project_id, title, category)
      values (v_owner, v_project_id, 'Tarefa vazia', '');
    raise exception 'project_tasks.category aceitou string vazia.';
  exception when check_violation then null;
  end;
  insert into public.project_tasks (owner_id, project_id, title)
    values (v_owner, v_project_id, 'Tarefa sem categoria');
  if (select category from public.project_tasks
        where project_id = v_project_id and title = 'Tarefa sem categoria') is not null then
    raise exception 'Tarefa criada sem categoria não saiu null.';
  end if;
  if (select count(*) from public.project_tasks where project_id = v_project_id) <> 2 then
    raise exception 'Os inserts recusados deixaram linhas em project_tasks.';
  end if;
end
$$;

-- Task 5: prévia de recálculo (read-only, não exige a 0015).
do $$
declare
  v_owner uuid := '00000000-0000-4000-8000-000000000001';
  v_thresholds jsonb := public.default_user_preferences() -> 'commercial' -> 'scoringThresholds';
  v_result jsonb;
  v_bad jsonb;
begin
  perform set_config('request.jwt.claim.sub', v_owner::text, true);
  -- Garante equipe e settings próprios deste bloco, sem depender dos casos anteriores.
  if public.current_user_team_id() is null then perform public.create_own_team('Equipe do recálculo'); end if;
  perform public.save_user_settings(pg_catalog.jsonb_build_object(
    'service_prices', pg_catalog.jsonb_build_object('site', null, 'landing', null, 'cardapio', null, 'catalogo', null, 'outros', null),
    'whatsapp_template', 'Olá!', 'preferences', public.default_user_preferences()));
  v_result := public.preview_opportunity_recalculation(v_thresholds);
  if (v_result ->> 'affected')::int <> 0
    or not public.jsonb_object_has_exact_keys(v_result, array['affected','by_priority','thresholds','token'])
    or v_result -> 'thresholds' is distinct from v_thresholds
    or (v_result ->> 'token') !~ '^[0-9a-f]{64}$'
    or pg_catalog.jsonb_typeof(v_result -> 'by_priority') <> 'object' then
    raise exception 'Prévia de recálculo não retornou o contrato SQL canônico.';
  end if;
  begin
    perform public.preview_opportunity_recalculation(null);
    raise exception 'Prévia aceitou thresholds nulos.';
  exception when invalid_parameter_value then null;
  end;
  for v_bad in select value from pg_catalog.jsonb_array_elements('[
    {"veryHigh":80,"high":60},
    {"veryHigh":80,"high":60,"medium":40,"extra":1},
    {"veryHigh":"80","high":60,"medium":40},
    {"veryHigh":80.5,"high":60,"medium":40},
    {"veryHigh":0,"high":60,"medium":40},
    {"veryHigh":101,"high":60,"medium":40},
    {"veryHigh":80,"high":0,"medium":40},
    {"veryHigh":80,"high":101,"medium":40},
    {"veryHigh":80,"high":60,"medium":101},
    {"veryHigh":80,"high":60,"medium":-1},
    {"veryHigh":60,"high":60,"medium":40},
    {"veryHigh":80,"high":40,"medium":40},
    {"veryHigh":79,"high":60,"medium":40}
  ]'::jsonb) as item(value) loop
    begin
      perform public.preview_opportunity_recalculation(v_bad);
      raise exception 'Prévia aceitou thresholds inválidos ou divergentes: %', v_bad;
    exception when invalid_parameter_value then null;
    end;
  end loop;
end
$$;

rollback;
