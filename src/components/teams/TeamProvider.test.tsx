// @vitest-environment jsdom
import type { ReactNode } from 'react'
import type { Session } from '@supabase/supabase-js'
import { cleanup, render, screen, waitFor } from '@testing-library/react'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { AuthContext } from '../auth/authContext'
import { useTeamContext } from '../../hooks/useTeamContext'
import { getTeamSnapshot } from '../../services/teamService'
import type { TeamSnapshot } from '../../types/team'
import { TeamProvider } from './TeamProvider'

vi.mock('../../services/teamService', () => ({ getTeamSnapshot: vi.fn() }))

const snapshot: TeamSnapshot = {
  team: {
    id: 'team-1', name: 'Ber Studio', founder_user_id: 'u1',
    created_at: '2026-11-30T12:00:00Z', updated_at: '2026-11-30T12:00:00Z',
  },
  members: [{ user_id: 'u1', email: 'eu@ber.dev', full_name: 'Bernardo', role: 'admin', joined_at: '2026-11-30T12:00:00Z' }],
  invites: [],
  generated_at: '2026-11-30T12:00:00Z',
}

function Probe() {
  const { team, members, loading, error } = useTeamContext()
  if (loading) return <p>carregando</p>
  if (error) return <p>{error}</p>
  return <p>{`${team?.name ?? 'sem equipe'} / ${members.length}`}</p>
}

function SnapshotProbe() {
  const ctx = useTeamContext()
  return <p>{ctx.snapshot ? 'com snapshot' : 'sem snapshot'}</p>
}

function renderWithSession(session: Session | null, probe: () => ReactNode = () => <Probe />) {
  return render(
    <AuthContext.Provider value={{ session, user: session?.user ?? null, loading: false, signOut: vi.fn() }}>
      <TeamProvider>
        {probe()}
      </TeamProvider>
    </AuthContext.Provider>,
  )
}

const session = { user: { id: 'u1', email: 'eu@ber.dev' } } as unknown as Session

describe('TeamProvider', () => {
  afterEach(() => cleanup())
  beforeEach(() => {
    vi.mocked(getTeamSnapshot).mockReset()
  })

  it('não consulta o banco sem sessão', async () => {
    renderWithSession(null)
    await waitFor(() => expect(screen.getByText('sem equipe / 0')).toBeTruthy())
    expect(getTeamSnapshot).not.toHaveBeenCalled()
  })

  it('carrega o snapshot uma vez autenticado', async () => {
    vi.mocked(getTeamSnapshot).mockResolvedValue(snapshot)
    renderWithSession(session)
    await waitFor(() => expect(screen.getByText('Ber Studio / 1')).toBeTruthy())
    expect(getTeamSnapshot).toHaveBeenCalledTimes(1)
  })

  it('expõe a mensagem de falha em vez de esconder o erro', async () => {
    vi.mocked(getTeamSnapshot).mockRejectedValue(new Error('Falha de conexão com o Supabase. Verifique sua internet.'))
    renderWithSession(session)
    await waitFor(() => expect(screen.queryByText(/Falha de conexão/)).toBeTruthy())
  })

  it('publica loading enquanto o snapshot não chega', async () => {
    let resolveSnapshot!: (value: TeamSnapshot) => void
    vi.mocked(getTeamSnapshot).mockReturnValue(new Promise((resolve) => { resolveSnapshot = resolve }))
    renderWithSession(session)
    await waitFor(() => expect(screen.getByText('carregando')).toBeTruthy())
    resolveSnapshot(snapshot)
    await waitFor(() => expect(screen.getByText('Ber Studio / 1')).toBeTruthy())
  })

  it('publica o snapshot quando a RPC devolve equipe ativa', async () => {
    vi.mocked(getTeamSnapshot).mockResolvedValue(snapshot)
    renderWithSession(session, () => <SnapshotProbe />)
    await waitFor(() => expect(screen.getByText('com snapshot')).toBeTruthy())
  })

  it('zera o snapshot quando a RPC devolve payload sem equipe ativa', async () => {
    vi.mocked(getTeamSnapshot).mockResolvedValue({ ...snapshot, team: null })
    renderWithSession(session, () => <SnapshotProbe />)
    await waitFor(() => expect(screen.getByText('sem snapshot')).toBeTruthy())
    expect(screen.queryByText('com snapshot')).toBeNull()
  })
})
