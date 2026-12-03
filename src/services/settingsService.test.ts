import type { SupabaseClient } from '@supabase/supabase-js'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { requireSupabase } from '../lib/db'
import { DEFAULT_PREFERENCES, DEFAULT_SETTINGS, type UserPreferences, type UserSettings } from '../types/settings'
import {
  confirmOpportunityRecalculation, getProfileName, getSettings, previewOpportunityRecalculation, saveConfiguration, saveSettings, updateProfileName,
  type OpportunityRecalculationPreview,
} from './settingsService'
import type { ScoringThresholds } from '../lib/opportunity'

vi.mock('../lib/db', async (importOriginal) => {
  const actual = await importOriginal<typeof import('../lib/db')>()
  return { ...actual, requireSupabase: vi.fn() }
})

const userId = '00000000-0000-0000-0000-000000000201'
const getUser = vi.fn()
const from = vi.fn()
const select = vi.fn()
const readEq = vi.fn()
const maybeSingle = vi.fn()
const update = vi.fn()
const updateEq = vi.fn()
// `upsert` era o caminho antigo de escrita do cliente (0002 sem CHECK). Ele continua
// no mock de propósito: os testes de gravação afirmam que ele NÃO é chamado, que é
// exatamente o que a 0013 vem trocar (revogação de insert/update/delete).
const upsert = vi.fn()

let consoleError: ReturnType<typeof vi.spyOn>
let consoleWarn: ReturnType<typeof vi.spyOn>

beforeEach(() => {
  vi.clearAllMocks()
  consoleError = vi.spyOn(console, 'error')
  consoleWarn = vi.spyOn(console, 'warn')
  getUser.mockResolvedValue({ data: { user: { id: userId } }, error: null })
  from.mockReturnValue({ select, update, upsert })
  select.mockReturnValue({ eq: readEq })
  readEq.mockReturnValue({ maybeSingle })
  maybeSingle.mockResolvedValue({ data: { full_name: 'Ana Lima' }, error: null })
  update.mockReturnValue({ eq: updateEq })
  updateEq.mockResolvedValue({ data: null, error: null })
  vi.mocked(requireSupabase).mockReturnValue({ auth: { getUser }, from } as unknown as SupabaseClient)
})

afterEach(() => {
  expect(consoleError).not.toHaveBeenCalled()
  expect(consoleWarn).not.toHaveBeenCalled()
  consoleError.mockRestore()
  consoleWarn.mockRestore()
})

describe('getProfileName', () => {
  it('lê somente full_name do perfil do usuário autenticado', async () => {
    await expect(getProfileName()).resolves.toBe('Ana Lima')

    expect(from).toHaveBeenCalledWith('profiles')
    expect(select).toHaveBeenCalledWith('full_name')
    expect(readEq).toHaveBeenCalledWith('id', userId)
    expect(maybeSingle).toHaveBeenCalledTimes(1)
  })

  it('retorna nome neutro quando full_name é nulo', async () => {
    maybeSingle.mockResolvedValue({ data: { full_name: null }, error: null })

    await expect(getProfileName()).resolves.toBe('')
  })

  it('retorna nome neutro quando o perfil ainda não existe', async () => {
    maybeSingle.mockResolvedValue({ data: null, error: null })

    await expect(getProfileName()).resolves.toBe('')
  })

  it('não consulta profiles sem usuário autenticado', async () => {
    getUser.mockResolvedValue({ data: { user: null }, error: null })

    await expect(getProfileName()).rejects.toThrow('Sua sessão expirou. Entre novamente.')
    expect(from).not.toHaveBeenCalled()
  })

  it('trata falha de autenticação como sessão inválida', async () => {
    getUser.mockResolvedValue({ data: { user: null }, error: { message: 'JWT expirado' } })

    await expect(getProfileName()).rejects.toThrow('Não foi possível validar sua sessão. Entre novamente.')
    expect(from).not.toHaveBeenCalled()
  })

  it('propaga erro de banco traduzido na leitura do perfil', async () => {
    maybeSingle.mockResolvedValue({ data: null, error: { message: 'permission denied' } })

    await expect(getProfileName()).rejects.toThrow(
      'Sem permissão no banco. Verifique se a migration foi executada (grants/RLS).',
    )
  })
})

describe('updateProfileName', () => {
  it('atualiza full_name somente no perfil do usuário autenticado', async () => {
    await expect(updateProfileName('Ana Silva')).resolves.toBeUndefined()

    expect(from).toHaveBeenCalledWith('profiles')
    expect(update).toHaveBeenCalledWith({ full_name: 'Ana Silva' })
    expect(updateEq).toHaveBeenCalledWith('id', userId)
  })

  it('não atualiza profiles sem usuário autenticado', async () => {
    getUser.mockResolvedValue({ data: { user: null }, error: null })

    // Mesma frase do guard de sessão usado por getProfileName/getSettings: a 0013
    // passa a resolver o dono dentro da RPC, então o cliente tem UM guard de sessão.
    await expect(updateProfileName('Ana Silva')).rejects.toThrow('Sua sessão expirou. Entre novamente.')
    expect(from).not.toHaveBeenCalled()
  })

  it('propaga erro de banco traduzido na atualização do perfil', async () => {
    updateEq.mockResolvedValue({ data: null, error: { message: 'row-level security' } })

    await expect(updateProfileName('Ana Silva')).rejects.toThrow(
      'Acesso negado pelas regras de segurança (RLS).',
    )
  })
})

