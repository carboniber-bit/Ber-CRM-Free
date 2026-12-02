// @vitest-environment jsdom
import { act, cleanup, fireEvent, render, screen, waitFor, within } from '@testing-library/react'
import type { User } from '@supabase/supabase-js'
import { MemoryRouter, Route, Routes } from 'react-router-dom'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { AuthContext } from '../components/auth/authContext'
import { TeamContext, type TeamContextValue } from '../components/teams/teamContext'
import { ToastContext } from '../hooks/useToast'
import {
  getProfileName, getSettings, saveSettings, updateProfileName,
} from '../services/settingsService'
import { DEFAULT_PREFERENCES, type UserSettings } from '../types/settings'
import { SettingsPage } from './SettingsPage'

vi.mock('../services/settingsService', () => ({
  getSettings: vi.fn(),
  getProfileName: vi.fn(),
  saveSettings: vi.fn(),
  updateProfileName: vi.fn(),
}))

const settings: UserSettings = {
  owner_id: '00000000-0000-0000-0000-000000000201',
  service_prices: { site: 1200, landing: 750, cardapio: 900, catalogo: 1400, outros: 300 },
  whatsapp_template: 'Olá!\nPodemos conversar?',
  preferences: structuredClone(DEFAULT_PREFERENCES),
}
const user = { id: settings.owner_id, email: 'ana@exemplo.com' } as User
const toast = vi.fn()
const signOut = vi.fn()

// Padrão do harness: carga resolvida e conta sem equipe, para os 12 casos anteriores continuarem
// chamando renderLoaded() sem argumento e só o caso novo ver equipe.
const noTeamValue: TeamContextValue = {
  snapshot: null,
  team: null,
  members: [],
  invites: [],
  loading: false,
  error: null,
  refresh: async () => {},
}

const teamValue: TeamContextValue = {
  snapshot: {
    team: {
      id: 'team-1', name: 'Ber Studio', founder_user_id: 'ana-1',
      created_at: '2026-11-20T12:00:00Z', updated_at: '2026-11-20T12:00:00Z',
    },
    members: [
      { user_id: 'ana-1', email: 'ana@exemplo.com', full_name: 'Ana', role: 'admin', joined_at: '2026-11-20T12:00:00Z' },
      { user_id: 'bruno-1', email: 'bruno@exemplo.com', full_name: null, role: 'admin', joined_at: '2026-11-21T12:00:00Z' },
    ],
    invites: [],
    generated_at: '2026-11-30T12:00:00Z',
  },
  team: {
    id: 'team-1', name: 'Ber Studio', founder_user_id: 'ana-1',
    created_at: '2026-11-20T12:00:00Z', updated_at: '2026-11-20T12:00:00Z',
  },
  members: [
    { user_id: 'ana-1', email: 'ana@exemplo.com', full_name: 'Ana', role: 'admin', joined_at: '2026-11-20T12:00:00Z' },
    { user_id: 'bruno-1', email: 'bruno@exemplo.com', full_name: null, role: 'admin', joined_at: '2026-11-21T12:00:00Z' },
  ],
  invites: [],
  loading: false,
  error: null,
  refresh: async () => {},
}

function deferred<T>() {
  let resolve!: (value: T | PromiseLike<T>) => void
  let reject!: (reason?: unknown) => void
  const promise = new Promise<T>((res, rej) => {
    resolve = res
    reject = rej
  })
  return { promise, resolve, reject }
}

function renderPage(value: TeamContextValue = noTeamValue) {
  return render(
    <MemoryRouter initialEntries={['/configuracoes']}>
      <AuthContext.Provider value={{ session: null, user, loading: false, signOut }}>
        <TeamContext.Provider value={value}>
          <ToastContext.Provider value={{ toast }}>
            <Routes>
              <Route path="/configuracoes" element={<SettingsPage />} />
            </Routes>
          </ToastContext.Provider>
        </TeamContext.Provider>
      </AuthContext.Provider>
    </MemoryRouter>,
  )
}

async function renderLoaded(value: TeamContextValue = noTeamValue) {
  renderPage(value)
  await screen.findByRole('heading', { name: 'Configurações' })
}

function saveButton(): HTMLButtonElement {
  return screen.getByRole('button', { name: /Salvar configurações/ }) as HTMLButtonElement
}

function expectNoEditableForm() {
  expect(screen.queryByLabelText('Seu nome')).toBeNull()
  expect(screen.queryByLabelText('Site (R$)')).toBeNull()
  expect(screen.queryByLabelText('Template (editável a cada envio)')).toBeNull()
  expect(screen.queryByRole('button', { name: /Salvar configurações/ })).toBeNull()
}

let consoleError: ReturnType<typeof vi.spyOn>
let consoleWarn: ReturnType<typeof vi.spyOn>

