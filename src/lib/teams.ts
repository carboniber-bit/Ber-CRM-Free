import {
  TEAM_INVITE_TTL_DAYS,
  type InvitePreview,
  type TeamInvite,
  type TeamMember,
  type TeamSnapshot,
} from '../types/team'

export const UNKNOWN_AUTHOR_LABEL = 'Autor anterior'

export function teamInviteUrl(baseUrl: string, token: string): string {
  return `${baseUrl.replace(/\/+$/, '')}/convite/${encodeURIComponent(token)}`
}

export function isTeamSnapshotReady(snapshot: TeamSnapshot | null): boolean {
  return Boolean(snapshot?.team)
}

export function teamMemberName(members: TeamMember[], userId: string | null | undefined): string {
  if (!userId) return UNKNOWN_AUTHOR_LABEL
  const match = members.find((member) => member.user_id === userId)
  return match?.full_name ?? match?.email ?? UNKNOWN_AUTHOR_LABEL
}

export function isInviteExpired(invite: Pick<TeamInvite, 'expires_at'>, nowIso: string): boolean {
  return new Date(invite.expires_at).getTime() <= new Date(nowIso).getTime()
}

export function inviteDisplayStatus(
  invite: Pick<TeamInvite, 'status' | 'expires_at'>,
  nowIso: string,
): InvitePreview['status'] {
  if (invite.status === 'pending' && isInviteExpired(invite, nowIso)) return 'expired'
  return invite.status
}

export function formatInviteExpiry(iso: string): string {
  return new Intl.DateTimeFormat('pt-BR', { dateStyle: 'short', timeStyle: 'short' }).format(
    new Date(iso),
  )
}

export function buildInviteEmailDraft(input: {
  teamName: string
  inviterName: string | null
  inviteeEmail: string
  url: string
}): { subject: string; body: string } {
  const who = input.inviterName?.trim() || 'Um administrador'
  return {
    subject: `Convite para a equipe ${input.teamName} no Ber CRM`,
    body: [
      `Olá!`,
      ``,
      `${who} convidou ${input.inviteeEmail} para participar da equipe "${input.teamName}" no Ber CRM.`,
      `Abra o link abaixo, crie sua conta (ou entre) e aceite o convite:`,
      ``,
      input.url,
      ``,
      `O convite expira em ${TEAM_INVITE_TTL_DAYS} dias e só pode ser usado uma vez.`,
      `O convite é enviado manualmente por quem administra a equipe — o sistema não envia e-mails.`,
    ].join('\n'),
  }
}
