import { beforeEach, describe, expect, it, vi } from 'vitest'

const db = vi.hoisted(() => ({ rpc: vi.fn() }))
vi.mock('../lib/db', async (importOriginal) => {
  const actual = await importOriginal<typeof import('../lib/db')>()
  return { ...actual, requireSupabase: vi.fn(() => ({ rpc: db.rpc })) }
})

import {
  acceptTeamInvite, createOwnTeam, createTeamInvite, findLeadConflict,
  getTeamSnapshot, previewTeamInvite, renameTeam, revokeTeamInvite,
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
