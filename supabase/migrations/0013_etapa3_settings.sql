-- supabase/migrations/0013_etapa3_settings.sql
-- Etapa 3 · WP Configurações e Backup · Tasks 3 e 4
-- Aplica no Supabase Dashboard -> SQL Editor (mesmo veiculo das 0011/0012).
--
-- O que este arquivo produz (interfaces da Task 3):
--   public.default_user_preferences()          -> jsonb  (default versionado da coluna)
--   public.validate_user_preferences(jsonb)    -> boolean (porta de escrita do contrato)
--   public.backup_preferences_valid(jsonb)     -> boolean (leitura sem raise, usada pelo backup)
--   public.valid_service_prices(jsonb)         -> boolean (precos em reais, regra unica)
--   public.save_user_settings(jsonb)           -> jsonb   (RPC atomica, sem upsert no cliente)
--   public.save_configuration(text,jsonb)      -> jsonb   (perfil + settings em uma chamada)
--
-- O que este arquivo produz (interfaces da Task 4, secoes 8 e 9):
--   public.revenue_categories                  -> tabela de negocio escopada por team_id
--   public.create_revenue_category(text)       -> jsonb   (duplicidade sobe unique_violation)
--   public.archive_revenue_category(uuid)      -> jsonb   (P0002 quando a linha nao e da equipe)
--   public.record_payment_with_revenue_category(jsonb)
--                                              -> jsonb   (camada aditiva sobre record_payment)
--   public.financial_payments.revenue_category_id (uuid, opcional, FK por equipe)
--   public.project_tasks.category                 (text, opcional, check 1..40)
--
-- ===========================================================================
-- GATE DE APLICACAO (nada aqui foi executado nesta sessao -- nao ha psql, nao ha
-- Supabase CLI e Docker esta proibido). Quem aplicar precisa conferir, ANTES, os
-- tres itens abaixo; cada um deles pode fazer o `add constraint` falhar em banco
-- com dados, e falhar no meio de uma migration e pior do que nao aplicar.
--
--   G1  `user_settings` NAO e vazia: a tabela nasce em 0002_etapa2.sql:247 e o
--       produto ja tem linhas. `add constraint user_settings_preferences_check`
--       valida linha por linha -- como a coluna `preferences` acaba de ser criada
--       com o default canonico, ela vale para todas as linhas existentes e so
--       falha se `default_user_preferences()` for invalido. Ja
--       `user_settings_service_prices_check` e `user_settings_whatsapp_length_check`
--       recaem sobre dados gravados pela UI antiga (upsert do cliente, sem CHECK
--       nenhum). Sondagem read-only antes de aplicar:
--
--         select owner_id, service_prices, pg_catalog.length(whatsapp_template) as template_len
--           from public.user_settings
--          where jsonb_typeof(service_prices) <> 'object'
--             or (select count(*) from jsonb_object_keys(service_prices)) <> 5
--             or exists (
--                   select 1 from unnest(array['site','landing','cardapio','catalogo','outros']) as k(key)
--                   where not (service_prices ? k.key))
--             or exists (
--                   select 1 from jsonb_each(service_prices) as e(key, value)
--                   where jsonb_typeof(e.value) not in ('number','null')
--                      or (jsonb_typeof(e.value) = 'number'
--                          and ((e.value #>> '{}') !~ '^[0-9]{1,12}(\.[0-9]{1,2})?$'
--                               or (e.value #>> '{}')::numeric > 999999999999.99)))
--             or pg_catalog.length(whatsapp_template) > 4000;
--
--       (a consulta usa so operadores nativos de jsonb porque os helpers desta
--       migration ainda nao existem quando ela e rodada; depois de criar as
--       funcoes, dentro da mesma transacao de teste, a mesma pergunta fica
--       `select owner_id from public.user_settings
--        where not public.valid_service_prices(service_prices);`).
--       Se vier linha, o `add constraint` correspondente falha na aplicacao.
--       Nesse caso a decisao e NORMALIZAR essas linhas num UPDATE dentro da
--       mesma transacao, ou aplicar com `add constraint ... not valid` e
--       `validate constraint` depois. Nao aplicar com linha inválida sabida.
--
--   G2  `pg_catalog.normalize(text, 'NFC')` (usado por preferences_text_trimmed)
--       exige PostgreSQL compilado com ICU. Supabase atende; se nao atendesse, o
--       erro apareceria na primeira chamada, nao na criacao da funcao. Versao
--       minima: PG 13. Sondagem: `show icu;` / `select pg_catalog.version();`.
--
--   G3  Os nomes de constraint usados aqui
--       (user_settings_preferences_check, user_settings_service_prices_check,
--       user_settings_whatsapp_length_check) precisam estar livres. Conferido
--       nesta sessao por inspecao das migrations 0001..0012: `user_settings` nao
--       tem nenhuma constraint inline a nao ser a PK. Sondagem em banco:
--       `select conname from pg_constraint where conrelid = 'public.user_settings'::regclass;`
--
-- ===========================================================================
-- ACORDO TS <-> SQL (check de revisao nomeado). A porta de leitura e
-- `validatePreferences` em src/lib/preferences.ts:81 e a de escrita e
-- `validate_user_preferences` abaixo. Se uma aceitar o que a outra recusa, a
-- frase resultante e 'Preferencias salvas sao invalidas. Atualize as migrations.'
-- em src/services/settingsService.ts e o usuario perde a pagina de Configuracoes.
-- Onde cada regra mora no TS:
--   * secoes exatas e nomes de chave ...... preferences.ts:84 (onlyKeys)
--   * company.name / commercialNotes ...... preferences.ts:91,94 -> VAZIO E
--     PERMITIDO (trim-then-length com allowEmpty=true) e o valor aceito e
--     `structuredClone(input)` (preferences.ts:178), que NAO reescreve o conteudo.
--     Logo: whitespace-only e aceito nas duas pontas e persiste verbatim. As
--     CHECKs abaixo passam p_allow_empty = true para os mesmos dois campos, e os
--     unicos campos onde whitespace-only e recusado (label 60, checklist name 80,
--     itens de categoria/template, paymentMethods) sao os que o TS chama com
--     allowEmpty = false.
--   * rótulos canonicos .................. NICHES src/types/lead.ts:22 (19 itens),
--     LEAD_STATUSES src/types/lead.ts:1, NEEDS src/types/lead.ts:89,
--     PROJECT_STATUSES src/types/project.ts:1, PROJECT_PRIORITIES
--     src/types/project.ts:8, LEAD_SORTS src/types/lead.ts:257, codigos de
--     servico = Object.keys(SERVICE_LABELS) (src/types/settings.ts:12, lido em
--     src/lib/preferences.ts:13) -- aqui: array['site','landing',
--     'cardapio','catalogo','outros'].
--     ATENCAO: `src/types/lead.ts:100` exporta um PRIORITIES *diferente*
--     (muito_alta/alta/media/baixa), que e o de leads e nao pode ser espelhado
--     em projects.priorities.
--   * dinheiro ............................ MAX_MONEY_CENTS = 99_999_999_999_999
--     centavos (src/lib/money.ts:2). A regex `^[0-9]{1,12}(\.[0-9]{1,2})?$` limita
--     a parte inteira a 12 digitos, ou seja, no maximo 999999999999.99 reais, que
--     multiplicado por 100 e exatamente MAX_MONEY_CENTS centavos. As duas guardas
--     (`referenceValueCents > 99999999999999` e `::numeric > 999999999999.99`) sao
--     o MESMO teto escrito nas duas unidades; elas ficam explicitas de proposito
--     para que mexer no {1,12} da regex nao mova o teto silenciosamente.
--   * dinheiro, ida e volta (ruling 3) .... `parseMoneyInput("1.001")` le milhar
--     brasileira e devolve 100100 (src/lib/money.ts:17-19); o TS fecha isso com a
--     guarda de ida e volta em preferences.ts:195-199. No SQL o hazard nao existe:
--     o valor e validado pela REPRESENTACAO jsonb (`->>`, numeric puro, sem
--     separador de milhar) e a regex aceita no maximo duas casas, entao `1.001`
--     cai na regex em vez de virar milheiro. O t4 do harness trava isso.
--   * followupIntervalsDays .............. o TS deduplica por NÚMERO (Set de
--     number); o SQL deduplica pelo texto jsonb. `[1,1.0]` passaria no teste de
--     duplicidade textual mas e recusado antes pela guarda de inteiro
--     (`^[0-9]+$`), entao as duas pontas recusam -- nao ha teto divergente aqui.
--   * surrogate isolado .................. o TS recusa (preferences.ts:33); no SQL
--     o caso e inalcanca, porque o parser de jsonb do Postgres recusa par
--     solitario de surrogate antes de qualquer funcao nossa (22P05). Mesma saida:
--     nao persiste.

begin;

-- ---------------------------------------------------------------------------
-- 1. Helpers de forma. Todos immutable + security invoker + search_path vazio.
--    Recebem EXECUTE de authenticated porque `validate_user_preferences` e
--    security invoker: chamada por um CHECK ou por uma leitura do proprio usuario
--    (o preview do backup, Task 9), roda com o privilegio do chamador.
-- ---------------------------------------------------------------------------

create or replace function public.jsonb_object_has_exact_keys(p_value jsonb, p_keys text[])
returns boolean
language sql
immutable
security invoker
set search_path = ''
as $$
  select jsonb_typeof(p_value) = 'object'
    and pg_catalog.cardinality(p_keys) = (select count(*) from jsonb_object_keys(p_value))
    and not exists (
      select 1 from unnest(p_keys) as expected(key)
      where not (p_value ? expected.key)
    );
$$;

create or replace function public.jsonb_array_has_exact_texts(p_value jsonb, p_allowed text[])
returns boolean
language sql
immutable
security invoker
set search_path = ''
as $$
  select jsonb_typeof(p_value) = 'array'
    and pg_catalog.cardinality(p_allowed) = jsonb_array_length(p_value)
    and not exists (
      select 1 from jsonb_array_elements_text(p_value) as item(value)
      where not (item.value = any(p_allowed))
    )
    and (select count(distinct value) from jsonb_array_elements_text(p_value) as item(value)) = jsonb_array_length(p_value);
$$;

create or replace function public.preferences_text_trimmed(p_value text)
returns text
language sql
immutable
strict
security invoker
set search_path = ''
as $$
  -- MESMO conjunto de whitespace de PREFERENCE_WHITESPACE (src/lib/preferences.ts:32):
  -- U+0009-U+000D, U+0020, U+00A0, U+1680, U+2000-U+200A, U+2028, U+2029, U+202F,
  -- U+205F, U+3000, U+FEFF. NFC antes do aparamento, na mesma ordem do TS.
  select pg_catalog.btrim(
    pg_catalog.normalize(p_value, 'NFC'),
    pg_catalog.chr(9) || pg_catalog.chr(10) || pg_catalog.chr(11) || pg_catalog.chr(12)
      || pg_catalog.chr(13) || pg_catalog.chr(32) || pg_catalog.chr(160) || pg_catalog.chr(5760)
      || pg_catalog.chr(8192) || pg_catalog.chr(8193) || pg_catalog.chr(8194) || pg_catalog.chr(8195)
      || pg_catalog.chr(8196) || pg_catalog.chr(8197) || pg_catalog.chr(8198) || pg_catalog.chr(8199)
      || pg_catalog.chr(8200) || pg_catalog.chr(8201) || pg_catalog.chr(8202) || pg_catalog.chr(8232)
      || pg_catalog.chr(8233) || pg_catalog.chr(8239) || pg_catalog.chr(8287) || pg_catalog.chr(12288)
      || pg_catalog.chr(65279)
  );
$$;

create or replace function public.preferences_key(p_value text)
returns text
language sql
immutable
strict
security invoker
set search_path = ''
as $$
  -- translate() e ASCII-only, igual ao replace(/[A-Z]/g, ...) de preferenceKey
  -- (src/lib/preferences.ts:41). tolower()/lower() fariam case folding Unicode e
  -- criariam colizoes que o TS nao ve.
  select pg_catalog.translate(
    public.preferences_text_trimmed(p_value),
    'ABCDEFGHIJKLMNOPQRSTUVWXYZ', 'abcdefghijklmnopqrstuvwxyz'
  );
$$;

create or replace function public.preferences_text_valid(p_value text, p_max int, p_allow_empty boolean)
returns boolean
language sql
immutable
strict
security invoker
set search_path = ''
as $$
  -- length(text) conta pontos de codigo, que e o que Array.from().length conta no
  -- TS (preferences.ts:47). Em UTF-8 um emoji fora do BMP conta 1 nos dois lados.
  select pg_catalog.length(public.preferences_text_trimmed(p_value)) <= p_max
    and (p_allow_empty or pg_catalog.length(public.preferences_text_trimmed(p_value)) > 0);
$$;

create or replace function public.jsonb_labels_valid(p_value jsonb, p_keys text[])
returns boolean
language sql
immutable
security invoker
set search_path = ''
as $$
  select public.jsonb_object_has_exact_keys(p_value, p_keys)
    and not exists (
      select 1 from unnest(p_keys) as expected(key)
      where jsonb_typeof(p_value -> expected.key) <> 'string'
        or not public.preferences_text_valid(p_value ->> expected.key, 60, false)
    )
    and (select count(distinct public.preferences_key(value #>> '{}') collate "C")
      from jsonb_each(p_value) as item(key, value)) = pg_catalog.cardinality(p_keys);
$$;

create or replace function public.jsonb_text_array_valid(p_value jsonb, p_max int, p_max_length int, p_allow_empty boolean)
returns boolean
language sql
immutable
security invoker
set search_path = ''
as $$
  select jsonb_typeof(p_value) = 'array'
    and jsonb_array_length(p_value) <= p_max
    and (p_allow_empty or jsonb_array_length(p_value) > 0)
    and not exists (
      select 1 from jsonb_array_elements(p_value) as item(value)
      where jsonb_typeof(item.value) <> 'string'
        or not public.preferences_text_valid(item.value #>> '{}', p_max_length, false)
    )
    and (select count(distinct public.preferences_key(value #>> '{}') collate "C")
      from jsonb_array_elements(p_value) as item(value)) = jsonb_array_length(p_value);
$$;

create or replace function public.jsonb_int_in_range(p_value jsonb, p_key text, p_min int, p_max int)
returns boolean
language sql
immutable
security invoker
set search_path = ''
as $$
  select jsonb_typeof(p_value -> p_key) = 'number'
    and (p_value ->> p_key) ~ '^-?[0-9]+$'
    and (p_value ->> p_key)::numeric between p_min and p_max;
$$;

create or replace function public.jsonb_int_array_valid(p_value jsonb, p_min int, p_max int)
returns boolean
language sql
immutable
security invoker
set search_path = ''
as $$
  select jsonb_typeof(p_value) = 'array'
    and jsonb_array_length(p_value) between 1 and 10
    and not exists (
      select 1 from jsonb_array_elements(p_value) as item(value)
      where case
        when jsonb_typeof(item.value) = 'number' and (item.value #>> '{}') ~ '^[0-9]+$'
          then (item.value #>> '{}')::numeric not between p_min and p_max
        else true end
    )
    and (select count(distinct value #>> '{}') from jsonb_array_elements(p_value) as item(value))
      = jsonb_array_length(p_value);
$$;

-- ---------------------------------------------------------------------------
-- 2. Nichos canonicos: fonte unica dentro da migration.
--    Espelha NICHES de src/types/lead.ts:22 (19 itens). O plano foi escrito
--    quando a lista tinha 12; b2666fd somou fisioterapeuta/esteticista/
--    nutricionista e a lista do TS sempre teve imobiliaria/construtora/advogado/
--    bar. Como `DEFAULT_PREFERENCES.company.niches = [...NICHES]`
--    (src/types/settings.ts:60), uma lista de 12 aqui faria o CHECK recusar o
--    payload que a propria UI manda: toda gravacao falharia. O literal so aparece
--    UMA vez; default e validador consomem esta funcao.
-- ---------------------------------------------------------------------------

create or replace function public.preferences_canonical_niches()
returns text[]
language sql
immutable
security invoker
set search_path = ''
as $$
  select array[
    'barbearia','manicure','nail_designer','salao_beleza','restaurante','pizzaria','hamburgueria',
    'lanchonete','cafeteria','clinica_estetica','fisioterapeuta','esteticista','nutricionista',
    'imobiliaria','construtora','advogado','bar','comercio','outros'
  ];
$$;

-- ---------------------------------------------------------------------------
-- 3. Default versionado. Espelha DEFAULT_PREFERENCES (src/types/settings.ts:56).
--    "niches" chega a [] no literal e e preenchido por jsonb_set a partir de
--    preferences_canonical_niches(): assim default e validador nao podem divergir.
-- ---------------------------------------------------------------------------

create or replace function public.default_user_preferences()
returns jsonb
language sql
immutable
security invoker
set search_path = ''
as $$
  select pg_catalog.jsonb_set(
    '{
      "version":1,
      "company":{
        "name":"",
        "niches":[],
        "services":[
          {"code":"site","label":"Site","defaultDays":15,"referenceValueCents":null},
          {"code":"landing","label":"Landing page","defaultDays":7,"referenceValueCents":null},
          {"code":"cardapio","label":"Cardápio digital","defaultDays":10,"referenceValueCents":null},
          {"code":"catalogo","label":"Catálogo digital","defaultDays":10,"referenceValueCents":null},
          {"code":"outros","label":"Outros serviços","defaultDays":15,"referenceValueCents":null}
        ],
        "paymentMethods":["pix","cartao","boleto","transferencia"],
        "commercialNotes":""
      },
      "commercial":{
        "statusLabels":{"novo":"Novo","contato_realizado":"Contato realizado","aguardando_resposta":"Aguardando resposta","pediu_informacoes":"Pediu informações","interessado":"Interessado","negociando":"Negociando","aceitou":"Aceitou","ignorou":"Ignorou","nao_interessado":"Não interessado","follow_up":"Follow-up","perdido":"Perdido"},
        "statusOrder":["novo","contato_realizado","aguardando_resposta","pediu_informacoes","interessado","negociando","aceitou","ignorou","nao_interessado","follow_up","perdido"],
        "defaultStatus":"novo",
        "followupIntervalsDays":[1,3,7,15],
        "scoringThresholds":{"veryHigh":80,"high":60,"medium":40}
      },
      "opportunities":{"needLabels":{"site":"Precisa de site","cardapio":"Precisa de cardápio digital","landing":"Precisa de landing page","catalogo":"Precisa de catálogo digital","presenca":"Precisa melhorar presença digital"}},
      "projects":{
        "statusLabels":{"not_started":"Não iniciado","planning":"Planejamento","in_development":"Em desenvolvimento","awaiting_client_info":"Aguardando cliente","in_review":"Em revisão","awaiting_approval":"Aguardando aprovação","changes_requested":"Alterações solicitadas","completed":"Concluído","delivered":"Entregue","cancelled":"Cancelado"},
        "taskCategories":["Design","Conteúdo","Desenvolvimento","Revisão","Entrega"],
        "checklistTemplates":[{"name":"Site","items":["Briefing","Conteúdo","Layout","Homologação"]}],
        "priorities":["very_high","high","medium","low"]
      },
      "finance":{"paymentMethods":["pix","cartao","boleto","transferencia"],"display":"comfortable"},
      "ui":{"density":"comfortable","itemsPerPage":20,"defaultLeadSort":"created_desc"}
    }'::jsonb,
    '{company,niches}',
    to_jsonb(public.preferences_canonical_niches()),
    false
  );
$$;

revoke all on function public.default_user_preferences() from public, anon;
grant execute on function public.default_user_preferences() to authenticated;

-- ---------------------------------------------------------------------------
-- 4. Validador. Retorna boolean e nunca da raise: e o que a CHECK exige
--    (constraint com funcao que raise transformaria dado ruim em erro opaco e
--    travaria o rollback). As frases do lado TS vivem em preferences.ts; aqui o
--    contrato e so sim/nao.
-- ---------------------------------------------------------------------------

create or replace function public.validate_user_preferences(p_value jsonb)
returns boolean
language plpgsql
immutable
security invoker
set search_path = ''
as $$
declare
  v_company jsonb;
  v_commercial jsonb;
  v_projects jsonb;
  v_service jsonb;
  v_template jsonb;
  v_thresholds jsonb;
begin
  if p_value is null or jsonb_typeof(p_value) <> 'object'
    or p_value -> 'version' <> '1'::jsonb
    or not public.jsonb_object_has_exact_keys(p_value, array['version','company','commercial','opportunities','projects','finance','ui']) then
    return false;
  end if;
  -- `version` e comparado como jsonb: so o numero 1 passa. O TS faz `input.version
  -- !== 1` (preferences.ts:87), que tambem so aceita 1, e o literal do cliente e
  -- tipado como `version: 1` (src/types/settings.ts:57), entao nao ha forma da UI
  -- produzir outra coisa. O t8 do harness confirma que um payload com versao 2
  -- morre em 22023 na RPC e nao em 23514 na constraint.
  if not public.jsonb_object_has_exact_keys(p_value -> 'opportunities', array['needLabels'])
    or not public.jsonb_labels_valid(p_value -> 'opportunities' -> 'needLabels',
      array['site','cardapio','landing','catalogo','presenca']) then return false;
  end if;
  if not public.jsonb_object_has_exact_keys(p_value -> 'finance', array['paymentMethods','display'])
    or p_value -> 'finance' ->> 'display' not in ('compact','comfortable')
    or not public.jsonb_text_array_valid(p_value -> 'finance' -> 'paymentMethods', 12, 40, false) then return false;
  end if;
  if not public.jsonb_object_has_exact_keys(p_value -> 'ui', array['density','itemsPerPage','defaultLeadSort'])
    or p_value -> 'ui' ->> 'density' not in ('compact','comfortable')
    or not public.jsonb_int_in_range(p_value -> 'ui', 'itemsPerPage', 10, 100)
    or (p_value -> 'ui' ->> 'itemsPerPage') not in ('10','20','50','100')
    or p_value -> 'ui' ->> 'defaultLeadSort' not in ('created_desc','created_asc','score_desc','score_asc') then return false;
  end if;

  v_company := p_value -> 'company';
  if not public.jsonb_object_has_exact_keys(v_company, array['name','niches','services','paymentMethods','commercialNotes'])
    or jsonb_typeof(v_company -> 'name') <> 'string'
    or not public.preferences_text_valid(v_company ->> 'name', 120, true)
    or jsonb_typeof(v_company -> 'commercialNotes') <> 'string'
    or not public.preferences_text_valid(v_company ->> 'commercialNotes', 2000, true)
    or not public.jsonb_array_has_exact_texts(v_company -> 'niches', public.preferences_canonical_niches())
    or not public.jsonb_text_array_valid(v_company -> 'paymentMethods', 12, 40, false) then return false;
  end if;
  if jsonb_typeof(v_company -> 'services') <> 'array'
    or jsonb_array_length(v_company -> 'services') not between 1 and 20 then return false;
  end if;
  for v_service in select value from jsonb_array_elements(v_company -> 'services') loop
    if not public.jsonb_object_has_exact_keys(v_service, array['code','label','defaultDays','referenceValueCents'])
      or jsonb_typeof(v_service -> 'code') <> 'string'
      or v_service ->> 'code' not in ('site','landing','cardapio','catalogo','outros')
      or jsonb_typeof(v_service -> 'label') <> 'string'
      or not public.preferences_text_valid(v_service ->> 'label', 60, false)
      or not public.jsonb_int_in_range(v_service, 'defaultDays', 1, 365)
      -- Parenteses obrigatorios: sem eles o PL/pgSQL encerra o IF no primeiro THEN do CASE.
      or (case
        -- JSON null e um valor de referencia valido; nao entra no ramo numerico.
        when v_service -> 'referenceValueCents' = 'null'::jsonb then false
        when jsonb_typeof(v_service -> 'referenceValueCents') = 'number'
          and (v_service ->> 'referenceValueCents') ~ '^[0-9]+$'
          then (v_service ->> 'referenceValueCents')::numeric > 99999999999999
        else true end) then return false;
    end if;
  end loop;
  if (select count(distinct value ->> 'code') from jsonb_array_elements(v_company -> 'services') as item(value))
    <> jsonb_array_length(v_company -> 'services') then return false;
  end if;

  v_commercial := p_value -> 'commercial';
  if not public.jsonb_object_has_exact_keys(v_commercial, array['statusLabels','statusOrder','defaultStatus','followupIntervalsDays','scoringThresholds'])
    or not public.jsonb_labels_valid(v_commercial -> 'statusLabels', array[
      'novo','contato_realizado','aguardando_resposta','pediu_informacoes','interessado','negociando',
      'aceitou','ignorou','nao_interessado','follow_up','perdido'
    ])
    or not public.jsonb_array_has_exact_texts(v_commercial -> 'statusOrder', array[
      'novo','contato_realizado','aguardando_resposta','pediu_informacoes','interessado','negociando',
      'aceitou','ignorou','nao_interessado','follow_up','perdido'
    ])
    or v_commercial ->> 'defaultStatus' not in (
      'novo','contato_realizado','aguardando_resposta','pediu_informacoes','interessado','negociando',
      'aceitou','ignorou','nao_interessado','follow_up','perdido'
    )
    or not public.jsonb_int_array_valid(v_commercial -> 'followupIntervalsDays', 1, 365) then return false;
  end if;
  v_thresholds := v_commercial -> 'scoringThresholds';
  if not public.jsonb_object_has_exact_keys(v_thresholds, array['veryHigh','high','medium'])
    or not public.jsonb_int_in_range(v_thresholds, 'veryHigh', 1, 100)
    or not public.jsonb_int_in_range(v_thresholds, 'high', 1, 100)
    or not public.jsonb_int_in_range(v_thresholds, 'medium', 0, 100) then return false;
  end if;
  if (v_thresholds ->> 'veryHigh')::int <= (v_thresholds ->> 'high')::int
    or (v_thresholds ->> 'high')::int <= (v_thresholds ->> 'medium')::int then return false;
  end if;

  v_projects := p_value -> 'projects';
  if not public.jsonb_object_has_exact_keys(v_projects, array['statusLabels','taskCategories','checklistTemplates','priorities'])
    or not public.jsonb_labels_valid(v_projects -> 'statusLabels', array[
      'not_started','planning','in_development','awaiting_client_info','in_review','awaiting_approval',
      'changes_requested','completed','delivered','cancelled'
    ])
    or not public.jsonb_array_has_exact_texts(v_projects -> 'priorities', array['very_high','high','medium','low'])
    or not public.jsonb_text_array_valid(v_projects -> 'taskCategories', 30, 40, true)
    or jsonb_typeof(v_projects -> 'checklistTemplates') <> 'array'
    or jsonb_array_length(v_projects -> 'checklistTemplates') > 20 then return false;
  end if;
  for v_template in select value from jsonb_array_elements(v_projects -> 'checklistTemplates') loop
    if not public.jsonb_object_has_exact_keys(v_template, array['name','items'])
      or jsonb_typeof(v_template -> 'name') <> 'string'
      or not public.preferences_text_valid(v_template ->> 'name', 80, false)
      or not public.jsonb_text_array_valid(v_template -> 'items', 30, 120, true) then return false;
    end if;
  end loop;
  return true;
end;
$$;

-- Envolucro sem raise para leitura agregada (o preview/restore do backup, Task 9,
-- precisa contar linhas ruins sem que uma linha corrompida derrube a consulta).
-- Vive aqui, na 0013, porque e o contrato de preferences que ele protege.
create or replace function public.backup_preferences_valid(p_value jsonb)
returns boolean
language plpgsql
immutable
security invoker
set search_path = ''
as $$
begin
  return public.validate_user_preferences(p_value);
exception when others then
  return false;
end;
$$;

-- ---------------------------------------------------------------------------
-- 4b. ACLs dos helpers e do validador. `revoke ... from authenticated` antes do
--     grant nao e burocracia: sem ele o `grant` anterior a revogacao deixaria o
--     EXECUTE herdado de PUBLIC de pe para funcoes que o plano quer invisiveis
--     (e o revoke de `validate_user_preferences` logo abaixo so vale se vier
--     depois do revoke de PUBLIC).
-- ---------------------------------------------------------------------------

revoke all on function public.jsonb_object_has_exact_keys(jsonb,text[]) from public, anon, authenticated;
revoke all on function public.jsonb_array_has_exact_texts(jsonb,text[]) from public, anon, authenticated;
revoke all on function public.preferences_text_trimmed(text) from public, anon, authenticated;
revoke all on function public.preferences_key(text) from public, anon, authenticated;
revoke all on function public.preferences_text_valid(text,int,boolean) from public, anon, authenticated;
revoke all on function public.jsonb_labels_valid(jsonb,text[]) from public, anon, authenticated;
revoke all on function public.jsonb_text_array_valid(jsonb,int,int,boolean) from public, anon, authenticated;
revoke all on function public.jsonb_int_in_range(jsonb,text,int,int) from public, anon, authenticated;
revoke all on function public.jsonb_int_array_valid(jsonb,int,int) from public, anon, authenticated;
revoke all on function public.preferences_canonical_niches() from public, anon, authenticated;
revoke all on function public.validate_user_preferences(jsonb) from public, anon, authenticated;

grant execute on function public.jsonb_object_has_exact_keys(jsonb,text[]) to authenticated;
grant execute on function public.jsonb_array_has_exact_texts(jsonb,text[]) to authenticated;
grant execute on function public.preferences_text_trimmed(text) to authenticated;
grant execute on function public.preferences_key(text) to authenticated;
grant execute on function public.preferences_text_valid(text,int,boolean) to authenticated;
grant execute on function public.jsonb_labels_valid(jsonb,text[]) to authenticated;
grant execute on function public.jsonb_text_array_valid(jsonb,int,int,boolean) to authenticated;
grant execute on function public.jsonb_int_in_range(jsonb,text,int,int) to authenticated;
grant execute on function public.jsonb_int_array_valid(jsonb,int,int) to authenticated;
grant execute on function public.preferences_canonical_niches() to authenticated;
grant execute on function public.validate_user_preferences(jsonb) to authenticated;
revoke all on function public.backup_preferences_valid(jsonb) from public, anon, authenticated;
grant execute on function public.backup_preferences_valid(jsonb) to authenticated;

-- ---------------------------------------------------------------------------
-- 5. Coluna preferences + CHECK. `add column if not exists` deixa claro que o
--    arquivo quer ser re-aplicavel; as constraints, no entanto, nao sao
--    idempotentes em `add constraint` puro (second run cai com 42710
--    duplicate_object), entao cada uma entra precedida de drop if exists. O drop
--    + add revalida a tabela inteira, que e exatamente o que se quer ao mudar o
--    validador na mesma transacao.
--    A coluna `preferences` fica escopada por owner_id: `user_settings` e
--    preferencia pessoal e nao segue a equipe (0011), conforme o plano
--    (docs/superpowers/plans/2026-11-26-etapa3-configuracoes-backup.md:28).
-- ---------------------------------------------------------------------------

alter table public.user_settings
  add column if not exists preferences jsonb not null default public.default_user_preferences();

-- AVISO PARA AS PROXIMAS TASKS: `add column ... default f()` com f() immutable
-- congela o valor de `preferences` das linhas JA EXISTENTES no momento desta
-- aplicacao (missing value materializado). Se uma migration futura acrescentar
-- uma chave obrigatoria ao formato, o `jsonb_object_has_exact_keys` passara a
-- recusar essas linhas, e a migration futura precisa dar o backfill
-- (`update public.user_settings set preferences = jsonb_set(preferences, ...)`)
-- ANTES de recriar a CHECK no mesmo transaction. Nao basta mexer no default.
alter table public.user_settings
  drop constraint if exists user_settings_preferences_check;
alter table public.user_settings
  add constraint user_settings_preferences_check check (public.validate_user_preferences(preferences));

-- Preco de servico: fonte unica da regra do dinheiro em reais. `service_prices`
-- guarda REAIS (0002:249) e `referenceValueCents` guarda CENTAVOS: as duas
-- unidades tem o mesmo teto, MAX_MONEY_CENTS (ver cabecalho). `null` segue
-- valido: e como o produto limpa a referencia de um servico.
create or replace function public.valid_service_prices(p_value jsonb)
returns boolean
language plpgsql
immutable
security invoker
set search_path = ''
as $$
declare
  v_key text;
begin
  if jsonb_typeof(p_value) <> 'object'
    or not public.jsonb_object_has_exact_keys(p_value, array['site','landing','cardapio','catalogo','outros']) then
    return false;
  end if;
  for v_key in select jsonb_object_keys(p_value) loop
    if p_value -> v_key = 'null'::jsonb then continue; end if;
    -- `->>` nao distingue o numero 1200.5 do texto "1200.5": sem esta guarda a
    -- regex de baixo aceitaria string, que nao e o tipo declarado de
    -- ServicePrices (src/types/settings.ts:4) e que o backup reescreveria como
    -- texto no CSV. So number (ou null, tratado acima) passa.
    if jsonb_typeof(p_value -> v_key) <> 'number' then return false; end if;
    if (p_value ->> v_key) !~ '^[0-9]{1,12}(\.[0-9]{1,2})?$'
      or (p_value ->> v_key)::numeric > 999999999999.99 then return false;
    end if;
  end loop;
  return true;
end;
$$;

revoke all on function public.valid_service_prices(jsonb) from public, anon, authenticated;
grant execute on function public.valid_service_prices(jsonb) to authenticated;
alter table public.user_settings
  drop constraint if exists user_settings_service_prices_check;
alter table public.user_settings
  add constraint user_settings_service_prices_check check (public.valid_service_prices(service_prices));

-- O limite de 4000 e o mesmo que `validated_settings_payload` cobra na RPC; aqui
-- ele chega como CHECK para valer tambem em qualquer escrita futura. `length()`
-- conta pontos de codigo, como `.length` do TS conta unidades de codigo -- o
-- template e texto puro digitado na UI, e o case do harness usa ASCII.
alter table public.user_settings
  drop constraint if exists user_settings_whatsapp_length_check;
alter table public.user_settings
  add constraint user_settings_whatsapp_length_check check (pg_catalog.length(whatsapp_template) <= 4000);

-- ---------------------------------------------------------------------------
-- 6. Payload validado. Funcao interna, sem grant para ninguem: so as RPCs
--    definer a chamam. Ela levanta 22023 (invalid_parameter_value) -- a CHECK da
--    tabela nao levanta, mas a RPC precisa de uma frase por causa.
-- ---------------------------------------------------------------------------

create or replace function public.validated_settings_payload(p_payload jsonb)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_prices jsonb;
  v_preferences jsonb;
  v_key text;
  v_index integer;
begin
  if p_payload is null or jsonb_typeof(p_payload) <> 'object'
    or not public.jsonb_object_has_exact_keys(p_payload, array['service_prices','whatsapp_template','preferences']) then
    raise exception 'Configurações inválidas.' using errcode = '22023';
  end if;
  v_prices := p_payload -> 'service_prices';
  v_preferences := p_payload -> 'preferences';
  -- Uma unica copia da regra do dinheiro: valid_service_prices, a mesma funcao da
  -- CHECK. O plano tinha o bloco duplicado aqui (chave a chave, regex repetida);
  -- duas copias de teto sao dois tetos que podem divergir.
  if not public.valid_service_prices(v_prices) then
    raise exception 'Preços de serviço inválidos.' using errcode = '22023';
  end if;
  -- `whatsapp_template` precisa ser string: sem esta guarda, JSON null viraria
  -- SQL NULL e a linha cairia em 23502 (not-null) com a frase do Postgres, nao
  -- em 22023 com a frase do produto.
  if jsonb_typeof(p_payload -> 'whatsapp_template') <> 'string' then
    raise exception 'Template do WhatsApp inválido.' using errcode = '22023';
  end if;
  if pg_catalog.length(p_payload ->> 'whatsapp_template') > 4000 then
    raise exception 'Template do WhatsApp excede 4000 caracteres.' using errcode = '22023';
  end if;
  if not public.validate_user_preferences(v_preferences) then
    raise exception 'Preferências inválidas.' using errcode = '22023';
  end if;
  for v_index in 1..jsonb_array_length(v_preferences -> 'company' -> 'services') loop
    v_key := v_preferences -> 'company' -> 'services' -> (v_index - 1) ->> 'code';
    if v_prices ? v_key then
      v_preferences := jsonb_set(
        v_preferences,
        array['company','services',(v_index - 1)::text,'referenceValueCents'],
        case
          when v_prices -> v_key = 'null'::jsonb then 'null'::jsonb
          else to_jsonb(pg_catalog.round((v_prices ->> v_key)::numeric * 100))
        end
      );
    end if;
  end loop;
  return jsonb_build_object(
    'service_prices', v_prices,
    'whatsapp_template', p_payload ->> 'whatsapp_template',
    'preferences', v_preferences
  );
end;
$$;

revoke all on function public.validated_settings_payload(jsonb) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 7. RPCs de gravacao. `security definer` porque o dono e o postgres (dono da
--    tabela, fura o RLS e os grants revogados no fim do arquivo) e o autor e
--    resolvido por auth.uid() DENTRO da funcao: o cliente nunca escolhe owner_id.
--    Escopo aqui e owner_id, nao team_id -- ver secao 5.
-- ---------------------------------------------------------------------------

create or replace function public.save_user_settings(p_payload jsonb)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_owner uuid := auth.uid();
  v_payload jsonb;
  v_row public.user_settings;
begin
  if v_owner is null then raise exception 'Sessão autenticada necessária.' using errcode = '42501'; end if;
  v_payload := public.validated_settings_payload(p_payload);
  insert into public.user_settings (owner_id, service_prices, whatsapp_template, preferences)
  values (v_owner, v_payload -> 'service_prices', v_payload ->> 'whatsapp_template', v_payload -> 'preferences')
  on conflict (owner_id) do update set
    service_prices = excluded.service_prices,
    whatsapp_template = excluded.whatsapp_template,
    preferences = excluded.preferences
  returning * into v_row;
  return to_jsonb(v_row);
end;
$$;

create or replace function public.save_configuration(p_full_name text, p_payload jsonb)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_owner uuid := auth.uid();
  v_name text := pg_catalog.btrim(coalesce(p_full_name, ''));
  v_settings jsonb;
begin
  if v_owner is null then raise exception 'Sessão autenticada necessária.' using errcode = '42501'; end if;
  if pg_catalog.length(v_name) > 120 then raise exception 'Nome deve ter no máximo 120 caracteres.' using errcode = '22023'; end if;
  v_settings := public.save_user_settings(p_payload);
  update public.profiles set full_name = v_name where id = v_owner;
  if not found then
    insert into public.profiles (id, full_name) values (v_owner, v_name)
    on conflict (id) do update set full_name = excluded.full_name;
  end if;
  return v_settings;
end;
$$;

revoke all on function public.save_user_settings(jsonb) from public, anon, authenticated;
revoke all on function public.save_configuration(text,jsonb) from public, anon, authenticated;
grant execute on function public.save_user_settings(jsonb) to authenticated;
grant execute on function public.save_configuration(text,jsonb) to authenticated;

-- A partir daqui o unico caminho de escrita e as RPCs acima. As policies de
-- 0002:258-261 continuam de pe (leitura direta do dono), mas insert/update/delete
-- diretos do papel authenticated morrem aqui: e isso que impede o antigo
-- `client.from('user_settings').upsert(...)` de continuar gravando sem passar
-- pelo validador.
revoke insert, update, delete on public.user_settings from authenticated;

-- ---------------------------------------------------------------------------
-- 8. Categorias de receita (Task 4).
--
-- Por que `team_id` e nao `owner_id`, numa tabela que nasce depois da 0011:
-- a Seção 5/6/8 de 0011 converteu TODAS as tabelas de negocio para escopo de
-- equipe (`team_id` not null default public.current_user_team_id(), triggers
-- _00_stamp_team/_01_guard_team, policy por public.is_team_member(team_id)) e a
-- unica excecao contratual e `user_settings`, que e preferencia pessoal
-- (0011:575). Uma tabela de nomes de receita compartilhada fica entre as de
-- negocio: o colaborador que lanca o recebimento precisa ver a categoria em que
-- ele lanca. Entao `revenue_categories` espelha o ESTADO FINAL de
-- `expense_categories` (0011:786 FK de fronteira, 0011:744 (team_id, id),
-- 0011:5322 (team_id, lower(btrim(name))), 0011:1066 grant select-only), e nao o
-- estado original dela em 0009:4-19.
--
-- `owner_id` continua presente e preenchido: e a autoria que a UI de TeamProvider
-- mostra ("criado por"), e o backup/restore da Task 9+ transporta a coluna -- o
-- registro de tabelas (plano:7426-7450) poe `owner_id` em toda tabela de negocio e
-- o insert dinamico do restore (plano:9012) sai exatamente dessas colunas. Nenhuma
-- linha do registro nomeia `team_id`, entao e o default da coluna que coloca a
-- linha na equipe certa. Esse descompasso registro x `plano:28` esta declarado no
-- plano como fila de correcao das Tasks 7-10, nao como escolha desta secao.
--
-- Nomes novos, todos livres (conferido em 0001..0013; `revenue_categor` nao casa
-- nada fora deste arquivo e do plano):
--   revenue_categories, revenue_categories_team_id_id_key,
--   revenue_categories_team_name_key, revenue_categories_team_active_idx,
--   revenue_categories_team_select, revenue_categories_00_stamp_team,
--   revenue_categories_01_guard_team, revenue_categories_set_updated_at,
--   create_revenue_category, archive_revenue_category,
--   financial_payments_team_revenue_category_fk,
--   financial_payments_team_revenue_category_idx, project_tasks_category_check.
-- `add column` de `financial_payments.revenue_category_id` e `add constraint` da
-- FK recaem sobre uma coluna toda-NULA recem-criada, entao nao ha linha a validar
-- no `add constraint` -- o gate G1 desta migration nao se aplica aqui.
-- ---------------------------------------------------------------------------

create table if not exists public.revenue_categories (
  id uuid primary key default gen_random_uuid(),
  team_id uuid not null default public.current_user_team_id()
    references public.teams (id) on delete restrict,
  owner_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
  updated_by uuid,
  name text not null check (pg_catalog.length(pg_catalog.btrim(name)) > 0),
  archived_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint revenue_categories_team_id_id_key unique (team_id, id)
);

-- Os dois indices reproduzem a decisao documentada de 0011:5309-5318 para
-- expense_categories e nao sao descuido. (1) O unico NAO e parcial: nome arquivado fica
-- queimado na equipe, porque a agregacao "receita por categoria" -- a razao de a tabela
-- existir -- precisa de um id por rotulo; reusar o nome criaria duas linhas "Consultoria"
-- com historicos diferentes e o relatorio passaria a soma-las ou dividi-las. O custo cai na
-- frase de create_revenue_category, nao no schema. (2) O de consulta usa lower(name) sem
-- btrim de proposito: ele atende um filtro parcial e nao precisa coincidir com a chave,
-- enquanto a chave de identidade nao pode ser derrotada por espaco em branco.
create unique index if not exists revenue_categories_team_name_key
  on public.revenue_categories (team_id, pg_catalog.lower(pg_catalog.btrim(name)));
create index if not exists revenue_categories_team_active_idx
  on public.revenue_categories (team_id, pg_catalog.lower(name)) where archived_at is null;

alter table public.revenue_categories enable row level security;
drop policy if exists revenue_categories_team_select on public.revenue_categories;
create policy revenue_categories_team_select on public.revenue_categories
  for select to authenticated using (public.is_team_member(team_id));

drop trigger if exists revenue_categories_00_stamp_team on public.revenue_categories;
create trigger revenue_categories_00_stamp_team before insert or update on public.revenue_categories
  for each row execute function public.stamp_team_columns();
drop trigger if exists revenue_categories_01_guard_team on public.revenue_categories;
create trigger revenue_categories_01_guard_team before update on public.revenue_categories
  for each row execute function public.guard_team_immutable();
-- `stamp_team_columns()` carimba `updated_by` mas nunca `updated_at` (0011:1147-1161); sem este
-- trigger o `archive_revenue_category` deixaria a linha com `updated_at` de criacao, que e o que a
-- UI de autoria e o backup da Task 9+ leem como ultima modificacao. `expense_categories` tem o
-- mesmo par (0009:173-175), e e esse estado final que a secao 8 promete espelhar.
drop trigger if exists revenue_categories_set_updated_at on public.revenue_categories;
create trigger revenue_categories_set_updated_at before update on public.revenue_categories
  for each row execute function public.set_updated_at();

-- Escrita direta do papel authenticated morre nos revokes abaixo: a gravacao
-- acontece so dentro das duas RPCs definer, do mesmo jeito que
-- `expense_categories` e select-only desde 0009:156-160 / 0011:1066.
revoke all on public.revenue_categories from public, anon, authenticated;
grant select on public.revenue_categories to authenticated;

create or replace function public.create_revenue_category(p_name text)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_owner uuid := auth.uid();
  v_team uuid := public.current_user_team_id();
  v_name text := pg_catalog.btrim(coalesce(p_name, ''));
  v_row public.revenue_categories;
begin
  if v_owner is null then raise exception 'Sessão autenticada necessária.' using errcode = '42501'; end if;
  if v_team is null then raise exception 'Equipe não ativa: crie sua equipe ou aceite um convite.' using errcode = '42501'; end if;
  if length(v_name) = 0 then
    raise exception 'Informe um nome de categoria não vazio.' using errcode = '22023';
  end if;
  -- DIVERGENCIA deliberada de create_expense_category (0011:2825), que e
  -- idempotente por nome e devolve a linha existente: aqui a duplicidade sobe
  -- erro, porque o contrato da Task 4 (harness t12) e a UI precisam
  -- distinguishing "criei" de "ja existia" em vez de receber uma linha arquivada
  -- calada. O teto de comprimento fica no mesmo lugar que em expense_categories:
  -- nenhum, so o btrim nao-vazio -- os Tasks 9 e 10 tratam nome de 61 caracteres
  -- como VALIDO (plano:5726, 5756, 6810), entao um cap de 60 aqui romperia o
  -- pacote de backup.
  -- O handler nao suaviza o contrato, so o texto: o 23505 e relancado com a mesma
  -- classe de erro, entao "ja existia" continua distinguivel de "criei". Sem ele, a
  -- UI mostraria o texto cru do Postgres (`duplicate key value violates unique
  -- constraint "revenue_categories_team_name_key"`), que alem de ilegivel nao passa
  -- no passthrough de src/lib/db.ts e viraria mensagem generica.
  begin
    insert into public.revenue_categories (owner_id, name) values (v_owner, v_name)
    returning * into v_row;
  exception when unique_violation then
    raise exception 'Já existe uma categoria de receita com esse nome. Escolha outro.'
      using errcode = '23505';
  end;
  return to_jsonb(v_row);
end;
$$;

create or replace function public.archive_revenue_category(p_id uuid)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_owner uuid := auth.uid();
  v_team uuid := public.current_user_team_id();
  v_row public.revenue_categories;
begin
  if v_owner is null then raise exception 'Sessão autenticada necessária.' using errcode = '42501'; end if;
  if v_team is null then raise exception 'Equipe não ativa: crie sua equipe ou aceite um convite.' using errcode = '42501'; end if;
  update public.revenue_categories set archived_at = coalesce(archived_at, now())
    where id = p_id and team_id = v_team
  returning * into v_row;
  if not found then raise exception 'Categoria de receita não encontrada.' using errcode = 'P0002'; end if;
  return to_jsonb(v_row);
end;
$$;

revoke all on function public.create_revenue_category(text) from public, anon, authenticated;
revoke all on function public.archive_revenue_category(uuid) from public, anon, authenticated;
grant execute on function public.create_revenue_category(text) to authenticated;
grant execute on function public.archive_revenue_category(uuid) to authenticated;

alter table public.financial_payments
  add column if not exists revenue_category_id uuid;
alter table public.financial_payments
  drop constraint if exists financial_payments_team_revenue_category_fk;
-- FK composta pela equipe: so amarra uma categoria da MESMA equipe, do mesmo modo
-- que os re-keys da Seção 6.5 de 0011. Sem a coluna team_id no par, um id
-- adivinhado de outra equipe passaria (o PK e so `id`).
alter table public.financial_payments
  add constraint financial_payments_team_revenue_category_fk
  foreign key (team_id, revenue_category_id)
  references public.revenue_categories (team_id, id) on delete restrict;
create index if not exists financial_payments_team_revenue_category_idx
  on public.financial_payments (team_id, revenue_category_id);

-- Categoria textual da tarefa: texto livre de ate 40 pontos de codigo, nao FK.
-- 40 e o mesmo teto do `projects.taskCategories` das preferencias
-- (src/types/settings.ts:97 e CHECK da 0013 Seção 4), entao o datalist da UI e a
-- constraint nunca discordam. Declara e amarra separado porque
-- `add column ... check` inline ganharia nome de sistema a cada reaplicacao.
-- `pg_catalog.length(text)` conta pontos de codigo, nao bytes: `length('ção')` = 3
-- (UTF-8 seriam 5 bytes), entao o teto de 40 e identico ao `category.length` do
-- validador JS e aceita acentos sem reduzir a cota visivel ao usuario.
alter table public.project_tasks
  add column if not exists category text;
alter table public.project_tasks
  drop constraint if exists project_tasks_category_check;
alter table public.project_tasks
  add constraint project_tasks_category_check
  check (category is null
         or (pg_catalog.length(category) between 1 and 40
             and pg_catalog.btrim(category) <> ''));

-- ---------------------------------------------------------------------------
-- 9. record_payment com categoria de receita. NAO reescreve record_payment: a
--    RPC canonica (0011 Seção 9) continua unica dona de validacao financeira,
--    locks, idempotencia, saldo, estornos e alocações. Esta e uma camada
--    aditiva que (a) delega, (b) so toca em `revenue_category_id` -- coluna nova,
--    que record_payment nao le nem escreve -- e (c) se a categoria for recusada,
--    a excecao reverte tambem o pagamento recem-criado, porque tudo roda na
--    mesma transacao da chamada. Replay idempotente sai antes de revalidar a
--    categoria: e o que preserva o comportamento canonico (pagar, arquivar a
--    categoria, repetir o mesmo `idempotency_key` continua devolvendo a linha e
--    nunca um 23514 novo).
-- ---------------------------------------------------------------------------

create or replace function public.record_payment_with_revenue_category(p_payload jsonb)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_owner uuid := auth.uid();
  v_team uuid := public.current_user_team_id();
  v_result jsonb;
  v_payment public.financial_payments;
  v_payment_id uuid;
  v_category_text text;
  v_category_id uuid;
begin
  if v_owner is null then raise exception 'Sessão autenticada necessária.' using errcode = '42501'; end if;
  if v_team is null then raise exception 'Equipe não ativa: crie sua equipe ou aceite um convite.' using errcode = '42501'; end if;
  if p_payload is null or jsonb_typeof(p_payload) <> 'object' then
    raise exception 'Dados do pagamento inválidos.' using errcode = '22023';
  end if;
  v_result := public.record_payment(p_payload);
  if (v_result ->> 'already_existed')::boolean then return v_result; end if;

  v_payment_id := (v_result ->> 'id')::uuid;
  v_category_text := nullif(pg_catalog.btrim(p_payload ->> 'revenue_category_id'), '');
  -- Categoria de receita so faz sentido em recebimento: `financial_payments` agrega receita como
  -- `case when type = 'receipt' then amount else -amount` (0011:2384), entao um estorno categoryzado
  -- entraria no total com o carimbo de uma categoria que ele nao e. `record_payment` ja validou
  -- `type in ('receipt','refund')` (0011:2588), entao aqui so falta recusar o par refund+categoria.
  if v_category_text is not null and p_payload ->> 'type' <> 'receipt' then
    raise exception 'Categoria de receita só vale para recebimento.' using errcode = '22023';
  end if;
  -- O cast `::uuid` cru levantaria 22P02 com a frase do Postgres; a regex entrega
  -- a frase do produto, igual à guarda de `idempotency_key` em record_payment
  -- (0011:2552).
  if v_category_text is not null and v_category_text !~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$' then
    raise exception 'Categoria de receita inválida ou inativa.' using errcode = '22023';
  end if;
  v_category_id := v_category_text::uuid;
  if v_category_id is not null and not exists (
    select 1 from public.revenue_categories
    where id = v_category_id and team_id = v_team and archived_at is null
  ) then
    raise exception 'Categoria de receita inválida ou inativa.' using errcode = '23514';
  end if;
  update public.financial_payments set revenue_category_id = v_category_id
    where id = v_payment_id and team_id = v_team
    returning * into v_payment;
  -- Salvaguarda nao testavel: `v_payment_id` acabou de nascer nesta transacao com o
  -- `team_id` carimbado pelo trigger (0011:1147-1161), entao `not found` e inalcacavel e
  -- nenhum caso do harness o exerce. Ela nao e a guarda de "paguei em outra equipe" -- essa
  -- morre antes, no `where id = v_contract_id and team_id = v_team` de record_payment (0011:2632).
  if not found then raise exception 'Pagamento não encontrado ou acesso negado.' using errcode = '42501'; end if;
  -- Merge por chave com a LINHA por cima: `v_result` e a resposta de record_payment (linha +
  -- `allocations` + `already_existed`), e so `to_jsonb(v_payment)` carries a categoria recem
  -- gravada. Construir o objeto com duas chaves fixas -- `to_jsonb(v_payment) ||
  -- jsonb_build_object('allocations', ..., 'already_existed', false)` -- funciona hoje, mas
  -- faria qualquer chave que uma migration futura acrescentar a resposta canonica sumir
  -- silenciosamente SO no caminho com categoria. Nenhuma coluna de financial_payments se chama
  -- `allocations` nem `already_existed` (0009:40-62), entao a linha vencer nao pode apagar as
  -- duas chaves da camada.
  return v_result || to_jsonb(v_payment);
end;
$$;

revoke all on function public.record_payment_with_revenue_category(jsonb) from public, anon, authenticated;
grant execute on function public.record_payment_with_revenue_category(jsonb) to authenticated;

-- ===========================================================================
-- Seção 10 -- Recálculo explícito de prioridades (Task 5, Step 5).
-- Divergência do modelo do plano, mesma regra da ruling T4-1: `leads` é tabela de negócio
-- pós-0011, então prévia e aplicação são escopadas por `team_id` da equipe ativa, não por
-- `owner_id`. Os thresholds continuam pessoais (`user_settings`). A equipe entra no token
-- para que uma prévia feita em uma equipe não seja confirmada em outra.
-- A aplicação exige a auditoria da 0015; sem ela, recusa com 42501 antes do UPDATE.
-- ===========================================================================
create or replace function public.opportunity_thresholds_valid(p_thresholds jsonb)
returns boolean
language plpgsql
immutable
security invoker
set search_path = ''
as $$
begin
  if p_thresholds is null or pg_catalog.jsonb_typeof(p_thresholds) <> 'object' then
    return false;
  end if;
  if not public.jsonb_object_has_exact_keys(p_thresholds, array['veryHigh','high','medium']) then
    return false;
  end if;
  if pg_catalog.jsonb_typeof(p_thresholds -> 'veryHigh') <> 'number'
    or pg_catalog.jsonb_typeof(p_thresholds -> 'high') <> 'number'
    or pg_catalog.jsonb_typeof(p_thresholds -> 'medium') <> 'number'
    or (p_thresholds ->> 'veryHigh') !~ '^[0-9]+$'
    or (p_thresholds ->> 'high') !~ '^[0-9]+$'
    or (p_thresholds ->> 'medium') !~ '^[0-9]+$' then
    return false;
  end if;
  if (p_thresholds ->> 'veryHigh')::numeric not between 1 and 100
    or (p_thresholds ->> 'high')::numeric not between 1 and 100
    or (p_thresholds ->> 'medium')::numeric not between 0 and 100 then
    return false;
  end if;
  if (p_thresholds ->> 'veryHigh')::int <= (p_thresholds ->> 'high')::int
    or (p_thresholds ->> 'high')::int <= (p_thresholds ->> 'medium')::int then
    return false;
  end if;
  return true;
end;
$$;

create or replace function public.opportunity_recalculation_token(
  p_owner uuid, p_team uuid, p_thresholds jsonb, p_version int
)
returns text
language sql
immutable
security invoker
set search_path = ''
as $$
  select pg_catalog.encode(pg_catalog.sha256(pg_catalog.convert_to(
    pg_catalog.jsonb_build_object(
      'owner', p_owner,
      'team', p_team,
      'thresholds', p_thresholds,
      'version', p_version
    )::text, 'UTF8')), 'hex');
$$;

create or replace function public.preview_opportunity_recalculation(p_thresholds jsonb)
returns jsonb
language plpgsql
stable
security invoker
set search_path = ''
as $$
declare
  v_owner uuid := auth.uid();
  v_team uuid := public.current_user_team_id();
  v_preferences jsonb;
  v_saved jsonb;
  v_canonical jsonb;
  v_version int;
  v_affected int;
  v_by_priority jsonb;
begin
  if v_owner is null then raise exception 'Sessão autenticada necessária.' using errcode = '42501'; end if;
  if v_team is null then raise exception 'Equipe não ativa: crie sua equipe ou aceite um convite.' using errcode = '42501'; end if;
  if not public.opportunity_thresholds_valid(p_thresholds) then
    raise exception 'Thresholds de recálculo inválidos.' using errcode = '22023';
  end if;
  select preferences into v_preferences from public.user_settings where owner_id = v_owner;
  if not found then raise exception 'Configurações não encontradas.' using errcode = '42501'; end if;
  v_saved := v_preferences -> 'commercial' -> 'scoringThresholds';
  if p_thresholds is distinct from v_saved then
    raise exception 'Thresholds diferem das configurações salvas.' using errcode = '22023';
  end if;
  v_version := (v_preferences ->> 'version')::int;
  v_canonical := pg_catalog.jsonb_build_object(
    'veryHigh', (p_thresholds ->> 'veryHigh')::int,
    'high', (p_thresholds ->> 'high')::int,
    'medium', (p_thresholds ->> 'medium')::int
  );
  select count(*)::int, coalesce(pg_catalog.jsonb_object_agg(new_priority, amount), pg_catalog.jsonb_build_object())
    into v_affected, v_by_priority
    from (
      select case
        when l.score >= (v_canonical ->> 'veryHigh')::int then 'muito_alta'
        when l.score >= (v_canonical ->> 'high')::int then 'alta'
        when l.score >= (v_canonical ->> 'medium')::int then 'media'
        else 'baixa' end as new_priority, count(*) as amount
      from public.leads l
      where l.team_id = v_team
        and l.priority is distinct from case
          when l.score >= (v_canonical ->> 'veryHigh')::int then 'muito_alta'
          when l.score >= (v_canonical ->> 'high')::int then 'alta'
          when l.score >= (v_canonical ->> 'medium')::int then 'media'
          else 'baixa' end
      group by 1
    ) ranked;
  return pg_catalog.jsonb_build_object(
    'affected', v_affected, 'by_priority', v_by_priority,
    'thresholds', v_canonical,
    'token', public.opportunity_recalculation_token(v_owner, v_team, v_canonical, v_version)
  );
end;
$$;

create or replace function public.recalculate_opportunity_priorities(p_thresholds jsonb, p_confirmation text)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_owner uuid := auth.uid();
  v_team uuid := public.current_user_team_id();
  v_preferences jsonb;
  v_saved jsonb;
  v_canonical jsonb;
  v_version int;
  v_token text;
  v_updated int;
begin
  if v_owner is null then raise exception 'Sessão autenticada necessária.' using errcode = '42501'; end if;
  if v_team is null then raise exception 'Equipe não ativa: crie sua equipe ou aceite um convite.' using errcode = '42501'; end if;
  if not public.opportunity_thresholds_valid(p_thresholds) then
    raise exception 'Thresholds de recálculo inválidos.' using errcode = '22023';
  end if;
  if p_confirmation is null or p_confirmation !~ '^RECALCULAR:[0-9a-f]{64}$' then
    raise exception 'Confirmação inválida.' using errcode = '22023';
  end if;
  select preferences into v_preferences from public.user_settings where owner_id = v_owner for update;
  if not found then raise exception 'Configurações não encontradas.' using errcode = '42501'; end if;
  v_saved := v_preferences -> 'commercial' -> 'scoringThresholds';
  if p_thresholds is distinct from v_saved then
    raise exception 'Thresholds diferem das configurações salvas.' using errcode = '22023';
  end if;
  v_version := (v_preferences ->> 'version')::int;
  v_canonical := pg_catalog.jsonb_build_object(
    'veryHigh', (p_thresholds ->> 'veryHigh')::int,
    'high', (p_thresholds ->> 'high')::int,
    'medium', (p_thresholds ->> 'medium')::int
  );
  v_token := public.opportunity_recalculation_token(v_owner, v_team, v_canonical, v_version);
  if p_confirmation is distinct from ('RECALCULAR:' || v_token) then
    raise exception 'Confirmação inválida.' using errcode = '22023';
  end if;
  if pg_catalog.to_regprocedure('public.write_audit_event(uuid,uuid,text,text,text,jsonb)') is null then
    raise exception 'Auditoria 0015 é obrigatória antes do recálculo.' using errcode = '42501';
  end if;
  update public.leads set priority = case
    when score >= (v_canonical ->> 'veryHigh')::int then 'muito_alta'
    when score >= (v_canonical ->> 'high')::int then 'alta'
    when score >= (v_canonical ->> 'medium')::int then 'media'
    else 'baixa' end
    where team_id = v_team
      and priority is distinct from case
        when score >= (v_canonical ->> 'veryHigh')::int then 'muito_alta'
        when score >= (v_canonical ->> 'high')::int then 'alta'
        when score >= (v_canonical ->> 'medium')::int then 'media'
        else 'baixa' end;
  get diagnostics v_updated = row_count;
  perform public.write_audit_event(v_owner, v_owner, 'opportunities.recalculated', 'lead', v_owner::text,
    pg_catalog.jsonb_build_object('count', v_updated, 'version', v_version));
  return pg_catalog.jsonb_build_object('updated', v_updated);
end;
$$;

revoke all on function public.opportunity_thresholds_valid(jsonb) from public, anon, authenticated;
revoke all on function public.opportunity_recalculation_token(uuid,uuid,jsonb,int) from public, anon, authenticated;
revoke all on function public.preview_opportunity_recalculation(jsonb) from public, anon, authenticated;
revoke all on function public.recalculate_opportunity_priorities(jsonb,text) from public, anon, authenticated;
grant execute on function public.opportunity_thresholds_valid(jsonb) to authenticated;
grant execute on function public.opportunity_recalculation_token(uuid,uuid,jsonb,int) to authenticated;
grant execute on function public.preview_opportunity_recalculation(jsonb) to authenticated;
grant execute on function public.recalculate_opportunity_priorities(jsonb,text) to authenticated;

commit;