beforeEach(() => {
  vi.clearAllMocks()
  consoleError = vi.spyOn(console, 'error')
  consoleWarn = vi.spyOn(console, 'warn')
  vi.mocked(getSettings).mockResolvedValue(settings)
  vi.mocked(getProfileName).mockResolvedValue('Ana Lima')
  vi.mocked(saveSettings).mockResolvedValue(settings)
  vi.mocked(updateProfileName).mockResolvedValue(undefined)
})

afterEach(() => {
  cleanup()
  expect(consoleError).not.toHaveBeenCalled()
  expect(consoleWarn).not.toHaveBeenCalled()
  consoleError.mockRestore()
  consoleWarn.mockRestore()
})

describe('SettingsPage carregamento e perfil', () => {
  it('inicia configurações e perfil em paralelo e mantém o skeleton até ambos responderem', async () => {
    const pendingSettings = deferred<UserSettings>()
    const pendingName = deferred<string>()
    vi.mocked(getSettings).mockReturnValue(pendingSettings.promise)
    vi.mocked(getProfileName).mockReturnValue(pendingName.promise)

    const { container } = renderPage()

    expect(getSettings).toHaveBeenCalledTimes(1)
    expect(getProfileName).toHaveBeenCalledTimes(1)
    expect(container.querySelector('.animate-pulse')).not.toBeNull()
    expect(screen.queryByRole('heading', { name: 'Configurações' })).toBeNull()

    await act(async () => {
      pendingSettings.resolve(settings)
      pendingName.resolve('Ana Lima')
    })

    expect(await screen.findByRole('heading', { name: 'Configurações' })).toBeTruthy()
    expect(container.querySelector('.animate-pulse')).toBeNull()
  })

  it('hidrata o nome real, mantém o e-mail desabilitado e exibe preços e template salvos', async () => {
    await renderLoaded()

    expect((screen.getByLabelText('Seu nome') as HTMLInputElement).value).toBe('Ana Lima')
    const email = screen.getByLabelText('E-mail') as HTMLInputElement
    expect(email.value).toBe('ana@exemplo.com')
    expect(email.disabled).toBe(true)
    expect((screen.getByLabelText('Site (R$)') as HTMLInputElement).value).toBe('1200')
    expect((screen.getByLabelText('Landing page (R$)') as HTMLInputElement).value).toBe('750')
    expect((screen.getByLabelText('Cardápio digital (R$)') as HTMLInputElement).value).toBe('900')
    expect((screen.getByLabelText('Catálogo digital (R$)') as HTMLInputElement).value).toBe('1400')
    expect((screen.getByLabelText('Outros serviços (R$)') as HTMLInputElement).value).toBe('300')
    expect((screen.getByLabelText('Template (editável a cada envio)') as HTMLTextAreaElement).value)
      .toBe(settings.whatsapp_template)
  })

  it('bloqueia o formulário e a gravação quando as configurações não carregam', async () => {
    vi.mocked(getSettings).mockRejectedValue(new Error('Falha ao carregar configurações.'))

    renderPage()

    const alert = await screen.findByRole('alert')
    expect(alert.textContent).toContain('Falha ao carregar configurações.')
    expect(screen.getByRole('heading', { name: 'Configurações' })).toBeTruthy()
    expect(within(alert).getByRole('button', { name: 'Tentar novamente' })).toBeTruthy()
    expectNoEditableForm()
    expect(saveSettings).not.toHaveBeenCalled()
    expect(updateProfileName).not.toHaveBeenCalled()
    expect(toast).toHaveBeenCalledWith('Falha ao carregar configurações.', 'error')
  })

  it('bloqueia o formulário e a gravação quando o nome do perfil não carrega', async () => {
    vi.mocked(getProfileName).mockRejectedValue(new Error('Não foi possível ler o perfil.'))

    renderPage()

    const alert = await screen.findByRole('alert')
    expect(alert.textContent).toContain('Não foi possível ler o perfil.')
    expect(screen.getByRole('heading', { name: 'Configurações' })).toBeTruthy()
    expect(within(alert).getByRole('button', { name: 'Tentar novamente' })).toBeTruthy()
    expectNoEditableForm()
    expect(saveSettings).not.toHaveBeenCalled()
    expect(updateProfileName).not.toHaveBeenCalled()
    expect(toast).toHaveBeenCalledWith('Não foi possível ler o perfil.', 'error')
  })

  it('repete as duas leituras e hidrata os valores reais após recuperar a carga', async () => {
    const recoveredSettings: UserSettings = {
      ...settings,
      service_prices: { site: 2100, landing: 850, cardapio: 950, catalogo: 1450, outros: 350 },
      whatsapp_template: 'Template recuperado.\nPronto para enviar.',
    }
    const pendingSettings = deferred<UserSettings>()
    const pendingName = deferred<string>()
    vi.mocked(getSettings).mockRejectedValueOnce(new Error('Falha temporária.'))

    const { container } = renderPage()
    const alert = await screen.findByRole('alert')

    vi.mocked(getSettings).mockReturnValueOnce(pendingSettings.promise)
    vi.mocked(getProfileName).mockReturnValueOnce(pendingName.promise)
    fireEvent.click(within(alert).getByRole('button', { name: 'Tentar novamente' }))

    expect(getSettings).toHaveBeenCalledTimes(2)
    expect(getProfileName).toHaveBeenCalledTimes(2)
    expect(screen.queryByRole('alert')).toBeNull()
    expect(container.querySelector('.animate-pulse')).not.toBeNull()
    expectNoEditableForm()

    await act(async () => {
      pendingSettings.resolve(recoveredSettings)
      await Promise.resolve()
    })

    expect(container.querySelector('.animate-pulse')).not.toBeNull()
    expectNoEditableForm()

    await act(async () => {
      pendingName.resolve('Ana Recuperada')
      await Promise.resolve()
    })

    expect(await screen.findByRole('heading', { name: 'Configurações' })).toBeTruthy()
    expect(container.querySelector('.animate-pulse')).toBeNull()
    expect((screen.getByLabelText('Seu nome') as HTMLInputElement).value).toBe('Ana Recuperada')
    expect((screen.getByLabelText('Site (R$)') as HTMLInputElement).value).toBe('2100')
    expect((screen.getByLabelText('Template (editável a cada envio)') as HTMLTextAreaElement).value)
      .toBe(recoveredSettings.whatsapp_template)
    expect(saveButton().disabled).toBe(false)
    expect(screen.queryByRole('alert')).toBeNull()
  })

  it('não processa erro nem resposta de carregamento após desmontar a página', async () => {
    const pendingSettings = deferred<UserSettings>()
    const pendingName = deferred<string>()
    vi.mocked(getSettings).mockReturnValue(pendingSettings.promise)
    vi.mocked(getProfileName).mockReturnValue(pendingName.promise)

    const { unmount } = renderPage()
    unmount()

    await act(async () => {
      pendingSettings.reject(new Error('Resposta obsoleta.'))
      pendingName.resolve('Ana Lima')
      await Promise.allSettled([pendingSettings.promise, pendingName.promise])
    })

    expect(toast).not.toHaveBeenCalled()
  })

  it('resume a equipe atual com os membros e leva para a página de equipe', async () => {
    await renderLoaded(teamValue)
    expect(screen.getByRole('heading', { name: 'Equipe' })).toBeTruthy()
    expect(screen.getByText('Ber Studio')).toBeTruthy()
    expect(screen.getByText(/2 pessoas compartilham estes cadastros/)).toBeTruthy()
    expect(screen.getByText(/Ana, bruno@exemplo\.com/)).toBeTruthy()
    expect(screen.getByRole('link', { name: /Gerenciar equipe/ }).getAttribute('href')).toBe('/equipe')
  })

  it('oferece criar equipe quando a conta ainda não tem equipe', async () => {
    await renderLoaded()
    expect(screen.getByText(/Sua conta ainda não tem equipe/)).toBeTruthy()
    expect(screen.getByRole('link', { name: 'Criar equipe' }).getAttribute('href')).toBe('/equipe')
  })

  it('não afirma que a conta não tem equipe enquanto a equipe carrega', async () => {
    await renderLoaded({ ...noTeamValue, loading: true })
    expect(screen.queryByText(/Sua conta ainda não tem equipe/)).toBeNull()
    expect(screen.getByText(/Ainda não foi possível confirmar a equipe/)).toBeTruthy()
  })

  it('não afirma que a conta não tem equipe quando a carga da equipe falhou', async () => {
    await renderLoaded({ ...noTeamValue, error: 'Não foi possível concluir a operação. Tente novamente.' })
    expect(screen.queryByText(/Sua conta ainda não tem equipe/)).toBeNull()
    expect(screen.getByText(/Ainda não foi possível confirmar a equipe/)).toBeTruthy()
  })

  it('usa o singular quando a equipe tem uma pessoa', async () => {
    await renderLoaded({
      ...teamValue,
      members: [teamValue.members[0]],
      snapshot: { ...teamValue.snapshot!, members: [teamValue.members[0]] },
    })
    expect(screen.getByText(/1 pessoa compartilha estes cadastros/)).toBeTruthy()
  })

  it('usa o rótulo cheio "Membro sem nome" quando o membro não tem nome nem e-mail', async () => {
    const anonimo = { ...teamValue.members[1], email: null }
    await renderLoaded({
      ...teamValue,
      members: [teamValue.members[0], anonimo],
      snapshot: { ...teamValue.snapshot!, members: [teamValue.members[0], anonimo] },
    })
    const linha = screen.getByText(/compartilham estes cadastros/)
    // O assert antigo era `/sem nome/` visto por `toContain('sem nome')`: tautologia, e ela deixava
    // as duas telas com rótulos diferentes ('Membro sem nome' em Equipe, 'sem nome' aqui). Agora é o
    // texto cheio, e o par negativo fecha as duas saídas que o regex aceitaria calado: o rótulo
    // curto de antes e o rótulo de autor ausente, que é outra coisa.
    expect(linha.textContent).toContain('Ana, Membro sem nome')
    expect(linha.textContent).not.toContain('Ana, sem nome')
    expect(linha.textContent).not.toContain('Autor anterior')
  })

  it('não dá o rótulo de sem nome a quem tem nome ou e-mail', async () => {
    await renderLoaded(teamValue)
    const linha = screen.getByText(/compartilham estes cadastros/)
    expect(linha.textContent).toContain('Ana, bruno@exemplo.com')
    expect(linha.textContent).not.toContain('Membro sem nome')
  })
})

