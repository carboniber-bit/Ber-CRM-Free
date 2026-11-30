import { describe, expect, it } from 'vitest'
import {
  buildInviteEmailDraft,
  isInviteExpired,
  isTeamSnapshotReady,
  teamInviteUrl,
  teamMemberName,
  UNKNOWN_AUTHOR_LABEL,
} from './teams'
import type { TeamMember, TeamSnapshot } from '../types/team'

const member: TeamMember = {
  user_id: '11111111-1111-4111-8111-111111111111',
  email: 'eu@ber.dev',
  full_name: 'Bernardo',
  role: 'admin',
  joined_at: '2026-11-30T12:00:00Z',
}

const snapshot: TeamSnapshot = {
  team: {
    id: 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
    name: 'Ber Studio',
    founder_user_id: member.user_id,
    created_at: '2026-11-30T12:00:00Z',
    updated_at: '2026-11-30T12:00:00Z',
  },
  members: [member],
  invites: [],
  generated_at: '2026-11-30T12:00:00Z',
}

describe('teams helpers', () => {
  it('monta a URL do convite a partir da origem e do token', () => {
    expect(teamInviteUrl('https://ber-crm.vercel.app/', 'ab12')).toBe(
      'https://ber-crm.vercel.app/convite/ab12',
    )
    expect(teamInviteUrl('https://ber-crm.vercel.app/', 'a+b/c')).toBe(
      'https://ber-crm.vercel.app/convite/a%2Bb%2Fc',
    )
  })

  it('considera o snapshot pronto apenas com equipe carregada', () => {
    expect(isTeamSnapshotReady(snapshot)).toBe(true)
    expect(isTeamSnapshotReady(null)).toBe(false)
    expect(isTeamSnapshotReady({ ...snapshot, team: null })).toBe(false)
  })

  it('resolve o nome do responsável e usa rótulo honesto para autor desconhecido', () => {
    expect(teamMemberName([member], member.user_id)).toBe('Bernardo')
    expect(teamMemberName([member], null)).toBe(UNKNOWN_AUTHOR_LABEL)
    expect(teamMemberName([member], '99999999-9999-4999-8999-999999999999')).toBe(
      UNKNOWN_AUTHOR_LABEL,
    )
  })

  it('trata convite expirado pela data, não pelo status', () => {
    const invite = {
      id: 'i1',
      email: 'irmao@ber.dev',
      role: 'admin' as const,
      status: 'pending' as const,
      created_at: '2026-11-20T12:00:00Z',
      accepted_at: null,
      invited_by_name: 'Bernardo',
      expires_at: '2026-11-27T12:00:00Z',
    }
    expect(isInviteExpired(invite, '2026-11-30T00:00:00Z')).toBe(true)
    expect(isInviteExpired(invite, '2026-11-27T12:00:00Z')).toBe(true)
    expect(isInviteExpired({ ...invite, expires_at: '2026-12-05T12:00:00Z' }, '2026-11-30T00:00:00Z')).toBe(false)
  })

  it('gera rascunho de convite com link e sem prometer envio automático', () => {
    const draft = buildInviteEmailDraft({
      teamName: 'Ber Studio',
      inviterName: 'Bernardo',
      inviteeEmail: 'irmao@ber.dev',
      url: 'https://ber-crm.vercel.app/convite/ab12',
    })
    expect(draft.subject).toContain('Ber Studio')
    expect(draft.body).toContain('https://ber-crm.vercel.app/convite/ab12')
    expect(draft.body).toContain('irmao@ber.dev')
    expect(draft.body).toContain('expira em 7 dias')
    expect(draft.body).toContain('o sistema não envia e-mails')
    expect(draft.body).not.toMatch(/envio\s+autom|automaticamente/i)
  })

  it('usa rótulo honesto quando quem administra a equipe não tem nome', () => {
    const draft = buildInviteEmailDraft({
      teamName: 'Ber Studio',
      inviterName: null,
      inviteeEmail: 'amigo@ber.dev',
      url: 'https://ber-crm.vercel.app/convite/ab12',
    })
    expect(draft.body).toContain('Um administrador convidou amigo@ber.dev')
    expect(UNKNOWN_AUTHOR_LABEL).toBe('Autor anterior')
  })
})
