import { beforeEach, describe, expect, it, vi } from 'vitest'

const db = vi.hoisted(() => ({ rpc: vi.fn() }))
vi.mock('../lib/db', async (importOriginal) => {
  const actual = await importOriginal<typeof import('../lib/db')>()
  return { ...actual, requireSupabase: vi.fn(() => ({ rpc: db.rpc })) }
})

import {
  acceptTeamInvite, createOwnTeam, createTeamInvite, findLeadConflict,
  getTeamSnapshot, leaveTeam, previewTeamInvite, renameTeam, revokeTeamInvite,
} from './teamService'
import type { TeamSnapshot } from '../types/team'

const snapshot: TeamSnapshot = {
  team: {
    id: 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
    name: 'Ber Studio',
    founder_user_id: 'uu1',
    created_at: '2026-11-30T12:00:00Z',
    updated_at: '2026-11-30T12:00:00Z',
  },
  members: [{ user_id: 'uu1', email: 'eu@ber.dev', full_name: 'Bernardo', role: 'admin', joined_at: '2026-11-30T12:00:00Z' }],
  invites: [],
  generated_at: '2026-11-30T12:00:00Z',
}

describe('teamService', () => {
  beforeEach(() => {
    db.rpc.mockReset()
  })

  it('carrega o snapshot pela RPC sem filtrar no cliente', async () => {
    db.rpc.mockResolvedValue({ data: snapshot, error: null })
    await expect(getTeamSnapshot()).resolves.toEqual(snapshot)
    expect(db.rpc).toHaveBeenCalledWith('list_team_snapshot', {})
  })

  it('repassa a frase pt-BR da RPC em vez da mensagem genérica', async () => {
    db.rpc.mockResolvedValue({
      data: null,
      error: { message: 'Esta conta já pertence a uma equipe.' },
    })
    await expect(createOwnTeam('Outra')).rejects.toThrow('Esta conta já pertence a uma equipe.')
  })

  it('cria equipe devolvendo o uuid', async () => {
    db.rpc.mockResolvedValue({ data: 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', error: null })
    await expect(createOwnTeam('  Ber Studio  ')).resolves.toBe('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa')
    expect(db.rpc).toHaveBeenCalledWith('create_own_team', { p_name: 'Ber Studio' })
  })

  it('falha quando a RPC de valor retorna null sem erro', async () => {
    db.rpc.mockResolvedValue({ data: null, error: null })
    await expect(createTeamInvite('irmao@ber.dev')).rejects.toThrow(
      'O servidor retornou uma resposta vazia. Tente novamente.',
    )
    expect(db.rpc).toHaveBeenCalledWith('create_team_invite', { p_email: 'irmao@ber.dev' })
  })

  it('aceita convite passando o token cru', async () => {
    db.rpc.mockResolvedValue({ data: 'team-uuid', error: null })
    await expect(acceptTeamInvite('abc123')).resolves.toBe('team-uuid')
    expect(db.rpc).toHaveBeenCalledWith('accept_team_invite', { p_token: 'abc123' })
  })

  it('normaliza os quatro argumentos de find_lead_conflict', async () => {
    db.rpc.mockResolvedValue({ data: [], error: null })
    await expect(findLeadConflict({ phone: '21 99999-0000' })).resolves.toEqual([])
    expect(db.rpc).toHaveBeenCalledWith('find_lead_conflict', {
      p_phone: '21 99999-0000',
      p_whatsapp: null,
      p_email: null,
      p_instagram: null,
    })
  })

  it('revoga convite sem exigir corpo de resposta', async () => {
    db.rpc.mockResolvedValue({ data: null, error: null })
    await expect(revokeTeamInvite('i1')).resolves.toBeUndefined()
    expect(db.rpc).toHaveBeenCalledWith('revoke_team_invite', { p_invite_id: 'i1' })
  })

  it('preview usa a RPC e devolve o jsonb', async () => {
    db.rpc.mockResolvedValue({
      data: { team_name: 'Ber Studio', invited_by_name: null, email: 'x@y.z', status: 'pending', expires_at: 'e', is_mine: false },
      error: null,
    })
    await expect(previewTeamInvite('tok')).resolves.toMatchObject({ team_name: 'Ber Studio' })
    expect(db.rpc).toHaveBeenCalledWith('preview_team_invite', { p_token: 'tok' })
  })

  it('rename propaga erro de equipe inativa', async () => {
    db.rpc.mockResolvedValue({ data: null, error: { message: 'Nenhuma equipe ativa para esta conta.' } })
    await expect(renameTeam('Novo')).rejects.toThrow('Nenhuma equipe ativa para esta conta.')
    expect(db.rpc).toHaveBeenCalledWith('rename_team', { p_name: 'Novo' })
  })

  // `leave_team()` é `returns void` (ruling 3 do brief): o par do caso
  // "falha quando a RPC de valor retorna null sem erro" (linha 53) NÃO existe aqui —
  // `callVoidRpc` (teamService.ts:41-44) só olha `error`, então `data: null` sem erro é o
  // estado normal de sucesso, não uma falha a assertar.
  it('sai da equipe sem exigir corpo de resposta', async () => {
    db.rpc.mockResolvedValue({ data: null, error: null })
    await expect(leaveTeam()).resolves.toBeUndefined()
    expect(db.rpc).toHaveBeenCalledWith('leave_team', {})
  })

  it('leave repassa a frase de equipe inativa', async () => {
    db.rpc.mockResolvedValue({ data: null, error: { message: 'Nenhuma equipe ativa para esta conta.' } })
    await expect(leaveTeam()).rejects.toThrow('Nenhuma equipe ativa para esta conta.')
    expect(db.rpc).toHaveBeenCalledWith('leave_team', {})
  })

  it('não deixa a frase do leave cair no tradutor genérico', async () => {
    // A frase embrulhada em contexto é o formato que `PASSTHROUGH_MARKERS` (db.ts:14-20) foi
    // escrito para sobreviver — e o que o `raise` da 0012 produz chega assim quando o Postgres
    // acrescenta o próprio cabeçalho. embrulhada, ela NÃO casa com a frase inteira de
    // TEAM_DOMAIN_ERRORS (teamService.ts:12, que termina em ponto), então `handleRpcError` cai em
    // `throwDbError` e o que salva a pessoa do genérico é só o marcador 'Nenhuma equipe ativa'.
    // É o caso que mata a mutação "alguém tirou o marcador de db.ts:20" — o par de cima, com a
    // frase exata, seria verde mesmo sem ele. As duas cordas existem de propósito; cada caso
    // prende uma.
    db.rpc.mockResolvedValue({
      data: null,
      error: {
        message: 'Nenhuma equipe ativa para esta conta: a linha de team_members não existe.',
        details: null,
        hint: null,
        code: 'P0001',
      },
    })
    await expect(leaveTeam()).rejects.toThrow('Nenhuma equipe ativa para esta conta')
    await expect(leaveTeam()).rejects.not.toThrow('Não foi possível concluir a operação.')
    expect(db.rpc).toHaveBeenCalledWith('leave_team', {})
  })

  it('repassa o convite pendente em vez do "Registro duplicado." do 23505', async () => {
    // O raise de 0011:371 sai com errcode 23505, então o `code` que chega aqui é de unique violation.
    // Sem a frase em TEAM_DOMAIN_ERRORS (teamService.ts:17) o erro escapa para o tradutor genérico e a
    // pessoa lê "Registro duplicado." num convite que apenas já está pendente — e nada no 23505 diz
    // isso. É o par negativo do assert de cima, não um enfeite.
    db.rpc.mockResolvedValue({
      data: null,
      error: {
        message: 'Já existe um convite pendente para esse e-mail.',
        details: null,
        hint: null,
        code: '23505',
      },
    })
    await expect(createTeamInvite('irmao@ber.dev')).rejects.toThrow(
      'Já existe um convite pendente para esse e-mail.',
    )
    await expect(createTeamInvite('irmao@ber.dev')).rejects.not.toThrow('Registro duplicado.')
    await expect(createTeamInvite('irmao@ber.dev')).rejects.not.toThrow('permissão de acesso.')
    expect(db.rpc).toHaveBeenCalledWith('create_team_invite', { p_email: 'irmao@ber.dev' })
  })

  it('traduz a frase do convite pendente mesmo embrulhada no texto do índice', async () => {
    // O `includes` do match é o que segura o payload real do Postgres, que costuma vir com detalhe
    // de índice/chave junto da mensagem levantada pela RPC.
    db.rpc.mockResolvedValue({
      data: null,
      error: {
        message: 'Já existe um convite pendente para esse e-mail.',
        details: 'Key (team_id, email)=(aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa, irmao@ber.dev) still has a pending row.',
        hint: null,
        code: '23505',
      },
    })
    await expect(createTeamInvite('  irmao@ber.dev  ')).rejects.toThrow(
      'Já existe um convite pendente para esse e-mail.',
    )
    expect(db.rpc).toHaveBeenCalledWith('create_team_invite', { p_email: 'irmao@ber.dev' })
  })
})
