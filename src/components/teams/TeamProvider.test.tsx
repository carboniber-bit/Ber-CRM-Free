// @vitest-environment jsdom
import { useEffect, type ReactNode } from 'react'
import type { Session } from '@supabase/supabase-js'
import { act, cleanup, render, screen, waitFor } from '@testing-library/react'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { AuthContext } from '../auth/authContext'
import { useTeamContext } from '../../hooks/useTeamContext'
import { getTeamSnapshot } from '../../services/teamService'
import type { TeamSnapshot } from '../../types/team'
import type { TeamContextValue } from './teamContext'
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

// A segunda conta do mesmo dispositivo: é o cenário do irmão/amigo que abre o convite
// no navegador onde o dono da equipe estava logado.
const otherSnapshot: TeamSnapshot = {
  team: {
    id: 'team-2', name: 'Equipe do Irmão', founder_user_id: 'u2',
    created_at: '2026-11-30T13:00:00Z', updated_at: '2026-11-30T13:00:00Z',
  },
  members: [{ user_id: 'u2', email: 'irmao@ber.dev', full_name: null, role: 'admin', joined_at: '2026-11-30T13:00:00Z' }],
  invites: [{
    id: 'i2', email: 'amigo@ber.dev', role: 'admin', status: 'pending',
    created_at: '2026-11-30T13:00:00Z', accepted_at: null, invited_by_name: 'Irmão',
    expires_at: '2026-12-07T13:00:00Z',
  }],
  generated_at: '2026-11-30T13:00:00Z',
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

interface Published {
  hasSnapshot: boolean
  team: string | null
  members: number
  invites: number
  loading: boolean
  error: string | null
}

// Última publicação do contexto, capturada no efeito do probe: as transições de identidade e o
// `loading` do `refresh` não têm texto próprio no `Probe`, e a asserção precisa de cada campo.
const seen: { value: TeamContextValue | null; published: Published | null } = {
  value: null,
  published: null,
}

function publish(value: TeamContextValue): Published {
  return {
    hasSnapshot: value.snapshot !== null,
    team: value.team?.name ?? null,
    members: value.members.length,
    invites: value.invites.length,
    loading: value.loading,
    error: value.error,
  }
}

function StateProbe() {
  const value = useTeamContext()
  useEffect(() => {
    seen.value = value
    seen.published = publish(value)
  }, [value])
  return <p>{JSON.stringify(publish(value))}</p>
}

function sessionTree(session: Session | null, probe: () => ReactNode = () => <Probe />) {
  return (
    <AuthContext.Provider value={{ session, user: session?.user ?? null, loading: false, signOut: vi.fn() }}>
      <TeamProvider>
        {probe()}
      </TeamProvider>
    </AuthContext.Provider>
  )
}

function renderWithSession(session: Session | null, probe: () => ReactNode = () => <Probe />) {
  return render(sessionTree(session, probe))
}

function deferred() {
  let resolve!: (value: TeamSnapshot) => void
  const promise = new Promise<TeamSnapshot>((res) => { resolve = res })
  return { promise, resolve }
}

const session = { user: { id: 'u1', email: 'eu@ber.dev' } } as unknown as Session
const otherSession = { user: { id: 'u2', email: 'irmao@ber.dev' } } as unknown as Session

describe('TeamProvider', () => {
  afterEach(() => cleanup())
  beforeEach(() => {
    vi.mocked(getTeamSnapshot).mockReset()
    seen.value = null
    seen.published = null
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
    // Sem esta linha o caso é satisfeito por um provider que nunca chama o serviço.
    expect(getTeamSnapshot).toHaveBeenCalledTimes(1)
  })

  it('nunca publica a equipe da conta anterior enquanto a nova carrega', async () => {
    const firstCall = deferred()
    const secondCall = deferred()
    vi.mocked(getTeamSnapshot)
      .mockReturnValueOnce(firstCall.promise)
      .mockReturnValueOnce(secondCall.promise)
    const view = renderWithSession(session, () => <StateProbe />)
    await waitFor(() => expect(seen.published?.loading).toBe(true))
    await act(async () => { firstCall.resolve(snapshot) })
    await waitFor(() => expect(seen.published?.team).toBe('Ber Studio'))
    expect(seen.published?.members).toBe(1)

    view.rerender(sessionTree(otherSession, () => <StateProbe />))

    // C1: `loading` true e nada da conta anterior publicado, inclusive para o gate
    // `loading && !team` da Task 8/9 funcionar.
    expect(seen.published?.loading).toBe(true)
    expect(seen.published?.hasSnapshot).toBe(false)
    expect(seen.published?.team).toBeNull()
    expect(seen.published?.members).toBe(0)
    expect(seen.published?.invites).toBe(0)
    expect(screen.queryByText(/Ber Studio/)).toBeNull()

    await act(async () => { secondCall.resolve(otherSnapshot) })
    await waitFor(() => expect(seen.published?.team).toBe('Equipe do Irmão'))
    expect(seen.published?.members).toBe(1)
    expect(seen.published?.invites).toBe(1)
    expect(seen.published?.loading).toBe(false)
    expect(getTeamSnapshot).toHaveBeenCalledTimes(2)
  })

  it('limpa a publicação quando a sessão some no mesmo dispositivo', async () => {
    vi.mocked(getTeamSnapshot).mockResolvedValue(snapshot)
    const view = renderWithSession(session, () => <StateProbe />)
    await waitFor(() => expect(seen.published?.team).toBe('Ber Studio'))

    view.rerender(sessionTree(null, () => <StateProbe />))

    expect(seen.published?.hasSnapshot).toBe(false)
    expect(seen.published?.team).toBeNull()
    expect(seen.published?.members).toBe(0)
    expect(seen.published?.error).toBeNull()
    expect(seen.published?.loading).toBe(false)
  })

  it('descarta a resposta atrasada da conta anterior', async () => {
    const staleCall = deferred()
    const currentCall = deferred()
    vi.mocked(getTeamSnapshot)
      .mockReturnValueOnce(staleCall.promise)
      .mockReturnValueOnce(currentCall.promise)
    const view = renderWithSession(session, () => <StateProbe />)
    await waitFor(() => expect(seen.published?.loading).toBe(true))

    view.rerender(sessionTree(otherSession, () => <StateProbe />))
    await act(async () => { currentCall.resolve(otherSnapshot) })
    await waitFor(() => expect(seen.published?.loading).toBe(false))
    expect(seen.published?.team).toBe('Equipe do Irmão')

    // A requisição de u1 chega depois: não pode publicar nada nem deixar `loading` preso.
    await act(async () => { staleCall.resolve(snapshot) })
    expect(seen.published?.team).toBe('Equipe do Irmão')
    expect(seen.published?.loading).toBe(false)
    expect(seen.published?.hasSnapshot).toBe(true)
    expect(screen.queryByText(/Ber Studio/)).toBeNull()
  })

  it('refresh publica loading e limpa o erro sem esperar a resposta', async () => {
    vi.mocked(getTeamSnapshot).mockRejectedValueOnce(
      new Error('Falha de conexão com o Supabase. Verifique sua internet.'),
    )
    renderWithSession(session, () => <StateProbe />)
    await waitFor(() => expect(seen.published?.error).toMatch(/Falha de conexão/))
    expect(seen.published?.loading).toBe(false)

    const nextCall = deferred()
    vi.mocked(getTeamSnapshot).mockReturnValueOnce(nextCall.promise)
    let inflight!: Promise<void>
    act(() => { inflight = seen.value!.refresh() })

    // I1: o botão "Tentar novamente" da Task 8 precisa de sinal imediato.
    expect(seen.published?.loading).toBe(true)
    expect(seen.published?.error).toBeNull()
    expect(screen.getByText(/"loading":true/)).toBeTruthy()
    expect(getTeamSnapshot).toHaveBeenCalledTimes(2)

    await act(async () => { nextCall.resolve(snapshot) })
    await inflight
    expect(seen.published?.loading).toBe(false)
    expect(seen.published?.team).toBe('Ber Studio')
    expect(seen.published?.error).toBeNull()
  })

  it('o valor do contexto é estável entre renders sem mudança de dados', async () => {
    vi.mocked(getTeamSnapshot).mockResolvedValue(snapshot)
    const view = renderWithSession(session, () => <StateProbe />)
    await waitFor(() => expect(seen.published?.hasSnapshot).toBe(true))
    const stable = seen.value
    expect(stable).not.toBeNull()

    view.rerender(sessionTree(session, () => <StateProbe />))

    expect(seen.value).toBe(stable)
    expect(getTeamSnapshot).toHaveBeenCalledTimes(1)
  })

  it('conta sem equipe publica a mesma lista vazia em todo render', async () => {
    vi.mocked(getTeamSnapshot).mockResolvedValue({ ...snapshot, team: null })
    renderWithSession(session, () => <StateProbe />)
    await waitFor(() => expect(seen.published?.loading).toBe(false))
    const emptyMembers = seen.value!.members
    const emptyInvites = seen.value!.invites
    expect(emptyMembers.length).toBe(0)

    let inflight!: Promise<void>
    act(() => { inflight = seen.value!.refresh() })
    expect(seen.published?.loading).toBe(true)
    // Task 12 coloca `members` num array de deps: identidade instável viraria loop.
    expect(seen.value!.members).toBe(emptyMembers)
    expect(seen.value!.invites).toBe(emptyInvites)

    await act(async () => { await inflight })
    expect(seen.published?.loading).toBe(false)
    expect(seen.value!.members).toBe(emptyMembers)
  })

  it('usa a mensagem obrigatória quando o hook vem fora do provider', () => {
    const consoleError = vi.spyOn(console, 'error').mockImplementation(() => {})
    function OrphanProbe() {
      useTeamContext()
      return <p>órão</p>
    }
    try {
      expect(() => render(<OrphanProbe />)).toThrow('useTeamContext deve ser usado dentro de <TeamProvider>.')
    } finally {
      consoleError.mockRestore()
    }
  })
})
