import { useCallback, useEffect, useMemo, useRef, useState, type ReactNode } from 'react'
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

export function TeamProvider({ children }: { children: ReactNode }) {
  const { session } = useAuth()
  const userId = session?.user.id ?? null
  const [snapshot, setSnapshot] = useState<TeamSnapshot | null>(null)
  const [loading, setLoading] = useState(false)
  const [error, setError] = useState<string | null>(null)

  const userIdRef = useRef(userId)
  // Sincronizado no render: a identidade da resposta é a da chamada, não a do `finally`. Uma
  // resposta atrasada de outra conta é descartada — nada publicado, nada de `loading` preso.
  // Escrever o ref no render é o único ponto que conhece a sessão *deste* render: sincronizar
  // no efeito deixaria a microtask da conta anterior escrever antes da limpeza (C1). Sem esta
  // diretiva o arquivo custa 1 aviso (`react(refs)`), medido 30→29 com ela.
  // oxlint-disable-next-line react/refs
  userIdRef.current = userId

  const load = useCallback(async () => {
    // `refresh` pode ser segurado por um filho depois da troca de conta: sair sem escrever é
    // o que impede o `loading` de u1 de travar o de u2.
    if (!userId || userIdRef.current !== userId) return
    setLoading(true)
    setError(null)
    try {
      const next = await getTeamSnapshot()
      if (userIdRef.current !== userId) return
      // Contrato de `list_team_snapshot`: `team: null` é o estado "conta sem equipe", não um
      // erro. Publicar só snapshot pronto deixa `snapshot !== null` significando
      // "equipe ativa carregada" — a mesma leitura que as Tasks 8/9/10 fazem de `team`.
      setSnapshot(isTeamSnapshotReady(next) ? next : null)
    } catch (e) {
      if (userIdRef.current !== userId) return
      setSnapshot(null)
      setError(e instanceof Error ? e.message : FALLBACK_ERROR)
    } finally {
      if (userIdRef.current === userId) setLoading(false)
    }
  }, [userId])

  useEffect(() => {
    // Troca de conta no mesmo dispositivo, ou sessão que sumiu: o snapshot anterior nunca é
    // publicado enquanto a nova carga não chega, senão o gate `loading && !team` da Task 8/9
    // deixa passar a equipe de outra pessoa. `loading` é estado escrito (I1 pede `useState`
    // síncrono), então a limpeza não pode virar derivação no render e o aviso volta.
    // Medido em `npx oxlint`: 29 warnings no total, 18 deles react(set-state-in-effect) — os
    // três arquivos citados pela versão antiga deste comentário somam 4 (ContractPanel 2,
    // LeadEditPage 1, ExpensePanel 1), não "~10". Suprimido só aqui: o baseline fica em 29.
    // oxlint-disable-next-line react/set-state-in-effect
    setSnapshot(null)
    setError(null)
    if (!userId) {
      setLoading(false)
      return
    }
    void load()
  }, [userId, load])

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
