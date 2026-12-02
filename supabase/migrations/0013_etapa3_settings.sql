-- supabase/migrations/0013_etapa3_settings.sql
-- Etapa 3 · WP Configurações e Backup · Task 3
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
--   G2  `pg_catalog.normalize(text, NFC)` (usado por preferences_text_trimmed)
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
    pg_catalog.normalize(p_value, NFC),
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
      or case
        -- JSON null e um valor de referencia valido; nao entra no ramo numerico.
        when v_service -> 'referenceValueCents' = 'null'::jsonb then false
        when jsonb_typeof(v_service -> 'referenceValueCents') = 'number'
          and (v_service ->> 'referenceValueCents') ~ '^[0-9]+$'
          then (v_service ->> 'referenceValueCents')::numeric > 99999999999999
        else true end then return false;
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

commit;
