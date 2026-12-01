import { useCallback, useEffect, useMemo, useState, type ReactNode } from 'react'
import { useAuth } from '../../hooks/useAuth'
import { isTeamSnapshotReady } from '../../lib/teams'
import { getTeamSnapshot } from '../../services/teamService'
import type { TeamInvite, TeamMember, TeamSnapshot } from '../../types/team'
import { TeamContext, type TeamContextValue } from './teamContext'

const FALLBACK_ERROR = 'Não foi possível carregar a equipe.'
// Listas de módulo, não por render: `?? []` novo a cada render daria identidade instável a
// `members`, e a Task 12 vai colocar `members` num array de dependências.
const NO_MEMBERS: TeamMember[] = []
const NO_INVITES: TeamInvite[] = []

// O estado carrega o dono dos dados publicados (`ownerId`) e o dono da requisição em voo
// (`inflight`). Assim não existe estado "sujo" a limpar: publicação é derivada, não escrita.
// Custo do slot único de `inflight`: `refresh()` de um closure capturado antes da troca de sessão toma
// o slot e a resposta da carga vigente é descartada — nada da conta anterior é publicado (caso
// "refresh de closure antigo consulta e não publica a conta antiga para a vigente"; contra o código de
// `2a0cd3f`, onde a mesma chamada era no-op, ver `t7fix2-round1-comportamento.log`). O que o heal de
// R3-1 corrige é a outra metade desse custo: o `loading` preso, re-entrando o efeito por `needsLoad`.
interface TeamState {
  ownerId: string | null
  inflight: string | null
  snapshot: TeamSnapshot | null
  error: string | null
}

const NO_DATA: TeamState = { ownerId: null, inflight: null, snapshot: null, error: null }

export function TeamProvider({ children }: { children: ReactNode }) {
  const { session } = useAuth()
  const userId = session?.user.id ?? null
  const [state, setState] = useState<TeamState>(NO_DATA)

  // Publicação derivada do dono, no render: `mine` compara o dono gravado no estado com a sessão
  // deste render, então o que outra conta escreveu não chega ao contexto — não há o que limpar em
  // efeito. Medido no RED desta rodada com sonda de commit (`t7fix2-red.log:29` para u1→u2 e
  // `:48` para u1→sessão nula): com a limpeza em `useEffect` de `2a0cd3f`, `afterSwitch` tinha frame
  // com `hasSnapshot:true` e `team` da conta anterior; com a derivação os dois casos fecham.
  // `loading` sai da mesma derivação, e é isso que faz o primeiro frame de uma identidade nova já
  // ser `loading:true` (medido como `frames[0]` no caso "a resposta atrasada não derruba o loading
  // da carga vigente"; o mutante 5, `loading = reloading`, quebra exatamente ali).
  const mine = state.ownerId === userId
  const reloading = userId !== null && state.inflight === userId
  const snapshot = mine ? state.snapshot : null
  const error = mine && !reloading ? state.error : null
  const loading = reloading || (userId !== null && state.ownerId !== userId)
  // R3-1: condição de re-entrada derivada no render, coerente com a publicação acima. O slot único de
  // `inflight` ainda é tomado por um `refresh` de closure antigo, mas quando ninguém está carregando
  // **esta** conta o efeito recarrega em vez de deixar `loading` preso sem recuperação. Medido no RED
  // de `refresh de closure antigo não deixa loading preso para a conta vigente`; sem o termo
  // `state.inflight !== userId` o valor não muda quando o slot muda de dono e o efeito não re-entra,
  // e sem `state.ownerId !== userId` toda carga resolvida vira recarga infinita.
  // Custo que sobra e não tem teste: a recarga de recuperação emite um RPC extra para a mesma conta, e
  // se essa recarga falhar **antes** de a boa resposta chegar ela limpa o slot (`inflight: null`) e a
  // resposta boa é barrada pelo gate de escrita — fica o `error` no lugar do snapshot. Aceito no ruling
  // de R3-1 (trocar o slot por geração por usuário é redesign, não heal); registrar no relatório do WP4.
  const needsLoad = userId !== null && state.ownerId !== userId && state.inflight !== userId

  const load = useCallback(async () => {
    // Gate de entrada: sem sessão não se consulta nada. Medido no mutante 1 (`t7fix2-mutants.log:1`):
    // sem esta linha o caso "refresh sem sessão não consulta e não publica loading" falha em
    // `toHaveBeenCalledTimes(0)` — a RPC roda 1× sem sessão.
    if (!userId) return
    setState((prev) => (prev.inflight === userId ? prev : { ...prev, inflight: userId }))
    try {
      const next = await getTeamSnapshot()
      // Toda escrita é funcional e gated por `inflight`: a resposta de uma conta que já não é a
      // carga vigente não muda o estado. Medido no mutante 2 (escrita de sucesso incondicional):
      // quebra o frame com `hasSnapshot` aberto pelo retorno para u1, no caso "a resposta atrasada
      // não derruba o loading da carga vigente", e o caso "descarta a resposta atrasada da conta
      // anterior" — 3 casos vermelhos (`t7fix2-mutant-2.log`).
      setState((prev) => prev.inflight === userId
        ? {
          ownerId: userId,
          inflight: null,
          // Contrato de `list_team_snapshot`: `team: null` é o estado "conta sem equipe", não um
          // erro. Publicar só snapshot pronto deixa `snapshot !== null` significando
          // "equipe ativa carregada" — a mesma leitura que as Tasks 8/9/10 fazem de `team`.
          snapshot: isTeamSnapshotReady(next) ? next : null,
          error: null,
        }
        : prev)
    } catch (e) {
      setState((prev) => prev.inflight === userId
        ? { ownerId: userId, inflight: null, snapshot: null, error: e instanceof Error ? e.message : FALLBACK_ERROR }
        : prev)
    }
  }, [userId])

  useEffect(() => {
    if (!userId || !needsLoad) return
    // O corpo do efeito não escreve estado: só dispara a carga da conta deste render. A regra ancora
    // na linha do `void load()` porque `load` escreve: medido em `npx oxlint` sem a diretiva
    // (`t7fix2-lint-nodirective.log`) → 29 warnings, e o único do arquivo é o deste `void load()`.
    // Com a diretiva → 28 warnings / 0 errors no projeto e 0 em `npx oxlint src/components/teams`
    // (`t7fix2-lint-final.log`). `react(refs)` é zero neste arquivo: o de `2a0cd3f` tem 2 diretivas
    // e, sem a de refs, 1 aviso `react(refs)` em `:27:12` (`t7fix2-lint-round1.log`).
    // oxlint-disable-next-line react/set-state-in-effect
    void load()
  }, [userId, load, needsLoad])

  const value = useMemo<TeamContextValue>(() => ({
    snapshot,
    team: snapshot?.team ?? null,
    members: snapshot?.members ?? NO_MEMBERS,
    invites: snapshot?.invites ?? NO_INVITES,
    loading,
    error,
    refresh: load,
  }), [snapshot, loading, error, load])

  return <TeamContext.Provider value={value}>{children}</TeamContext.Provider>
}
