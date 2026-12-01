import { useCallback, useEffect, useState, type ReactNode } from 'react'
import { useAuth } from '../../hooks/useAuth'
import { isTeamSnapshotReady } from '../../lib/teams'
import { getTeamSnapshot } from '../../services/teamService'
import type { TeamSnapshot } from '../../types/team'
import { TeamContext, type TeamContextValue } from './teamContext'

const FALLBACK_ERROR = 'Não foi possível carregar a equipe.'

export function TeamProvider({ children }: { children: ReactNode }) {
  const { session } = useAuth()
  const userId = session?.user.id ?? null
  const [snapshot, setSnapshot] = useState<TeamSnapshot | null>(null)
  const [error, setError] = useState<string | null>(null)
  // Só escrito na continuação do await: assim `loading` é derivado e o efeito não faz
  // setState síncrono (react/set-state-in-effect), que custaria um render extra por sessão.
  const [loadedFor, setLoadedFor] = useState<string | null>(null)

  const load = useCallback(async () => {
    if (!userId) return
    try {
      const next = await getTeamSnapshot()
      // Contrato de `list_team_snapshot`: `team: null` é o estado "conta sem equipe", não um
      // erro. Publicar só snapshot pronto deixa `snapshot !== null` significando
      // "equipe ativa carregada" — o mesmo teste que as Tasks 8/9/10 fazem com `team`.
      setSnapshot(isTeamSnapshotReady(next) ? next : null)
      setError(null)
    } catch (e) {
      setSnapshot(null)
      setError(e instanceof Error ? e.message : FALLBACK_ERROR)
    } finally {
      setLoadedFor(userId)
    }
  }, [userId])

  useEffect(() => {
    if (!userId) return
    // Busca no mount obriga o setState dentro do `load`: é o mesmo padrão de
    // ContractPanel/LeadEditPage/ExpensePanel, que já somam ~10 avisos no baseline do lint.
    // Suprime-se só aqui para não crescer o baseline (27 warnings).
    // oxlint-disable-next-line react/set-state-in-effect
    void load()
  }, [userId, load])

  // Sem sessão não há o que publicar: derivar no render, em vez de limpar o estado no
  // efeito, esconde na hora o snapshot da conta que acabou de sair sem re-renderizar.
  const published = userId ? snapshot : null
  const publishedError = userId ? error : null
  const loading = userId !== null && loadedFor !== userId

  const value: TeamContextValue = {
    snapshot: published,
    team: published?.team ?? null,
    members: published?.members ?? [],
    invites: published?.invites ?? [],
    loading,
    error: publishedError,
    refresh: load,
  }

  return <TeamContext.Provider value={value}>{children}</TeamContext.Provider>
}
