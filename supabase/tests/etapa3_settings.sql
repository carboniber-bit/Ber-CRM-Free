-- supabase/tests/etapa3_settings.sql
-- Testes do WP Configurações e Backup, Task 3 (preferences persistidas + RPC de
-- salvamento). Executar no SQL Editor do projeto alvo, DEPOIS de aplicar
-- supabase/migrations/0013_etapa3_settings.sql. Encerra com rollback: nada persiste.
--
-- ===========================================================================
-- ESTADO DESTE ARQUIVO (leia antes de interpretar qualquer linha): ESCRITO,
-- NAO EXECUTADO. Nesta máquina não há `psql` nem Supabase CLI, e Docker está
-- proibado pelo plano, então o comando RED do plano
-- (`psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -f supabase/tests/etapa3_settings.sql`)
-- não pôde rodar. Nada aqui foi medido contra um banco: as frases abaixo dizem o
-- que o arquivo ASSERTA, não o que ele passou. O gate remoto (sessão autorizada)
-- é: rodar as sondagens G1/G2/G3 do cabeçalho da 0013, aplicar a 0013, rodar este
-- arquivo e conferir que a última saída é a linha de `set_config` -- o mesmo
-- critério de verde usado por etapa3_teams.sql e etapa3_leave_team.sql -- com
-- `Failed to run sql query` / `ERROR` ausentes.
--
-- RED por construção: com a 0013 ausente, o primeiro
-- `public.default_user_preferences()` aborta em `function does not exist` (42883)
-- e a transação cai em 25P02. Isso é esperado e não é falha de isolamento.
--
-- Pré-condição: 0013 aplicada (funções + coluna `preferences` + as três CHECKs +
-- os grants). `user_settings` é tabela viva desde 0002_etapa2.sql:247, então todo
-- `exists`/contagem abaixo é escopado por owner_id -- pelo mesmo motivo registrado
-- em etapa3_leave_team.sql:13-17 (papel com privilégio de dono não passa pelo RLS
-- e o banco já tem linhas reais; contar a tabela inteira daria falso positivo).
--
-- Escopo: `user_settings` continua escopada por `owner_id = auth.uid()`
-- (0002_etapa2.sql:258-261), NÃO por team_id: é preferência pessoal, e o próprio
-- plano o diz (docs/superpowers/plans/2026-11-26-etapa3-configuracoes-backup.md:28).
-- Por isso a bateria usa dois donos sem equipe e não toca em `team_members`.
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
-- v_client_id / v_contract_id / v_project_id / v_category_id /
-- v_foreign_category_id / v_payment_id / v_state ficam declarados sem uso nesta
-- Task: a Task 4 acrescenta os casos dela AO FINAL deste mesmo bloco `do $$` e
-- consome exatamente essas variáveis (plano, Task 4 Step 1).
-- ===========================================================================
begin;

-- ---------------------------------------------------------------------------
-- Fixture: dois donos sem equipe (mesma forma de etapa3_clients.sql:30).
-- ---------------------------------------------------------------------------
do $$
begin
  insert into auth.users (id, email) values
    ('00000000-0000-4000-8000-000000000001', 'etapa3-settings-owner@example.test'),
    ('00000000-0000-4000-8000-000000000002', 'etapa3-settings-other@example.test');
end
$$;

set local role authenticated;

do $$
declare
  v_owner uuid := '00000000-0000-4000-8000-000000000001';
  v_other uuid := '00000000-0000-4000-8000-000000000002';
  v_default jsonb;
  v_prefs jsonb;
  v_payload jsonb;
  v_result jsonb;
  v_name text;
  v_client_id uuid;
  v_contract_id uuid;
  v_project_id uuid;
  v_category_id uuid;
  v_foreign_category_id uuid;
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
end
$$;

rollback;
