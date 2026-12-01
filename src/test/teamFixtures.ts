import type { TeamContextValue } from '../components/teams/teamContext'
import type { Team, TeamMember, TeamSnapshot } from '../types/team'

export const FIRST_MEMBER_ID = '00000000-0000-0000-0000-000000000201'
export const SECOND_MEMBER_ID = '00000000-0000-0000-0000-000000000202'

export const teamFixture: Team = {
  id: '00000000-0000-0000-0000-000000000301',
  name: 'Ber Studio',
  founder_user_id: FIRST_MEMBER_ID,
  created_at: '2026-11-20T12:00:00Z',
  updated_at: '2026-11-20T12:00:00Z',
}

export const memberFixtures: TeamMember[] = [
  { user_id: FIRST_MEMBER_ID, email: 'eu@ber.dev', full_name: 'Bernardo', role: 'admin', joined_at: '2026-11-20T12:00:00Z' },
  { user_id: SECOND_MEMBER_ID, email: 'irmao@ber.dev', full_name: null, role: 'admin', joined_at: '2026-11-21T12:00:00Z' },
]

export function teamValueFixture(overrides: Partial<TeamContextValue> = {}): TeamContextValue {
  const members = overrides.members ?? memberFixtures
  const snapshot: TeamSnapshot | null = members.length > 0
    ? { team: teamFixture, members, invites: [], generated_at: '2026-11-30T12:00:00Z' }
    : null
  return {
    snapshot,
    team: members.length > 0 ? teamFixture : null,
    members,
    invites: [],
    loading: false,
    error: null,
    refresh: async () => {},
    ...overrides,
  }
}
