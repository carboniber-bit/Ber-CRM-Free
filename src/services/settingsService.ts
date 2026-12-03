import { requireSupabase, throwDbError } from '../lib/db'
import {
  DEFAULT_SETTINGS, type ServicePrices, type UserPreferences, type UserSettings,
} from '../types/settings'
import type { ScoringThresholds } from '../lib/opportunity'
import { applyServicePriceReferences, defaultPreferences, validatePreferences } from '../lib/preferences'

function objectData<T>(data: unknown, message: string): T {
  const value = Array.isArray(data) ? data[0] : data
  if (!value || typeof value !== 'object' || Array.isArray(value)) throw new Error(message)
  return value as T
}

async function ownerId(): Promise<string> {
  const client = requireSupabase()
  const { data, error } = await client.auth.getUser()
  if (error) throw new Error('Não foi possível validar sua sessão. Entre novamente.')
  const id = data.user?.id
  if (!id) throw new Error('Sua sessão expirou. Entre novamente.')
  return id
}

export async function getSettings(): Promise<UserSettings> {
  const id = await ownerId()
  const { data, error } = await requireSupabase().from('user_settings').select('*').eq('owner_id', id).maybeSingle()
  throwDbError(error)
  if (!data) {
    return {
      owner_id: id,
      service_prices: { ...DEFAULT_SETTINGS.service_prices },
      whatsapp_template: DEFAULT_SETTINGS.whatsapp_template,
      preferences: defaultPreferences(),
    }
  }
  const row = data as UserSettings
  const validation = validatePreferences(row.preferences)
  if (!validation.ok) throw new Error('Preferências salvas são inválidas. Atualize as migrations.')
  return { ...row, preferences: validation.value }
}

export async function getProfileName(): Promise<string> {
  const id = await ownerId()
  const { data, error } = await requireSupabase().from('profiles').select('full_name').eq('id', id).maybeSingle()
  throwDbError(error)
  return data?.full_name ?? ''
}

export async function updateProfileName(fullName: string): Promise<void> {
  const id = await ownerId()
  const { error } = await requireSupabase().from('profiles').update({ full_name: fullName.trim() }).eq('id', id)
  throwDbError(error)
}

/**
 * Via estreita: escreve só as settings pela RPC `save_user_settings` e não toca no
 * perfil. ATENÇÃO: o payload leva `defaultPreferences()`, então um cliente que já
 * salvou preferências personalizadas perde essas edições ao passar por aqui. A tela
 * de Configurações pré-Task 6 é a única chamada viva e ela só conhece preços e
 * template; a via atômica (perfil + settings + preferências) é `saveConfiguration`,
 * que substitui este wrapper quando a Task 6 chegar.
 */
export async function saveSettings(
  prices: ServicePrices,
  whatsappTemplate: string,
): Promise<UserSettings> {
  const preferences = applyServicePriceReferences(defaultPreferences(), prices)
  return saveConfiguration('', prices, whatsappTemplate, preferences, false)
}

export async function saveConfiguration(
  fullName: string,
  prices: ServicePrices,
  whatsappTemplate: string,
  preferences: UserPreferences,
  saveProfile = true,
): Promise<UserSettings> {
  const validation = validatePreferences(preferences)
  if (!validation.ok) throw new Error(validation.errors.join(' '))
  // O teto do dinheiro mora num lugar só dos dois lados do contrato:
  // `applyServicePriceReferences` chama `parseMoneyInput`, que devolve null acima de
  // MAX_MONEY_CENTS (src/lib/money.ts:36) e exige a ida e volta dos centavos
  // (src/lib/preferences.ts:201). Um preço que passasse aqui mas não a
  // `^[0-9]{1,12}(\.[0-9]{1,2})?$` de supabase/migrations/0013_etapa3_settings.sql
  // chegaria como 22023 e o usuário leria a frase genérica de src/lib/db.ts:49.
  const normalized = applyServicePriceReferences(validation.value, prices)
  const { data, error } = await requireSupabase().rpc(
    saveProfile ? 'save_configuration' : 'save_user_settings',
    saveProfile
      ? { p_full_name: fullName.trim(), p_payload: { service_prices: prices, whatsapp_template: whatsappTemplate, preferences: normalized } }
      : { p_payload: { service_prices: prices, whatsapp_template: whatsappTemplate, preferences: normalized } },
  )
  throwDbError(error)
  const row = objectData<UserSettings>(data, 'Não foi possível salvar as configurações.')
  const saved = validatePreferences(row.preferences)
  if (!saved.ok) throw new Error('Resposta inválida ao salvar as configurações.')
  return { ...row, preferences: saved.value }
}

