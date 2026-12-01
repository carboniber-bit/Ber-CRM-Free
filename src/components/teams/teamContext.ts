import { createContext } from 'react'
import type { Team, TeamInvite, TeamMember, TeamSnapshot } from '../../types/team'

export interface TeamContextValue {
  snapshot: TeamSnapshot | null
  team: Team | null
  members: TeamMember[]
  invites: TeamInvite[]
  loading: boolean
  error: string | null
  refresh: () => Promise<void>
}

export const TeamContext = createContext<TeamContextValue | null>(null)
