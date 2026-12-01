import type { TeamContextValue } from '../components/teams/teamContext'
import type { Team, TeamInvite, TeamMember, TeamSnapshot } from '../types/team'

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

// Identidades estáveis: `invites` e `refresh` são constantes de módulo, não valores novos por chamada,
// porque o contrato de `teamContext.ts:14-17` exige que as listas do valor não mudem de identidade a
// cada render. `refresh` é noop (não `vi.fn()`): nenhum consumidor atual do fixture asser a chamada
// — quem precisa de espião sobrescreve `refresh` no `overrides`.
const EMPTY_INVITES: TeamInvite[] = []
const NOOP_REFRESH = async () => {}

// `snapshot` e `team` são derivados de `members`. Quem sobrescreve `team` ou `snapshot` explicitamente
// assume a coerência dos três: o provider real nunca publica `snapshot: null` com `members` cheios, e
// o contrato de quando `snapshot === null` está em `src/components/teams/teamContext.ts:7-11`.
export function teamValueFixture(overrides: Partial<TeamContextValue> = {}): TeamContextValue {
  const members = overrides.members ?? memberFixtures
  const snapshot: TeamSnapshot | null = members.length > 0
    ? { team: teamFixture, members, invites: EMPTY_INVITES, generated_at: '2026-11-30T12:00:00Z' }
    : null
  return {
    snapshot,
    team: members.length > 0 ? teamFixture : null,
    members,
    invites: EMPTY_INVITES,
    loading: false,
    error: null,
    refresh: NOOP_REFRESH,
    ...overrides,
  }
}
