import { requireSupabase, throwDbError } from '../lib/db'
import type { CreatedTeamInvite, InvitePreview, LeadConflict, TeamSnapshot } from '../types/team'

// Frases levantadas pelas RPCs de equipe (Seção 4 da 0011). Preservá-las é o que
// faz a UI explicar "esta conta já tem equipe" em vez de "Registro duplicado.".
// Lista de frases completas, lançadas antes de `throwDbError`; a outra metade — quem chega ao
// tradutor genérico sem passar por aqui — está em `PASSTHROUGH_MARKERS` (`src/lib/db.ts`).
const TEAM_DOMAIN_ERRORS = [
  'Sessão autenticada necessária.',
  'Esta conta já pertence a uma equipe.',
  'Esta conta já pertence a outra equipe.',
  'Nenhuma equipe ativa para esta conta.',
  'Ative sua equipe antes de convidar pessoas.',
  'Informe um nome de equipe com pelo menos 2 caracteres.',
  'Informe um e-mail válido para o convite.',
  'Essa pessoa já é membro da equipe.',
  'Já existe um convite pendente para esse e-mail.',
  'Convite não encontrado ou não está mais pendente.',
  'Convite inválido.',
  'Este convite já foi utilizado ou revogado.',
  'Este convite expirou. Peça um novo ao administrador.',
  'Este convite foi emitido para outro e-mail.',
] as const

function handleRpcError(error: { message: string } | null): void {
  if (!error) return
  const domain = TEAM_DOMAIN_ERRORS.find((message) => error.message.includes(message))
  if (domain) throw new Error(domain)
  throwDbError(error)
}

async function callRpc<T>(name: string, args: Record<string, unknown>): Promise<T> {
  const { data, error } = await requireSupabase().rpc(name, args)
  handleRpcError(error)
  if (data === null || data === undefined) {
    throw new Error('O servidor retornou uma resposta vazia. Tente novamente.')
  }
  return data as T
}

async function callVoidRpc(name: string, args: Record<string, unknown>): Promise<void> {
  const { error } = await requireSupabase().rpc(name, args)
  handleRpcError(error)
}

export async function getTeamSnapshot(): Promise<TeamSnapshot> {
  return await callRpc<TeamSnapshot>('list_team_snapshot', {})
}

export async function createOwnTeam(name: string): Promise<string> {
  return await callRpc<string>('create_own_team', { p_name: name.trim() })
}

export async function renameTeam(name: string): Promise<void> {
  await callVoidRpc('rename_team', { p_name: name.trim() })
}

/**
 * Sai da própria equipe (`leave_team()` em 0012). Self-scoped de propósito: a RPC não recebe
 * usuário nem equipe, então não existe caminho por aqui para remover outra pessoa. Sem corpo de
 * resposta para validar — `callVoidRpc` só olha `error`, e `data: null` é o estado normal de
 * sucesso de uma função `returns void`.
 */
export async function leaveTeam(): Promise<void> {
  await callVoidRpc('leave_team', {})
}

export async function createTeamInvite(email: string): Promise<CreatedTeamInvite> {
  return await callRpc<CreatedTeamInvite>('create_team_invite', { p_email: email.trim() })
}

export async function revokeTeamInvite(inviteId: string): Promise<void> {
  await callVoidRpc('revoke_team_invite', { p_invite_id: inviteId })
}

export async function previewTeamInvite(token: string): Promise<InvitePreview> {
  return await callRpc<InvitePreview>('preview_team_invite', { p_token: token })
}

export async function acceptTeamInvite(token: string): Promise<string> {
  return await callRpc<string>('accept_team_invite', { p_token: token })
}

export async function findLeadConflict(input: {
  phone?: string | null
  whatsapp?: string | null
  email?: string | null
  instagram?: string | null
}): Promise<LeadConflict[]> {
  const { data, error } = await requireSupabase().rpc('find_lead_conflict', {
    p_phone: input.phone?.trim() || null,
    p_whatsapp: input.whatsapp?.trim() || null,
    p_email: input.email?.trim() || null,
    p_instagram: input.instagram?.trim() || null,
  })
  handleRpcError(error)
  return (data ?? []) as LeadConflict[]
}