describe('getSettings e saveConfiguration', () => {
  const rpc = vi.fn()
  const settings: UserSettings = {
    owner_id: userId,
    service_prices: { ...DEFAULT_SETTINGS.service_prices },
    whatsapp_template: '',
    preferences: structuredClone(DEFAULT_PREFERENCES),
  }

  beforeEach(() => {
    rpc.mockReset()
    vi.mocked(requireSupabase).mockReturnValue({
      auth: { getUser }, from, rpc,
    } as unknown as SupabaseClient)
  })

  it('devolve defaults versionados quando não há linha', async () => {
    maybeSingle.mockResolvedValue({ data: null, error: null })
    const result = await getSettings()

    expect(result.preferences.version).toBe(1)
    expect(result.service_prices.site).toBe(0)
    expect(readEq).toHaveBeenCalledWith('owner_id', userId)
    expect(rpc).not.toHaveBeenCalled()
    expect(upsert).not.toHaveBeenCalled()
  })

  it('não vaza a referência do default entre chamadas', async () => {
    maybeSingle.mockResolvedValue({ data: null, error: null })
    const first = await getSettings()
    first.preferences.ui.itemsPerPage = 50
    const second = await getSettings()

    expect(second.preferences.ui.itemsPerPage).toBe(DEFAULT_PREFERENCES.ui.itemsPerPage)
  })

  it('valida e clona as preferences vindas da linha', async () => {
    const row = { ...settings, preferences: structuredClone(DEFAULT_PREFERENCES) }
    maybeSingle.mockResolvedValue({ data: row, error: null })
    const result = await getSettings()

    expect(result.preferences).toEqual(DEFAULT_PREFERENCES)
    expect(result.preferences).not.toBe(row.preferences)
  })

  it('recusa linha cujas preferences não passam no validador', async () => {
    maybeSingle.mockResolvedValue({
      data: {
        ...settings,
        preferences: { ...DEFAULT_PREFERENCES, ui: { ...DEFAULT_PREFERENCES.ui, itemsPerPage: 15 } },
      },
      error: null,
    })

    await expect(getSettings()).rejects.toThrow('Preferências salvas são inválidas. Atualize as migrations.')
  })

  it('salva perfil e settings em uma única RPC', async () => {
    rpc.mockResolvedValue({ data: { ...settings, preferences: settings.preferences }, error: null })
    const result = await saveConfiguration(
      ' Ana Silva ', settings.service_prices, settings.whatsapp_template, settings.preferences,
    )

    expect(rpc).toHaveBeenCalledWith('save_configuration', {
      p_full_name: 'Ana Silva',
      p_payload: {
        service_prices: settings.service_prices,
        whatsapp_template: settings.whatsapp_template,
        preferences: expect.objectContaining({ version: 1 }),
      },
    })
    expect(result.owner_id).toBe(userId)
    expect(upsert).not.toHaveBeenCalled()
    expect(update).not.toHaveBeenCalled()
  })

  it('rejeita preferências inválidas antes da RPC', async () => {
    await expect(saveConfiguration('Ana', settings.service_prices, '', {
      ...settings.preferences, ui: { ...settings.preferences.ui, itemsPerPage: 15 },
    })).rejects.toThrow('Itens por página inválido.')
    expect(rpc).not.toHaveBeenCalled()
  })

  it('valida a resposta da RPC antes de entregar', async () => {
    rpc.mockResolvedValue({
      data: { ...settings, preferences: { ...DEFAULT_PREFERENCES, version: 2 } },
      error: null,
    })

    await expect(saveConfiguration('Ana', settings.service_prices, '', settings.preferences))
      .rejects.toThrow('Resposta inválida ao salvar as configurações.')
  })

  it('trata resposta vazia ou em lista da RPC como falha de salvamento', async () => {
    rpc.mockResolvedValue({ data: null, error: null })
    await expect(saveConfiguration('Ana', settings.service_prices, '', settings.preferences))
      .rejects.toThrow('Não foi possível salvar as configurações.')

    rpc.mockResolvedValue({ data: [], error: null })
    await expect(saveConfiguration('Ana', settings.service_prices, '', settings.preferences))
      .rejects.toThrow('Não foi possível salvar as configurações.')
  })

  it('propaga o erro do banco traduzido pela RPC', async () => {
    rpc.mockResolvedValue({ data: null, error: { message: 'permission denied for function save_configuration' } })

    await expect(saveConfiguration('Ana', settings.service_prices, '', settings.preferences))
      .rejects.toThrow('Sem permissão no banco. Verifique se a migration foi executada (grants/RLS).')
  })

  it('rota saveSettings para a RPC save_user_settings sem escolher owner_id', async () => {
    rpc.mockResolvedValue({ data: { ...settings }, error: null })
    const prices = { site: 1200, landing: 750, cardapio: 900, catalogo: 1400, outros: 300 }

    await saveSettings(prices, 'Olá!')

    expect(rpc).toHaveBeenCalledWith('save_user_settings', {
      p_payload: {
        service_prices: prices,
        whatsapp_template: 'Olá!',
        preferences: expect.objectContaining({ version: 1 }),
      },
    })
    expect(from).not.toHaveBeenCalled()
    expect(upsert).not.toHaveBeenCalled()
    // O dono vem do auth.uid() dentro da função definer; o cliente não consulta sessão
    // nem manda owner_id quando a gravação é só de settings.
    expect(getUser).not.toHaveBeenCalled()
  })

  it('converte os preços em reais para centavos por serviço antes de gravar', async () => {
    rpc.mockResolvedValue({ data: { ...settings }, error: null })

    await saveSettings({ site: 1200.5, landing: 750, cardapio: 0, catalogo: 0, outros: 0 }, 'x')

    const call = rpc.mock.calls[0]?.[1] as { p_payload: { preferences: UserPreferences } }
    expect(call.p_payload.preferences.company.services.map((service) => service.referenceValueCents))
      .toEqual([120050, 75000, 0, 0, 0])
  })

  it('recusa preço que não volta na ida e volta dos centavos', async () => {
    // '1.001' é lido como milhar brasileira (src/lib/money.ts:17) e viraria 1001 reais.
    await expect(saveSettings({ ...DEFAULT_SETTINGS.service_prices, site: 1.001 }, 'x'))
      .rejects.toThrow('Preço de serviço inválido.')
    expect(rpc).not.toHaveBeenCalled()
  })

  it('recusa preço acima do teto de dinheiro', async () => {
    // parseMoneyInput devolve null acima de MAX_MONEY_CENTS (src/lib/money.ts:36),
    // então o teto do TS é o mesmo `^[0-9]{1,12}(\.[0-9]{1,2})?$` da CHECK da 0013.
    await expect(saveSettings({ ...DEFAULT_SETTINGS.service_prices, site: 1_000_000_000_000 }, 'x'))
      .rejects.toThrow('Preço de serviço inválido.')
    expect(rpc).not.toHaveBeenCalled()
  })
})