describe('SettingsPage preços, template e salvamento', () => {
  it('salva os cinco preços e o template com o nome aparado', async () => {
    await renderLoaded()

    fireEvent.change(screen.getByLabelText('Seu nome'), { target: { value: '  Ana Silva  ' } })
    fireEvent.change(screen.getByLabelText('Site (R$)'), { target: { value: '2500.50' } })
    fireEvent.change(screen.getByLabelText('Template (editável a cada envio)'), {
      target: { value: 'Nova mensagem\nPara o lead.' },
    })
    fireEvent.click(saveButton())

    await waitFor(() => expect(saveSettings).toHaveBeenCalledWith(
      { site: 2500.5, landing: 750, cardapio: 900, catalogo: 1400, outros: 300 },
      'Nova mensagem\nPara o lead.',
    ))
    expect(updateProfileName).toHaveBeenCalledWith('Ana Silva')
    expect(toast).toHaveBeenCalledWith('Configurações salvas.')
  })

  it('normaliza preço negativo para zero e mantém atributos de valor não negativo', async () => {
    await renderLoaded()

    const site = screen.getByLabelText('Site (R$)') as HTMLInputElement
    expect(site.min).toBe('0')
    expect(site.step).toBe('0.01')

    fireEvent.change(site, { target: { value: '-80' } })
    expect(site.value).toBe('0')

    fireEvent.change(site, { target: { value: '249.90' } })
    expect(site.value).toBe('249.9')
  })

  it('mostra o preview do template e o oculta quando só há espaços', async () => {
    await renderLoaded()

    expect(screen.getByText('Preview:').nextElementSibling?.textContent).toBe(settings.whatsapp_template)

    fireEvent.change(screen.getByLabelText('Template (editável a cada envio)'), { target: { value: '   ' } })
    expect(screen.queryByText('Preview:')).toBeNull()

    fireEvent.change(screen.getByLabelText('Template (editável a cada envio)'), {
      target: { value: 'Olá,\nTudo bem?' },
    })
    expect(screen.getByText('Preview:').nextElementSibling?.textContent).toBe('Olá,\nTudo bem?')
  })

  it('exibe estado de salvamento e só libera o botão quando as duas gravações terminam', async () => {
    const pendingSave = deferred<UserSettings>()
    vi.mocked(saveSettings).mockReturnValue(pendingSave.promise)
    await renderLoaded()

    fireEvent.click(saveButton())
    expect(saveButton().disabled).toBe(true)
    expect(within(saveButton()).getByLabelText('Carregando')).toBeTruthy()

    await act(async () => { pendingSave.resolve(settings) })

    await waitFor(() => expect(saveButton().disabled).toBe(false))
    expect(within(saveButton()).queryByLabelText('Carregando')).toBeNull()
    expect(toast).toHaveBeenCalledWith('Configurações salvas.')
  })

  it('mostra erro de salvamento sem anunciar sucesso e libera o botão', async () => {
    vi.mocked(updateProfileName).mockRejectedValue(new Error('Não foi possível salvar o perfil.'))
    await renderLoaded()

    fireEvent.click(saveButton())

    await waitFor(() => expect(toast).toHaveBeenCalledWith('Não foi possível salvar o perfil.', 'error'))
    expect(toast).not.toHaveBeenCalledWith('Configurações salvas.')
    expect(saveButton().disabled).toBe(false)
  })

  it('não soma preços alternativos e preserva os avisos de estimativa e envio manual', async () => {
    await renderLoaded()

    expect(screen.getByText(/Valores estimados não são faturamento/)).toBeTruthy()
    expect(screen.getByText(/Você revisa e envia manualmente no WhatsApp/)).toBeTruthy()
    expect(screen.queryByText(/Valor potencial total dos serviços/)).toBeNull()
  })
})
