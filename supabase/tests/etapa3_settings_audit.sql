-- supabase/tests/etapa3_settings_audit.sql
begin;
insert into auth.users (id, email) values
  ('00000000-0000-4000-8000-000000000011', 'etapa3-settings-audit-owner@example.test'),
  ('00000000-0000-4000-8000-000000000012', 'etapa3-settings-audit-other@example.test');
select set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000012', true);
select public.create_own_team('Equipe alheia');
insert into public.leads (id, owner_id, name, score, priority) values
  ('00000000-0000-4000-8000-000000000105', '00000000-0000-4000-8000-000000000012', 'Lead de outra equipe', 100, 'baixa');
select set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000011', true);
select public.create_own_team('Equipe auditada');
insert into public.leads (id, owner_id, name, score, priority) values
  ('00000000-0000-4000-8000-000000000101', '00000000-0000-4000-8000-000000000011', 'Muito alta', 85, 'baixa'),
  ('00000000-0000-4000-8000-000000000102', '00000000-0000-4000-8000-000000000011', 'Alta antiga', 65, 'muito_alta'),
  ('00000000-0000-4000-8000-000000000103', '00000000-0000-4000-8000-000000000011', 'Baixa antiga', 30, 'alta'),
  ('00000000-0000-4000-8000-000000000104', '00000000-0000-4000-8000-000000000011', 'Média antiga', 55, 'media');
set local role authenticated;
do $$
declare
  v_owner uuid := '00000000-0000-4000-8000-000000000011';
  v_preferences jsonb := public.default_user_preferences();
  v_payload jsonb;
  v_old_thresholds jsonb;
  v_new_thresholds jsonb;
  v_preview jsonb;
  v_result jsonb;
  v_count int;
