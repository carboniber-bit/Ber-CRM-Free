// @vitest-environment jsdom
import { act, cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react'
import type { Session, User } from '@supabase/supabase-js'
import { createMemoryRouter, MemoryRouter, RouterProvider, Route, Routes } from 'react-router-dom'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { AuthContext } from '../components/auth/authContext'
import { TeamContext, type TeamContextValue } from '../components/teams/teamContext'
import type { InvitePreview } from '../types/team'
import { acceptTeamInvite, previewTeamInvite } from '../services/teamService'
import { TeamInvitationPage } from './TeamInvitationPage'

vi.mock('../services/teamService', () => ({
  previewTeamInvite: vi.fn(),
  acceptTeamInvite: vi.fn(),
}))

const pending: InvitePreview = {
  team_name: 'Ber Studio',
  invited_by_name: 'Bernardo',
  email: 'irmao@ber.dev',
  status: 'pending',
  expires_at: '2026-12-07T12:00:00Z',
  is_mine: false,
}

function renderPage(session: Session | null) {
  const refresh = vi.fn(async () => {})
  const teamValue: TeamContextValue = {
    snapshot: null, team: null, members: [], invites: [],
    loading: false, error: null, refresh,
  }
  const user: User | null = session?.user ?? null
  return {
    refresh,
    result: render(
      <MemoryRouter initialEntries={['/convite/abcdef0123456789abcdef0123456789']}>
        <AuthContext.Provider value={{ session, user, loading: false, signOut: vi.fn() }}>
          <TeamContext.Provider value={teamValue}>
            <Routes>
              <Route path="/convite/:token" element={<TeamInvitationPage />} />
              <Route path="/equipe" element={<h1>Equipe</h1>} />
            </Routes>
          </TeamContext.Provider>
        </AuthContext.Provider>
      </MemoryRouter>,
    ),
  }
}

afterEach(() => cleanup())
beforeEach(() => vi.clearAllMocks())

describe('TeamInvitationPage', () => {
  it('mostra quem convidou e para qual e-mail quando não há sessão', async () => {
    vi.mocked(previewTeamInvite).mockResolvedValue(pending)
    renderPage(null)
    expect(await screen.findByText('Ber Studio')).toBeTruthy()
    expect(previewTeamInvite).toHaveBeenCalledWith('abcdef0123456789abcdef0123456789')
    expect(screen.getByText(/irmao@ber\.dev/)).toBeTruthy()
    expect(screen.getByRole('link', { name: /Criar conta/ }).getAttribute('href'))
      .toContain('/criar-conta?email=irmao%40ber.dev')
    expect(screen.getByRole('link', { name: /Já tenho conta/ }).getAttribute('href'))
      .toBe('/login?next=%2Fconvite%2Fabcdef0123456789abcdef0123456789')
  })

  it('explica o convite quando ele já não está pendente', async () => {
    vi.mocked(previewTeamInvite).mockResolvedValue({ ...pending, status: 'revoked' })
    renderPage(null)
    expect(await screen.findByRole('heading', { name: 'Convite indisponível' })).toBeTruthy()
    expect(screen.getByText(/está revogado/i)).toBeTruthy()
    expect(screen.queryByRole('button', { name: /Aceitar convite/ })).toBeNull()
  })

  it('traduz a falha do convite e não oferece aceitar', async () => {
    vi.mocked(previewTeamInvite).mockRejectedValue(new Error('Convite inválido.'))
    renderPage(null)
    expect(await screen.findByText('Convite inválido.')).toBeTruthy()
    expect(screen.queryByRole('button', { name: /Aceitar convite/ })).toBeNull()
  })

  it('pede outra conta quando o e-mail convidado não é o da sessão', async () => {
    vi.mocked(previewTeamInvite).mockResolvedValue(pending)
    renderPage({ user: { id: 'u-x', email: 'outro@ber.dev' } } as unknown as Session)
    expect(await screen.findByText(/convite foi emitido para outro e-mail/)).toBeTruthy()
    expect(screen.getByText(/irmao@ber\.dev/)).toBeTruthy()
    expect(screen.queryByRole('button', { name: /Aceitar convite/ })).toBeNull()
    expect(screen.getByRole('button', { name: /Sair desta conta/ })).toBeTruthy()
  })

  it('aceita o convite, recarrega o snapshot e leva para /equipe', async () => {
    vi.mocked(previewTeamInvite).mockResolvedValue({ ...pending, is_mine: true })
    vi.mocked(acceptTeamInvite).mockResolvedValue('team-1')
    const { refresh } = renderPage({ user: { id: 'u2', email: 'irmao@ber.dev' } } as unknown as Session)
    const acceptButton = await screen.findByRole('button', { name: /Aceitar convite/ })
    await act(async () => {
      fireEvent.click(acceptButton)
    })
    await waitFor(() => expect(acceptTeamInvite).toHaveBeenCalledWith('abcdef0123456789abcdef0123456789'))
    await waitFor(() => expect(refresh).toHaveBeenCalledTimes(1))
    expect(await screen.findByRole('heading', { name: 'Equipe' })).toBeTruthy()
  })

  it('mantém a página e mostra o erro quando o aceite falha', async () => {
    vi.mocked(previewTeamInvite).mockResolvedValue({ ...pending, is_mine: true })
    vi.mocked(acceptTeamInvite).mockRejectedValue(new Error('Esta conta já pertence a uma equipe.'))
    const { refresh } = renderPage({ user: { id: 'u2', email: 'irmao@ber.dev' } } as unknown as Session)
    const acceptButton = await screen.findByRole('button', { name: /Aceitar convite/ })
    await act(async () => {
      fireEvent.click(acceptButton)
    })
    expect(await screen.findByText('Esta conta já pertence a uma equipe.')).toBeTruthy()
    expect(refresh).not.toHaveBeenCalled()
  })

  // F4 (M-1): o flag `active` do efeito de preview é a proteção contra setState depois do
  // unmount. Este caso trava o contrato de não-vazamento: resolver o preview após desmontar
  // não pode produzir erro de console (update em instância morta).
  it('ignora a resposta do preview quando a página desmonta antes', async () => {
    let resolvePreview: (value: InvitePreview) => void = () => {}
    vi.mocked(previewTeamInvite).mockReturnValue(
      new Promise<InvitePreview>((resolve) => { resolvePreview = resolve }),
    )
    const { result } = renderPage(null)
    await waitFor(() => expect(previewTeamInvite).toHaveBeenCalled())
    result.unmount()
    const errorSpy = vi.spyOn(console, 'error').mockImplementation(() => {})
    resolvePreview(pending)
    await act(async () => { await Promise.resolve() })
    expect(errorSpy).not.toHaveBeenCalled()
    errorSpy.mockRestore()
  })

  // F5 (M-2): o Button força disabled={disabled || loading}; sem loading={accepting} o duplo
  // clique dispara dois acceptTeamInvite concorrentes. O caminho de sucesso navega (o botão
  // desaparece), então a volta ao habilitado é observada pelo caminho de falha do finally.
  it('mantém o botão de aceite desabilitado durante o voo do aceite', async () => {
    vi.mocked(previewTeamInvite).mockResolvedValue({ ...pending, is_mine: true })
    let rejectAccept: (reason: Error) => void = () => {}
    vi.mocked(acceptTeamInvite).mockReturnValue(
      new Promise<string>((_resolve, reject) => { rejectAccept = reject }),
    )
    renderPage({ user: { id: 'u2', email: 'irmao@ber.dev' } } as unknown as Session)
    const button = (await screen.findByRole('button', { name: /Aceitar convite/ })) as HTMLButtonElement
    expect(button.disabled).toBe(false)
    fireEvent.click(button)
    expect(button.disabled).toBe(true)
    await act(async () => {
      rejectAccept(new Error('Convite expirado.'))
      await Promise.resolve()
    })
    expect(button.disabled).toBe(false)
    expect(acceptTeamInvite).toHaveBeenCalledTimes(1)
  })

  // G3 (R3, M-1): o observável do flag `active` não é o aviso de setState pós-desmonte — React 19
  // não warniza, por isso o caso de desmonte acima não mata o mutante. O observável real é a
  // CORRIDA: em /convite/A -> /convite/B a MESMA instância da página troca o param, o efeito re-roda
  // e a promessa de A continua pendente. Sem `if (active)`, o preview velho de A pisa o preview de B
  // na tela. Por isso este caso não reusa o `renderPage` acima (ele fixa initialEntries e não expõe
  // navigate): aqui é preciso trocar a rota sem desmontar, então a árvore usa createMemoryRouter.
  it('descarta o preview do token anterior quando a rota muda para outro convite', async () => {
    const tokenAntigo = 'a1a1a1a1a1a1a1a1a1a1a1a1a1a1'
    const tokenNovo = 'b2b2b2b2b2b2b2b2b2b2b2b2b2b2'
    let resolverAntigo: (value: InvitePreview) => void = () => {}
    vi.mocked(previewTeamInvite).mockImplementation((token: string) => {
      if (token === tokenAntigo) {
        return new Promise<InvitePreview>((resolve) => { resolverAntigo = resolve })
      }
      return Promise.resolve({ ...pending, team_name: 'Equipe Nova' })
    })
    const router = createMemoryRouter(
      [{ path: '/convite/:token', element: <TeamInvitationPage /> }],
      { initialEntries: [`/convite/${tokenAntigo}`] },
    )
    const teamValue: TeamContextValue = {
      snapshot: null, team: null, members: [], invites: [],
      loading: false, error: null, refresh: vi.fn(async () => {}),
    }
    render(
      <AuthContext.Provider value={{ session: null, user: null, loading: false, signOut: vi.fn() }}>
        <TeamContext.Provider value={teamValue}>
          <RouterProvider router={router} />
        </TeamContext.Provider>
      </AuthContext.Provider>,
    )
    await waitFor(() => expect(previewTeamInvite).toHaveBeenCalledWith(tokenAntigo))
    act(() => { router.navigate(`/convite/${tokenNovo}`) })
    expect(await screen.findByText('Equipe Nova')).toBeTruthy()
    await act(async () => {
      resolverAntigo({ ...pending, team_name: 'Equipe Velha' })
      await Promise.resolve()
      await Promise.resolve()
    })
    expect(screen.queryByText('Equipe Velha')).toBeNull()
    expect(screen.getByText('Equipe Nova')).toBeTruthy()
  })
})