describe('recálculo de oportunidades com prévia canônica', () => {
  const rpc = vi.fn()
  const thresholds: ScoringThresholds = { veryHigh: 80, high: 60, medium: 40 }
  const token = 'a'.repeat(64)
  const preferences = structuredClone(DEFAULT_PREFERENCES)
  preferences.commercial.scoringThresholds = thresholds
  const settings: UserSettings = {
    owner_id: userId,
    service_prices: { ...DEFAULT_SETTINGS.service_prices },
    whatsapp_template: '',
    preferences,
  }
  const rawPreview = {
    affected: 3,
    by_priority: { muito_alta: 1, alta: 2 },
    thresholds,
    token,
  }
  const preview: OpportunityRecalculationPreview = {
    affected: 3,
    byPriority: { muito_alta: 1, alta: 2 },
    thresholds,
    token,
  }

  beforeEach(() => {
    rpc.mockReset()
    maybeSingle.mockResolvedValue({ data: settings, error: null })
    vi.mocked(requireSupabase).mockReturnValue({ auth: { getUser }, from, rpc } as unknown as SupabaseClient)
  })

  it('chama a RPC real com os thresholds salvos e converte by_priority para byPriority', async () => {
    rpc.mockResolvedValue({ data: rawPreview, error: null })

    await expect(previewOpportunityRecalculation()).resolves.toEqual(preview)
    expect(rpc).toHaveBeenCalledWith('preview_opportunity_recalculation', { p_thresholds: thresholds })
  })

  it.each([
    ['affected', { ...rawPreview, affected: 1.5 }],
    ['by_priority', { ...rawPreview, by_priority: [] }],
    ['thresholds', { ...rawPreview, thresholds: { veryHigh: 80, high: 80, medium: 40 } }],
    ['token', { ...rawPreview, token: 'A'.repeat(64) }],
  ])('rejeita prévia com %s inválido', async (_field, payload) => {
    rpc.mockResolvedValue({ data: payload, error: null })

    await expect(previewOpportunityRecalculation()).rejects.toThrow('Prévia de recálculo inválida.')
  })

  it('confirma usando exatamente thresholds e token da prévia', async () => {
    rpc.mockResolvedValue({ data: { updated: 3 }, error: null })

    await expect(confirmOpportunityRecalculation(preview)).resolves.toBe(3)
    expect(rpc).toHaveBeenCalledWith('recalculate_opportunity_priorities', {
      p_thresholds: preview.thresholds,
      p_confirmation: `RECALCULAR:${preview.token}`,
    })
  })

  it('não chama a escrita quando o token da prévia é inválido', async () => {
    await expect(confirmOpportunityRecalculation({ ...preview, token: 'invalido' }))
      .rejects.toThrow('Token da prévia inválido.')
    expect(rpc).not.toHaveBeenCalled()
  })
})