begin
  if pg_catalog.to_regprocedure('public.write_audit_event(uuid,uuid,text,text,text,jsonb)') is null then
    raise exception 'Execute 0013 -> 0014 -> 0015 antes do teste auditado de settings.';
  end if;
  perform set_config('request.jwt.claim.sub', v_owner::text, true);
  v_payload := jsonb_build_object(
    'service_prices', jsonb_build_object('site', 1200.50, 'landing', 750, 'cardapio', null, 'catalogo', 0, 'outros', 0),
    'whatsapp_template', 'Olá!', 'preferences', v_preferences);
  perform public.save_configuration('Ana Auditada', v_payload);

  -- Asserções de auditoria pertencem exclusivamente a este harness posterior a 0015.
  select count(*) into v_count from public.audit_events
    where owner_id = v_owner and actor_id = v_owner and action = 'user_settings.created'
      and entity_type = 'user_settings' and entity_id = v_owner::text
      and metadata = jsonb_build_object('settings_version', 1)::jsonb;
  if v_count <> 1 then raise exception 'Trigger 0015 não registrou exatamente um user_settings.created.'; end if;

  v_old_thresholds := v_preferences -> 'commercial' -> 'scoringThresholds';
  v_preview := public.preview_opportunity_recalculation(v_old_thresholds);
  if (v_preview ->> 'affected')::int <> 3
    or v_preview -> 'by_priority' is distinct from jsonb_build_object('muito_alta', 1, 'alta', 1, 'baixa', 1) then
    raise exception 'Prévia não calculou a distribuição real dos leads afetados.';
  end if;

  v_new_thresholds := jsonb_build_object('veryHigh', 70, 'high', 50, 'medium', 20);
  v_preferences := jsonb_set(v_preferences, '{commercial,scoringThresholds}', v_new_thresholds);
  perform public.save_configuration('Ana Auditada', v_payload || jsonb_build_object('preferences', v_preferences));
  begin
    perform public.recalculate_opportunity_priorities(v_old_thresholds,
      'RECALCULAR:' || (v_preview ->> 'token'));
    raise exception 'Recálculo aceitou prévia após settings alterado.';
  exception when invalid_parameter_value then null;
  end;
  if not exists (select 1 from public.leads where id = '00000000-0000-4000-8000-000000000101' and priority = 'baixa') then
    raise exception 'Recálculo rejeitado alterou leads.';
  end if;
  select count(*) into v_count from public.audit_events
    where owner_id = v_owner and action = 'opportunities.recalculated';
  if v_count <> 0 then raise exception 'Recálculo rejeitado gerou auditoria.'; end if;

  v_preview := public.preview_opportunity_recalculation(v_new_thresholds);
  if (v_preview ->> 'affected')::int <> 4
    or v_preview -> 'by_priority' is distinct from jsonb_build_object('muito_alta', 1, 'alta', 2, 'media', 1) then
    raise exception 'Nova prévia não refletiu os thresholds salvos.';
  end if;
  begin
    perform public.recalculate_opportunity_priorities(v_new_thresholds, 'RECALCULAR');
    raise exception 'Recálculo aceitou confirmação sem token.';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform public.recalculate_opportunity_priorities(v_new_thresholds, null);
    raise exception 'Recálculo aceitou confirmação nula.';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform public.recalculate_opportunity_priorities(v_new_thresholds,
      'RECALCULAR:' || repeat('0', 64));
    raise exception 'Recálculo aceitou token inválido.';
  exception when invalid_parameter_value then null;
  end;
  if not exists (select 1 from public.leads where id = '00000000-0000-4000-8000-000000000101' and priority = 'baixa') then
    raise exception 'Token inválido alterou leads.';
  end if;
  select count(*) into v_count from public.audit_events
    where owner_id = v_owner and action = 'opportunities.recalculated';
  if v_count <> 0 then raise exception 'Confirmação inválida gerou auditoria.'; end if;

  v_result := public.recalculate_opportunity_priorities(v_new_thresholds,
    'RECALCULAR:' || (v_preview ->> 'token'));
  if (v_result ->> 'updated')::int <> 4 then raise exception 'Fluxo válido não atualizou somente os quatro leads afetados.'; end if;
  if not exists (select 1 from public.leads where id = '00000000-0000-4000-8000-000000000101' and priority = 'muito_alta')
    or not exists (select 1 from public.leads where id = '00000000-0000-4000-8000-000000000102' and priority = 'alta')
    or not exists (select 1 from public.leads where id = '00000000-0000-4000-8000-000000000103' and priority = 'media')
    or not exists (select 1 from public.leads where id = '00000000-0000-4000-8000-000000000104' and priority = 'alta') then
    raise exception 'Fluxo válido não preservou os códigos canônicos de prioridade.';
  end if;
  select count(*) into v_count from public.audit_events
    where owner_id = v_owner and actor_id = v_owner and action = 'opportunities.recalculated'
      and entity_type = 'lead' and entity_id = v_owner::text
      and metadata = jsonb_build_object('count', 4, 'version', 1)::jsonb;
  if v_count <> 1 then raise exception 'Auditoria mínima do recálculo ausente ou duplicada.'; end if;
  select count(*) into v_count from public.audit_events
    where owner_id = v_owner and actor_id = v_owner and action = 'user_settings.updated'
      and entity_type = 'user_settings' and entity_id = v_owner::text
      and metadata = jsonb_build_object('settings_version', 1)::jsonb;
  if v_count <> 1 then raise exception 'Trigger 0015 não registrou exatamente um user_settings.updated.'; end if;
  select count(*) into v_count from public.audit_events
    where owner_id = v_owner and entity_type = 'user_settings';
  if v_count <> 2 then raise exception 'Cada salvamento deve gerar somente um evento do trigger 0015, sem duplicação.'; end if;
  select count(*) into v_count from public.audit_events
    where owner_id = v_owner and action = 'settings.updated';
  if v_count <> 0 then raise exception 'Auditoria manual settings.updated não deve existir.'; end if;
end
$$;
rollback;
