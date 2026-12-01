// @vitest-environment jsdom
import { act, cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { TeamContext, type TeamContextValue } from '../components/teams/teamContext'
import { ToastContext } from '../hooks/useToast'
import { createOwnTeam, createTeamInvite, renameTeam, revokeTeamInvite } from '../services/teamService'
import type { Team } from '../types/team'
import { TeamPage } from './TeamPage'

vi.mock('../services/teamService', () => ({
  createOwnTeam: vi.fn(),
  renameTeam: vi.fn(),
  createTeamInvite: vi.fn(),
  revokeTeamInvite: vi.fn(),
}))
vi.mock('../hooks/useAuth', () => ({
  useAuth: () => ({ user: { id: 'u1', email: 'eu@ber.dev' }, session: null, loading: false, signOut: vi.fn() }),
}))

const team: Team = {
  id: 'team-1', name: 'Ber Studio', founder_user_id: 'u1',
  created_at: '2026-11-20T12:00:00Z', updated_at: '2026-11-20T12:00:00Z',
}

function contextValue(overrides: Partial<TeamContextValue> = {}): TeamContextValue {
  return {
    snapshot: { team, members: [], invites: [], generated_at: '2026-11-30T12:00:00Z' },
    team,
    members: [
      { user_id: 'u1', email: 'eu@ber.dev', full_name: 'Bernardo', role: 'admin', joined_at: '2026-11-20T12:00:00Z' },
      { user_id: 'u2', email: 'irmao@ber.dev', full_name: null, role: 'admin', joined_at: '2026-11-21T12:00:00Z' },
    ],
    invites: [
      {
        id: 'i1', email: 'amigo@ber.dev', role: 'admin', status: 'pending',
        created_at: '2026-11-20T12:00:00Z', accepted_at: null, invited_by_name: 'Bernardo',
        expires_at: '2026-12-20T12:00:00Z',
      },
      {
        id: 'i2', email: 'velho@ber.dev', role: 'admin', status: 'pending',
        created_at: '2026-11-01T12:00:00Z', accepted_at: null, invited_by_name: 'Bernardo',
        expires_at: '2026-11-08T12:00:00Z',
      },
    ],
    loading: false,
    error: null,
    refresh: vi.fn().mockResolvedValue(undefined),
    ...overrides,
  }
}

function renderPage(value: TeamContextValue) {
  return render(
    <ToastContext.Provider value={{ toast: vi.fn() }}>
      <TeamContext.Provider value={value}>
        <TeamPage />
      </TeamContext.Provider>
    </ToastContext.Provider>,
  )
}

describe('TeamPage', () => {
  afterEach(() => cleanup())
  beforeEach(() => {
    vi.clearAllMocks()
  })

  it('pede o nome da equipe quando ainda não existe equipe', () => {
    renderPage(contextValue({ team: null, snapshot: null, members: [], invites: [] }))
    expect(screen.getByLabelText('Nome da equipe')).toBeTruthy()
    expect(screen.getByRole('button', { name: 'Criar equipe' }).hasAttribute('disabled')).toBe(true)
  })

  it('cria a equipe com o nome digitado e recarrega o snapshot', async () => {
    const value = contextValue({ team: null, snapshot: null, members: [], invites: [] })
    vi.mocked(createOwnTeam).mockResolvedValue('team-1')
    renderPage(value)
    fireEvent.change(screen.getByLabelText('Nome da equipe'), { target: { value: 'Ber Studio' } })
    await act(async () => {
      fireEvent.click(screen.getByRole('button', { name: 'Criar equipe' }))
    })
    await waitFor(() => expect(createOwnTeam).toHaveBeenCalledWith('Ber Studio'))
    expect(value.refresh).toHaveBeenCalledTimes(1)
  })

  it('mostra membros pelo nome ou e-mail e o status real de cada convite', () => {
    renderPage(contextValue())
    expect(screen.getByText('Bernardo')).toBeTruthy()
    expect(screen.getByText('irmao@ber.dev')).toBeTruthy()
    // i1 expira em dezembro, i2 já passou do expires_at: o rótulo vem de inviteDisplayStatus,
    // não do status cru da tabela.
    expect(screen.getByText(/Pendente · expira em/)).toBeTruthy()
    expect(screen.getByText(/Expirado · expira em/)).toBeTruthy()
    expect(screen.getAllByRole('button', { name: /^Revogar convite para/ }).length).toBe(1)
  })

  it('gera convite e apresenta o link com o token cru', async () => {
    vi.mocked(createTeamInvite).mockResolvedValue({
      invite_id: 'i3', token: 'abc123def456', email: 'amigo@ber.dev',
      expires_at: '2026-12-07T12:00:00Z',
    })
    renderPage(contextValue())
    fireEvent.change(screen.getByLabelText('E-mail para convidar'), { target: { value: ' amigo@ber.dev ' } })
    await act(async () => {
      fireEvent.click(screen.getByRole('button', { name: 'Gerar convite' }))
    })
    await waitFor(() => expect(createTeamInvite).toHaveBeenCalledWith('amigo@ber.dev'))
    const link = screen.getByLabelText('Link do convite') as HTMLInputElement
    expect(link.value).toContain('/convite/abc123def456')
    expect(link.readOnly).toBe(true)
    const mailto = screen.getByRole('link', { name: 'Abrir rascunho de e-mail' })
    expect(mailto.getAttribute('href')?.startsWith('mailto:amigo@ber.dev?subject=')).toBe(true)
  })

  it('renomeia a equipe', async () => {
    vi.mocked(renameTeam).mockResolvedValue(undefined)
    const value = contextValue()
    renderPage(value)
    fireEvent.change(screen.getByLabelText('Nome da equipe'), { target: { value: 'Carboni Studio' } })
    await act(async () => {
      fireEvent.click(screen.getByRole('button', { name: 'Salvar nome' }))
    })
    await waitFor(() => expect(renameTeam).toHaveBeenCalledWith('Carboni Studio'))
    expect(value.refresh).toHaveBeenCalledTimes(1)
  })

  it('revoga o convite pelo id', async () => {
    vi.mocked(revokeTeamInvite).mockResolvedValue(undefined)
    const value = contextValue()
    renderPage(value)
    await act(async () => {
      fireEvent.click(screen.getByRole('button', { name: 'Revogar convite para amigo@ber.dev' }))
    })
    await waitFor(() => expect(revokeTeamInvite).toHaveBeenCalledWith('i1'))
    expect(value.refresh).toHaveBeenCalledTimes(1)
  })
})
