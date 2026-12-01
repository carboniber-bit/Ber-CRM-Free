import { useContext } from 'react'
import { TeamContext, type TeamContextValue } from '../components/teams/teamContext'

export function useTeamContext(): TeamContextValue {
  const context = useContext(TeamContext)
  if (!context) throw new Error('useTeamContext deve ser usado dentro de <TeamProvider>.')
  return context
}
