// @vitest-environment jsdom
import { useEffect, useLayoutEffect, type ReactNode } from 'react'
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

// useLayoutEffect roda no commit, antes do checkpoint de microtasks que antecede o paint — é a única
// janela em que o frame sujo da troca de conta é observável. `useEffect` do filho não serve: a última
// gravação sobrescreve o frame da troca. Medido nesta rodada: contra `2a0cd3f` os 13 casos que já
// existiam passam (as 3 falhas do RED são todas de casos novos), e a sonda de commit pega o frame
// sujo (`t7fix2-red.log:29` para u1→u2 e `:48` para u1→sessão nula).
interface CommitFrame {
  team: string | null
  hasSnapshot: boolean
  loading: boolean
  domHasU1: boolean
}
const frames: CommitFrame[] = []

function CommitProbe() {
  const value = useTeamContext()
  useLayoutEffect(() => {
    frames.push({
      team: value.team?.name ?? null,
      hasSnapshot: value.snapshot !== null,
      loading: value.loading,
      // nome da equipe + e-mail do roster de u1 no DOM daquele commit, exatamente o que a Task 8 pinta
      domHasU1: document.body.textContent?.includes('Ber Studio') === true
        || document.body.textContent?.includes('eu@ber.dev') === true,
    })
  }, [value])
  return <p>{JSON.stringify({ team: value.team?.name ?? null, loading: value.loading })}</p>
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
    frames.length = 0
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

  it('nenhum commit da conta nova contém dado da conta anterior', async () => {
    const firstCall = deferred()
    const secondCall = deferred()
    vi.mocked(getTeamSnapshot)
      .mockReturnValueOnce(firstCall.promise)
      .mockReturnValueOnce(secondCall.promise)
    const view = renderWithSession(session, () => <CommitProbe />)
    await act(async () => { firstCall.resolve(snapshot) })
    await waitFor(() => expect(frames.some((frame) => frame.hasSnapshot && frame.team === 'Ber Studio')).toBe(true))

    const switchIndex = frames.length
    view.rerender(sessionTree(otherSession, () => <CommitProbe />))
    const afterSwitch = frames.slice(switchIndex)

    // Sem este guarda, as três asserções abaixo seriam satisfeitas por uma sonda que não gravou nada.
    expect(afterSwitch.length).toBeGreaterThan(0)
    // I5: nem o snapshot nem o DOM de nenhum commit da conta nova podem trazer a equipe de u1.
    expect(afterSwitch.some((frame) => frame.hasSnapshot && frame.team === 'Ber Studio')).toBe(false)
    expect(afterSwitch.some((frame) => frame.domHasU1)).toBe(false)
    // Gate `loading && !team` da Task 8/9: em todo frame depois da troca, ou há carga em voo, ou não há equipe.
    expect(afterSwitch.every((frame) => frame.loading || frame.team === null)).toBe(true)

    await act(async () => { secondCall.resolve(otherSnapshot) })
    expect(frames.at(-1)?.team).toBe('Equipe do Irmão')
    expect(frames.at(-1)?.loading).toBe(false)
    expect(frames.slice(switchIndex).some((frame) => frame.domHasU1)).toBe(false)
  })

  it('sessão que some no mesmo dispositivo não comita dado da conta anterior', async () => {
    vi.mocked(getTeamSnapshot).mockResolvedValue(snapshot)
    const view = renderWithSession(session, () => <CommitProbe />)
    await waitFor(() => expect(frames.some((frame) => frame.hasSnapshot)).toBe(true))

    const switchIndex = frames.length
    view.rerender(sessionTree(null, () => <CommitProbe />))
    const afterSwitch = frames.slice(switchIndex)

    expect(afterSwitch.length).toBeGreaterThan(0)
    expect(afterSwitch.some((frame) => frame.hasSnapshot && frame.team === 'Ber Studio')).toBe(false)
    expect(afterSwitch.some((frame) => frame.domHasU1)).toBe(false)
    expect(afterSwitch.every((frame) => frame.loading || frame.team === null)).toBe(true)
  })

  it('a resposta atrasada não derruba o loading da carga vigente', async () => {
    const firstCall = deferred()
    const secondCall = deferred()
    const thirdCall = deferred()
    vi.mocked(getTeamSnapshot)
      .mockReturnValueOnce(firstCall.promise)
      .mockReturnValueOnce(secondCall.promise)
      .mockReturnValueOnce(thirdCall.promise)
    const view = renderWithSession(session, () => <CommitProbe />)

    // Regra 4: no primeiro render de uma identidade nova o `loading` já é true. Sem isso existe um
    // commit publicado com `loading:false` e `team:null` antes de qualquer resposta.
    expect(frames[0]?.loading).toBe(true)
    expect(frames[0]?.hasSnapshot).toBe(false)
    expect(getTeamSnapshot).toHaveBeenCalledTimes(1)

    const switchIndex = frames.length
    view.rerender(sessionTree(otherSession, () => <CommitProbe />))
    expect(frames.slice(switchIndex).every((frame) => frame.loading)).toBe(true)

    // A resposta de u1 chega com a carga de u2 em voo: descartada, sem publicar e sem soltar o loading.
    await act(async () => { firstCall.resolve(snapshot) })
    expect(frames.slice(switchIndex).some((frame) => frame.team === 'Ber Studio')).toBe(false)
    expect(frames.slice(switchIndex).every((frame) => frame.loading)).toBe(true)

    // Voltando para u1, a resposta descartada não pode ter virado o snapshot vigente da conta.
    const backIndex = frames.length
    view.rerender(sessionTree(session, () => <CommitProbe />))
    expect(frames.slice(backIndex).some((frame) => frame.hasSnapshot)).toBe(false)
    expect(frames.slice(backIndex).every((frame) => frame.loading)).toBe(true)

    // Agora u2 é a resposta atrasada: também não publica nada enquanto u1 está em voo.
    await act(async () => { secondCall.resolve(otherSnapshot) })
    expect(frames.slice(backIndex).some((frame) => frame.team === 'Equipe do Irmão')).toBe(false)
    expect(frames.at(-1)?.loading).toBe(true)
    expect(frames.at(-1)?.hasSnapshot).toBe(false)

    await act(async () => { thirdCall.resolve(snapshot) })
    expect(frames.at(-1)?.team).toBe('Ber Studio')
    expect(frames.at(-1)?.loading).toBe(false)
    expect(getTeamSnapshot).toHaveBeenCalledTimes(3)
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

  it('refresh mantém o snapshot na tela enquanto recarrega', async () => {
    vi.mocked(getTeamSnapshot).mockResolvedValueOnce(snapshot)
    renderWithSession(session, () => <StateProbe />)
    await waitFor(() => expect(seen.published?.team).toBe('Ber Studio'))
    expect(seen.published?.hasSnapshot).toBe(true)

    const nextCall = deferred()
    vi.mocked(getTeamSnapshot).mockReturnValueOnce(nextCall.promise)
    let inflight!: Promise<void>
    act(() => { inflight = seen.value!.refresh() })

    // I6: a linha de `hasSnapshot`/`team` é o que falta no caso acima — sem ela, esvaziar a tela em
    // todo refresh passa (mutante medido na re-revisão em `t7rev2-scratch4.log:98`).
    expect(seen.published?.loading).toBe(true)
    expect(seen.published?.hasSnapshot).toBe(true)
    expect(seen.published?.team).toBe('Ber Studio')
    expect(seen.published?.members).toBe(1)
    expect(seen.published?.invites).toBe(0)
    expect(getTeamSnapshot).toHaveBeenCalledTimes(2)

    await act(async () => { nextCall.resolve(snapshot) })
    await inflight
    expect(seen.published?.loading).toBe(false)
    expect(seen.published?.hasSnapshot).toBe(true)
    expect(seen.published?.team).toBe('Ber Studio')
  })

  it('refresh sem sessão não consulta e não publica loading', async () => {
    vi.mocked(getTeamSnapshot).mockResolvedValue(snapshot)
    renderWithSession(null, () => <StateProbe />)
    await waitFor(() => expect(seen.published?.loading).toBe(false))
    expect(seen.published?.hasSnapshot).toBe(false)
    expect(getTeamSnapshot).not.toHaveBeenCalled()

    let inflight!: Promise<void>
    act(() => { inflight = seen.value!.refresh() })
    await act(async () => { await inflight })

    // I6: é o gate de entrada de `load`. Sem ele a RPC roda sem sessão e a resposta é publicada
    // (mutante medido na re-revisão em `t7rev2-scratch2.log:95`).
    expect(getTeamSnapshot).toHaveBeenCalledTimes(0)
    expect(seen.published?.loading).toBe(false)
    expect(seen.published?.hasSnapshot).toBe(false)
    expect(seen.published?.team).toBeNull()
  })

  // Caracterização do contrato M7 (`refresh` de um `value` capturado antes da troca de sessão),
  // atualizada pelo heal R3-1: o closure velho ainda roda e ainda toma o slot de `inflight` (a
  // resposta da carga vigente cai no gate), mas `needsLoad` re-entra o efeito, que recarrega a conta
  // vigente e devolve o slot a ela. O que este caso alega é a publicação: em nenhum frame da conta
  // nova aparece dado da conta antiga. A recuperação de `loading` é o caso seguinte.
  it('refresh de closure antigo consulta e não publica a conta antiga para a vigente', async () => {
    const firstCall = deferred()
    const currentCall = deferred()
    const staleRefreshCall = deferred()
    const reloadCall = deferred()
    vi.mocked(getTeamSnapshot)
      .mockReturnValueOnce(firstCall.promise)
      .mockReturnValueOnce(currentCall.promise)
      .mockReturnValueOnce(staleRefreshCall.promise)
      .mockReturnValueOnce(reloadCall.promise)
    const view = renderWithSession(session, () => <StateProbe />)
    await waitFor(() => expect(seen.published?.loading).toBe(true))
    const refreshDeU1 = seen.value!.refresh

    view.rerender(sessionTree(otherSession, () => <StateProbe />))
    expect(seen.published?.loading).toBe(true)
    expect(seen.published?.team).toBeNull()

    await act(async () => { void refreshDeU1() })
    // Quatro consultas: carga de u1, carga de u2, o `refresh` do closure velho e a recarga de u2 que
    // o heal dispara quando o slot muda de dono.
    expect(getTeamSnapshot).toHaveBeenCalledTimes(4)
    await act(async () => { staleRefreshCall.resolve(snapshot) })
    // A resposta velha continua descartada: `team`/`hasSnapshot` nulos no frame em que ela chega.
    expect(seen.published?.team).toBeNull()
    expect(seen.published?.hasSnapshot).toBe(false)
    expect(screen.queryByText(/Ber Studio/)).toBeNull()
    expect(screen.queryByText(/eu@ber\.dev/)).toBeNull()

    await act(async () => { currentCall.resolve(otherSnapshot) })
    // O slot voltou a ser da conta vigente, então a resposta dela é a que publica.
    expect(seen.published?.team).toBe('Equipe do Irmão')
    expect(seen.published?.hasSnapshot).toBe(true)
    expect(seen.published?.loading).toBe(false)
    expect(screen.queryByText(/Ber Studio/)).toBeNull()
  })

  // R3-1: antes do heal, o `refresh` de um closure capturado antes da troca deixava `loading` preso
  // em `true` sem recuperação por re-render (o esqueleto da Task 8 não saía nunca). O caso é vermelho
  // em `loading` — não por timeout nem por erro de mock — se o efeito não re-entra.
  it('refresh de closure antigo não deixa loading preso para a conta vigente', async () => {
    const firstCall = deferred()
    const currentCall = deferred()
    const staleRefreshCall = deferred()
    const reloadCall = deferred()
    vi.mocked(getTeamSnapshot)
      .mockReturnValueOnce(firstCall.promise)
      .mockReturnValueOnce(currentCall.promise)
      .mockReturnValueOnce(staleRefreshCall.promise)
      .mockReturnValueOnce(reloadCall.promise)
    const view = renderWithSession(session, () => <StateProbe />)
    await waitFor(() => expect(seen.published?.loading).toBe(true))
    const refreshDeU1 = seen.value!.refresh

    view.rerender(sessionTree(otherSession, () => <StateProbe />))
    await act(async () => { void refreshDeU1() })

    // O closure velho tomou o slot: a resposta dele não publica nada da conta antiga e o esqueleto
    // continua de pé (é o estado que o caso acima caracteriza).
    await act(async () => { staleRefreshCall.resolve(snapshot) })
    expect(seen.published?.team).toBeNull()
    expect(seen.published?.hasSnapshot).toBe(false)
    expect(seen.published?.loading).toBe(true)

    // Aqui está o heal: a carga vigente ainda tem resposta pendente e resolvê-la tem de publicar u2 e
    // soltar o `loading` — sem depender de um re-render por troca de sessão.
    await act(async () => { currentCall.resolve(otherSnapshot) })
    expect(seen.published?.loading).toBe(false)
    expect(seen.published?.hasSnapshot).toBe(true)
    expect(seen.published?.team).toBe('Equipe do Irmão')
    expect(seen.published?.members).toBe(1)
    expect(seen.published?.invites).toBe(1)

    // Par: a recarga extra de u2 continua atrasada e, quando chega, não despublica a conta vigente.
    await act(async () => { reloadCall.resolve({ ...otherSnapshot, team: null }) })
    expect(seen.published?.hasSnapshot).toBe(true)
    expect(seen.published?.team).toBe('Equipe do Irmão')
    expect(seen.published?.loading).toBe(false)
    expect(getTeamSnapshot).toHaveBeenCalledTimes(4)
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
