// @vitest-environment jsdom
import { act, cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react'
import type { Session, User } from '@supabase/supabase-js'
import { MemoryRouter, Route, Routes } from 'react-router-dom'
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
})