const OPPORTUNITY_PRIORITIES = ['muito_alta', 'alta', 'media', 'baixa'] as const

function validThresholds(value: unknown): value is ScoringThresholds {
  if (!value || typeof value !== 'object' || Array.isArray(value)) return false
  const thresholds = value as Record<string, unknown>
  const keys = Object.keys(thresholds)
  if (keys.length !== 3
    || !Object.hasOwn(thresholds, 'veryHigh')
    || !Object.hasOwn(thresholds, 'high')
    || !Object.hasOwn(thresholds, 'medium')) return false
  const { veryHigh, high, medium } = thresholds
  return typeof veryHigh === 'number' && Number.isSafeInteger(veryHigh) && veryHigh >= 1 && veryHigh <= 100
    && typeof high === 'number' && Number.isSafeInteger(high) && high >= 1 && high <= 100
    && typeof medium === 'number' && Number.isSafeInteger(medium) && medium >= 0 && medium <= 100
    && veryHigh > high && high > medium
}

function sameThresholds(left: ScoringThresholds, right: ScoringThresholds): boolean {
  return left.veryHigh === right.veryHigh && left.high === right.high && left.medium === right.medium
}

function validByPriority(value: unknown, affected: number): value is Record<string, number> {
  if (!value || typeof value !== 'object' || Array.isArray(value)) return false
  const entries = Object.entries(value)
  return entries.every(([priority, count]) =>
    (OPPORTUNITY_PRIORITIES as readonly string[]).includes(priority)
    && typeof count === 'number' && Number.isSafeInteger(count) && count >= 0)
    && entries.reduce((total, [, count]) => total + (count as number), 0) === affected
}

export interface OpportunityRecalculationPreview {
  affected: number
  byPriority: Record<string, number>
  thresholds: ScoringThresholds
  token: string
}

function parseOpportunityRecalculationPreview(
  data: unknown,
  expectedThresholds: ScoringThresholds,
): OpportunityRecalculationPreview {
  const row = objectData<Record<string, unknown>>(data, 'Prévia de recálculo inválida.')
  const thresholds = row.thresholds
  const byPriority = row.by_priority
  if (typeof row.affected !== 'number' || !Number.isSafeInteger(row.affected) || row.affected < 0
    || !validThresholds(thresholds) || !sameThresholds(thresholds, expectedThresholds)
    || !validByPriority(byPriority, row.affected)
    || typeof row.token !== 'string' || !/^[0-9a-f]{64}$/.test(row.token)) {
    throw new Error('Prévia de recálculo inválida.')
  }
  return {
    affected: row.affected,
    byPriority,
    thresholds: { veryHigh: thresholds.veryHigh, high: thresholds.high, medium: thresholds.medium },
    token: row.token,
  }
}

export async function previewOpportunityRecalculation(): Promise<OpportunityRecalculationPreview> {
  const settings = await getSettings()
  const thresholds = settings.preferences.commercial.scoringThresholds
  if (!validThresholds(thresholds)) throw new Error('Prévia de recálculo inválida.')
  const { data, error } = await requireSupabase().rpc('preview_opportunity_recalculation', {
    p_thresholds: thresholds,
  })
  throwDbError(error)
  return parseOpportunityRecalculationPreview(data, thresholds)
}

export async function confirmOpportunityRecalculation(
  preview: OpportunityRecalculationPreview,
): Promise<number> {
  if (!preview || typeof preview.token !== 'string' || !/^[0-9a-f]{64}$/.test(preview.token)) {
    throw new Error('Token da prévia inválido.')
  }
  if (!validThresholds(preview.thresholds)
    || typeof preview.affected !== 'number' || !Number.isSafeInteger(preview.affected) || preview.affected < 0
    || !validByPriority(preview.byPriority, preview.affected)) {
    throw new Error('Prévia de recálculo inválida.')
  }
  const { data, error } = await requireSupabase().rpc('recalculate_opportunity_priorities', {
    p_thresholds: preview.thresholds,
    p_confirmation: `RECALCULAR:${preview.token}`,
  })
  throwDbError(error)
  const row = objectData<{ updated: number }>(data, 'Resposta inválida do recálculo.')
  if (!Number.isSafeInteger(row.updated) || row.updated < 0) throw new Error('Resposta inválida do recálculo.')
  return row.updated
}
