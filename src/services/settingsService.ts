import { requireSupabase, throwDbError } from '../lib/db'
import {
  DEFAULT_SETTINGS, type ServicePrices, type UserPreferences, type UserSettings,
} from '../types/settings'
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
