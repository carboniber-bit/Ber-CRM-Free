export type TeamRole = 'admin'

export type TeamInviteStatus = 'pending' | 'accepted' | 'revoked' | 'expired'

export interface Team {
  id: string
  name: string
  founder_user_id: string
  created_at: string
  updated_at: string
}

export interface TeamMember {
  user_id: string
  email: string | null
  full_name: string | null
  role: TeamRole
  joined_at: string
}

export interface TeamInvite {
  id: string
  email: string
  role: TeamRole
  status: TeamInviteStatus
  created_at: string
  accepted_at: string | null
  invited_by_name: string | null
  expires_at: string
}

export interface TeamSnapshot {
  team: Team | null
  members: TeamMember[]
  invites: TeamInvite[]
  generated_at: string
}

export interface CreatedTeamInvite {
  invite_id: string
  token: string
  email: string
  expires_at: string
}

export interface InvitePreview {
  team_name: string
  invited_by_name: string | null
  email: string
  status: TeamInviteStatus
  expires_at: string
  is_mine: boolean
}

export interface LeadConflict {
  field: 'phone' | 'email' | 'instagram'
  lead_id: string
  lead_name: string
  // Espelho do jsonb do RPC: `find_lead_conflict` devolve a chave `status` (0011:5486, dentro do
  // `jsonb_build_object` de 0011:5482, função criada em 0011:5472). O campo é contrato, não enfeite,
  // mas esta versão de UI não o mostra — o lugar seria a linha de conflito em LeadForm.tsx:293-296.
  status: string
  owner_id: string | null
  owner_name: string | null
}

export const TEAM_INVITE_STATUS_LABELS: Record<TeamInviteStatus, string> = {
  pending: 'Pendente',
  accepted: 'Aceito',
  revoked: 'Revogado',
  expired: 'Expirado',
}

export const TEAM_INVITE_TTL_DAYS = 7
