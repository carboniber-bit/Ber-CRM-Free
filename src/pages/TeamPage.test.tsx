// @vitest-environment jsdom
import { act, cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react'
import { afterEach, beforeEach, describe, expect, it, vi, type Mock } from 'vitest'
import { TeamContext, type TeamContextValue } from '../components/teams/teamContext'
import { ToastContext, type ToastKind } from '../hooks/useToast'
import { createOwnTeam, createTeamInvite, leaveTeam, renameTeam, revokeTeamInvite } from '../services/teamService'
import type { Team } from '../types/team'
import { TeamPage } from './TeamPage'

vi.mock('../services/teamService', () => ({
  createOwnTeam: vi.fn(),
  renameTeam: vi.fn(),
  createTeamInvite: vi.fn(),
  revokeTeamInvite: vi.fn(),
  leaveTeam: vi.fn(),
}))
vi.mock('../hooks/useAuth', () => ({
  useAuth: () => ({ user: { id: 'u1', email: 'eu@ber.dev' }, session: null, loading: false, signOut: vi.fn() }),
}))
// `../lib/db` só é consumido pelo caso que exercita o serviço real (23505 → frase pt-BR → toast); a página
// continua usando `../services/teamService` mockado acima.
const db = vi.hoisted(() => ({ rpc: vi.fn() }))
vi.mock('../lib/db', async (importOriginal) => {
  const actual = await importOriginal<typeof import('../lib/db')>()
  return { ...actual, requireSupabase: vi.fn(() => ({ rpc: db.rpc })) }
})

const HOUR = 3_600_000

const team: Team = {
  id: 'team-1', name: 'Ber Studio', founder_user_id: 'u1',
  created_at: '2026-11-20T12:00:00Z', updated_at: '2026-11-20T12:00:00Z',
}

function contextValue(overrides: Partial<TeamContextValue> = {}): TeamContextValue {
  return {
    snapshot: { team, members: [], invites: [], generated_at: '2026-11-30T12:00:00Z' },
    team,
    members: [
      { user_id: 'u1', email: 'eu@ber.dev', full_name: 'Bernardo', role: 'admin', joined_at: '2026-11-20T12:00:00Z' },
      { user_id: 'u2', email: 'irmao@ber.dev', full_name: null, role: 'admin', joined_at: '2026-11-21T12:00:00Z' },
    ],
    invites: [
      {
        id: 'i1', email: 'amigo@ber.dev', role: 'admin', status: 'pending',
        created_at: '2026-11-20T12:00:00Z', accepted_at: null, invited_by_name: 'Bernardo',
        expires_at: new Date(Date.now() + 30 * 24 * HOUR).toISOString(),
      },
      {
        id: 'i2', email: 'velho@ber.dev', role: 'admin', status: 'pending',
        created_at: '2026-11-01T12:00:00Z', accepted_at: null, invited_by_name: 'Bernardo',
        expires_at: new Date(Date.now() - 24 * HOUR).toISOString(),
      },
    ],
    loading: false,
    error: null,
    refresh: vi.fn().mockResolvedValue(undefined),
    ...overrides,
  }
}

type ToastFn = (message: string, kind?: ToastKind) => void

function toastSpy(): Mock<ToastFn> {
  return vi.fn<ToastFn>()
}

function shell(value: TeamContextValue, toast: Mock<ToastFn>) {
  return (
    <ToastContext.Provider value={{ toast }}>
      <TeamContext.Provider value={value}>
        <TeamPage />
      </TeamContext.Provider>
    </ToastContext.Provider>
  )
}

function renderPage(value: TeamContextValue, toast = toastSpy()) {
  return render(shell(value, toast))
}

describe('TeamPage', () => {
  afterEach(() => {
    cleanup()
    vi.useRealTimers()
  })
  beforeEach(() => {
    vi.clearAllMocks()
    db.rpc.mockReset()
  })

  it('pede o nome da equipe quando ainda não existe equipe', () => {
    renderPage(contextValue({ team: null, snapshot: null, members: [], invites: [] }))
    expect(screen.getByLabelText('Nome da equipe')).toBeTruthy()
    expect(screen.getByRole('button', { name: 'Criar equipe' }).hasAttribute('disabled')).toBe(true)
  })

  it('mostra o esqueleto enquanto a equipe nova carrega', () => {
    const { container } = renderPage(contextValue({ team: null, snapshot: null, members: [], invites: [], loading: true }))
    expect(container.querySelector('.animate-pulse')).toBeTruthy()
    expect(screen.queryByLabelText('Nome da equipe')).toBeNull()
  })

  it('mantém a equipe na tela enquanto o refresh recarrega', () => {
    const { container } = renderPage(contextValue({ loading: true }))
    expect(container.querySelector('.animate-pulse')).toBeNull()
    expect(screen.getByText('Bernardo')).toBeTruthy()
  })

  it('avisa o erro do refresh sem esconder a equipe carregada', () => {
    // O gate `error && !team` só avisava quando não havia nada na tela: com equipe carregada, um
    // refresh que falhava não deixava sinal nenhum e a pessoa continuava lendo um snapshot velho
    // como se fosse novo. Os dois lados são o produto: o aviso aparece E a lista continua embaixo.
    renderPage(contextValue({ error: 'Não foi possível carregar a equipe.' }))
    expect(screen.getByRole('alert').textContent).toContain('Não foi possível carregar a equipe.')
    expect(screen.getByRole('button', { name: 'Tentar novamente' })).toBeTruthy()
    expect(screen.getByText('Bernardo')).toBeTruthy()
    expect(screen.getByText('irmao@ber.dev')).toBeTruthy()
    expect(screen.getByText(/2 pessoas compartilham os mesmos cadastros/)).toBeTruthy()
  })

  it('cria a equipe com o nome digitado e recarrega o snapshot', async () => {
    const value = contextValue({ team: null, snapshot: null, members: [], invites: [] })
    vi.mocked(createOwnTeam).mockResolvedValue('team-1')
    renderPage(value)
    fireEvent.change(screen.getByLabelText('Nome da equipe'), { target: { value: 'Ber Studio' } })
    await act(async () => {
      fireEvent.click(screen.getByRole('button', { name: 'Criar equipe' }))
    })
    await waitFor(() => expect(createOwnTeam).toHaveBeenCalledWith('Ber Studio'))
    expect(value.refresh).toHaveBeenCalledTimes(1)
  })

  it('mostra membros pelo nome ou e-mail e o status real de cada convite', () => {
    renderPage(contextValue())
    expect(screen.getByText('Bernardo')).toBeTruthy()
    expect(screen.getByText('irmao@ber.dev')).toBeTruthy()
    // i1 expira em dezembro, i2 já passou do expires_at: o rótulo vem de inviteDisplayStatus,
    // não do status cru da tabela.
    expect(screen.getByText(/Pendente · expira em/)).toBeTruthy()
    expect(screen.getByText(/Expirado · expira em/)).toBeTruthy()
    expect(screen.getAllByRole('button', { name: /^Revogar convite para/ }).length).toBe(1)
    expect(screen.getByText(/2 pessoas compartilham os mesmos cadastros/)).toBeTruthy()
  })

  it('usa o rótulo único de membro sem nome quando não há nome nem e-mail', () => {
    // Mesma corda que a Configurações passou a usar: as duas telas divergiam ('Membro sem nome'
    // aqui, 'sem nome' lá), e o texto é produto — quem lê a lista não pode ver duas faltas
    // diferentes para o mesmo dado ausente.
    renderPage(contextValue({
      members: [
        { user_id: 'u1', email: 'eu@ber.dev', full_name: 'Bernardo', role: 'admin', joined_at: '2026-11-20T12:00:00Z' },
        { user_id: 'u3', email: null, full_name: null, role: 'admin', joined_at: '2026-11-22T12:00:00Z' },
      ],
    }))
    expect(screen.getByText('Membro sem nome')).toBeTruthy()
    // Sem full_name a linha de e-mail nem aparece (bloqueio do duplicado, linha 224), então o que se
    // cobra aqui é o outro lado: o rótulo único não pode virar o texto curto de antes.
    expect(screen.queryByText('e-mail indisponível')).toBeNull()
    expect(screen.queryByText(/^sem nome$/)).toBeNull()
  })

  it('concorda o verbo quando a equipe tem uma só pessoa', () => {
    renderPage(contextValue({
      members: [{ user_id: 'u1', email: 'eu@ber.dev', full_name: 'Bernardo', role: 'admin', joined_at: '2026-11-20T12:00:00Z' }],
    }))
    expect(screen.getByText(/1 pessoa compartilha os mesmos cadastros/)).toBeTruthy()
  })

  it('gera convite e apresenta o link com o token cru', async () => {
    vi.mocked(createTeamInvite).mockResolvedValue({
      invite_id: 'i3', token: 'abc123def456', email: 'amigo@ber.dev',
      expires_at: new Date(Date.now() + 7 * 24 * HOUR).toISOString(),
    })
    renderPage(contextValue())
    fireEvent.change(screen.getByLabelText('E-mail para convidar'), { target: { value: ' amigo@ber.dev ' } })
    await act(async () => {
      fireEvent.click(screen.getByRole('button', { name: 'Gerar convite' }))
    })
    await waitFor(() => expect(createTeamInvite).toHaveBeenCalledWith('amigo@ber.dev'))
    const link = screen.getByLabelText('Link do convite') as HTMLInputElement
    expect(link.value).toContain('/convite/abc123def456')
    expect(link.readOnly).toBe(true)
    const mailto = screen.getByRole('link', { name: 'Abrir rascunho de e-mail' })
    expect(mailto.getAttribute('href')?.startsWith('mailto:amigo@ber.dev?subject=')).toBe(true)
  })

  it('renomeia a equipe', async () => {
    vi.mocked(renameTeam).mockResolvedValue(undefined)
    const value = contextValue()
    renderPage(value)
    // O campo nasce com o nome atual da equipe (efeito que semeia renameValue), não vazio.
    expect((screen.getByLabelText('Nome da equipe') as HTMLInputElement).value).toBe('Ber Studio')
    fireEvent.change(screen.getByLabelText('Nome da equipe'), { target: { value: 'Carboni Studio' } })
    await act(async () => {
      fireEvent.click(screen.getByRole('button', { name: 'Salvar nome' }))
    })
    await waitFor(() => expect(renameTeam).toHaveBeenCalledWith('Carboni Studio'))
    expect(value.refresh).toHaveBeenCalledTimes(1)
  })

  it('assume o nome novo quando o refresh devolve outra equipe', () => {
    const renamed: Team = { ...team, name: 'Ber Studio 2' }
    const { rerender } = renderPage(contextValue())
    expect((screen.getByLabelText('Nome da equipe') as HTMLInputElement).value).toBe('Ber Studio')
    rerender(
      shell(
        contextValue({
          team: renamed,
          snapshot: { team: renamed, members: [], invites: [], generated_at: '2026-11-30T12:00:00Z' },
        }),
        toastSpy(),
      ),
    )
    expect((screen.getByLabelText('Nome da equipe') as HTMLInputElement).value).toBe('Ber Studio 2')
  })

  it('revoga o convite pelo id', async () => {
    vi.mocked(revokeTeamInvite).mockResolvedValue(undefined)
    const value = contextValue()
    renderPage(value)
    await act(async () => {
      fireEvent.click(screen.getByRole('button', { name: 'Revogar convite para amigo@ber.dev' }))
    })
    await waitFor(() => expect(revokeTeamInvite).toHaveBeenCalledWith('i1'))
    expect(value.refresh).toHaveBeenCalledTimes(1)
  })

  it('esconde o link e o rascunho quando o convite exibido é revogado', async () => {
    vi.mocked(createTeamInvite).mockResolvedValue({
      invite_id: 'i1', token: 'abc123def456', email: 'amigo@ber.dev',
      expires_at: new Date(Date.now() + 7 * 24 * HOUR).toISOString(),
    })
    vi.mocked(revokeTeamInvite).mockResolvedValue(undefined)
    renderPage(contextValue())
    fireEvent.change(screen.getByLabelText('E-mail para convidar'), { target: { value: 'amigo@ber.dev' } })
    await act(async () => {
      fireEvent.click(screen.getByRole('button', { name: 'Gerar convite' }))
    })
    expect(screen.getByLabelText('Link do convite')).toBeTruthy()
    await act(async () => {
      fireEvent.click(screen.getByRole('button', { name: 'Revogar convite para amigo@ber.dev' }))
    })
    await waitFor(() => expect(revokeTeamInvite).toHaveBeenCalledWith('i1'))
    expect(screen.queryByLabelText('Link do convite')).toBeNull()
    expect(screen.queryByRole('link', { name: 'Abrir rascunho de e-mail' })).toBeNull()
  })

  it('marca como expirado o convite que vence com a página aberta', async () => {
    // Mesma técnica do sino do AppLayout: relógio controlado + tick de 60s avançado dentro de act().
    vi.useFakeTimers()
    vi.setSystemTime(new Date('2026-11-30T12:00:00Z'))
    renderPage(contextValue({
      invites: [
        {
          id: 'i9', email: 'vizinho@ber.dev', role: 'admin', status: 'pending',
          created_at: '2026-11-23T12:00:00Z', accepted_at: null, invited_by_name: 'Bernardo',
          expires_at: '2026-11-30T12:00:30Z',
        },
      ],
    }))
    expect(screen.getByText(/Pendente · expira em/)).toBeTruthy()
    expect(screen.getByRole('button', { name: 'Revogar convite para vizinho@ber.dev' })).toBeTruthy()
    await act(async () => { await vi.advanceTimersByTimeAsync(60_000) })
    expect(screen.getByText(/Expirado · expira em/)).toBeTruthy()
    expect(screen.queryByRole('button', { name: /^Revogar convite para/ })).toBeNull()
  })

  it('traduz o 23505 do create_own_team na frase pt-BR do banco', async () => {
    const actual = await vi.importActual<typeof import('../services/teamService')>('../services/teamService')
    db.rpc.mockResolvedValue({
      data: null,
      error: {
        message: 'Esta conta já pertence a uma equipe.',
        code: '23505',
        details: 'Detail: Key (user_id)=(u1) is already assigned to team "team-1".',
        hint: '',
      },
    })
    const thrown = await actual.createOwnTeam('Ber Studio').then(
      () => null,
      (e: unknown) => e as Error,
    )
    expect(thrown).toBeInstanceOf(Error)
    expect(thrown?.message).toBe('Esta conta já pertence a uma equipe.')
  })

  it('repassa a frase do banco para o toast quando a conta já tem equipe', async () => {
    const toast = toastSpy()
    vi.mocked(createOwnTeam).mockRejectedValue(new Error('Esta conta já pertence a uma equipe.'))
    renderPage(contextValue({ team: null, snapshot: null, members: [], invites: [] }), toast)
    fireEvent.change(screen.getByLabelText('Nome da equipe'), { target: { value: 'Ber Studio' } })
    await act(async () => {
      fireEvent.click(screen.getByRole('button', { name: 'Criar equipe' }))
    })
    await waitFor(() => expect(toast).toHaveBeenCalledWith('Esta conta já pertence a uma equipe.', 'error'))
    // A frase do banco é o produto; engolir e.message e jogar o fallback genérico é o regresso que esta linha pega.
    expect(toast).not.toHaveBeenCalledWith('Não foi possível criar a equipe.', 'error')
  })

  it('não anuncia mais que remover membro está indisponível', () => {
    // A página deixava de existir saída em texto (TeamPage.tsx:237-240). Com `leave_team()` na 0012
    // a frase passou a ser mentira, então é ela que some, não um parágrafo novo no mesmo lugar.
    renderPage(contextValue())
    expect(screen.queryByText(/Remover um membro não está disponível/)).toBeNull()
  })

  it('oferece sair da equipe para a própria pessoa', () => {
    renderPage(contextValue())
    expect(screen.getByRole('button', { name: 'Sair da equipe' })).toBeTruthy()
  })

  it('abre a confirmação antes de chamar leave_team', async () => {
    const value = contextValue()
    renderPage(value)
    await act(async () => {
      fireEvent.click(screen.getByRole('button', { name: 'Sair da equipe' }))
    })
    expect(screen.getByRole('dialog', { name: 'Sair da equipe' })).toBeTruthy()
    expect(leaveTeam).not.toHaveBeenCalled()
    expect(value.refresh).not.toHaveBeenCalled()
    await act(async () => {
      fireEvent.click(screen.getByRole('button', { name: 'Cancelar' }))
    })
    expect(screen.queryByRole('dialog')).toBeNull()
    expect(leaveTeam).not.toHaveBeenCalled()
  })

  it('sai da equipe depois de confirmar, recarrega e avisa', async () => {
    vi.mocked(leaveTeam).mockResolvedValue(undefined)
    const toast = toastSpy()
    const value = contextValue()
    renderPage(value, toast)
    await act(async () => {
      fireEvent.click(screen.getByRole('button', { name: 'Sair da equipe' }))
    })
    await act(async () => {
      fireEvent.click(screen.getByRole('button', { name: 'Confirmar saída' }))
    })
    await waitFor(() => expect(leaveTeam).toHaveBeenCalledTimes(1))
    expect(value.refresh).toHaveBeenCalledTimes(1)
    expect(toast).toHaveBeenCalledWith('Você saiu da equipe.')
    // A ordem e o conteudo desta assercao: `refresh()` antes de `leaveTeam()` deixaria a lista
    // mostrando a equipe ainda viva no instante do toast, e os tres asserts de cima continuariam
    // verdes porque todos os mocks resolvem. invocationCallOrder e o unico jeito de pegar a
    // sequencia sem reescrever as fixtures.
    expect(vi.mocked(leaveTeam).mock.invocationCallOrder[0]).toBeLessThan(
      vi.mocked(value.refresh).mock.invocationCallOrder[0],
    )
  })

  it('repassa a frase do banco para o toast quando o leave recusa', async () => {
    const toast = toastSpy()
    const value = contextValue()
    vi.mocked(leaveTeam).mockRejectedValue(new Error('Nenhuma equipe ativa para esta conta.'))
    renderPage(value, toast)
    await act(async () => {
      fireEvent.click(screen.getByRole('button', { name: 'Sair da equipe' }))
    })
    await act(async () => {
      fireEvent.click(screen.getByRole('button', { name: 'Confirmar saída' }))
    })
    await waitFor(() => expect(toast).toHaveBeenCalledWith('Nenhuma equipe ativa para esta conta.', 'error'))
    expect(leaveTeam).toHaveBeenCalledTimes(1)
    // Sem a recusa ter saído, refresh atrás de erro é o regresso que a linha de baixo pega.
    expect(value.refresh).not.toHaveBeenCalled()
    expect(toast).not.toHaveBeenCalledWith('Não foi possível sair da equipe.', 'error')
  })

  it('esconde o convite gerado e o formulário quando a equipe some', async () => {
    vi.mocked(leaveTeam).mockResolvedValue(undefined)
    vi.mocked(createTeamInvite).mockResolvedValue({
      invite_id: 'i3', token: 'abc123def456', email: 'amigo@ber.dev',
      expires_at: new Date(Date.now() + 7 * 24 * HOUR).toISOString(),
    })
    const value = contextValue()
    const { rerender } = renderPage(value)
    fireEvent.change(screen.getByLabelText('E-mail para convidar'), { target: { value: 'amigo@ber.dev' } })
    await act(async () => {
      fireEvent.click(screen.getByRole('button', { name: 'Gerar convite' }))
    })
    expect(screen.getByLabelText('Link do convite')).toBeTruthy()
    await act(async () => {
      fireEvent.click(screen.getByRole('button', { name: 'Sair da equipe' }))
    })
    await act(async () => {
      fireEvent.click(screen.getByRole('button', { name: 'Confirmar saída' }))
    })
    // Duas chamadas: a do convite acima e a da saída. O mock não é limpo entre as duas de propósito —
    // é o par `Link do convite` nulo que discrimina a saída.
    await waitFor(() => expect(value.refresh).toHaveBeenCalledTimes(2))
    // O token pertencia à equipe abandonada: deixá-lo na tela ofereceria um link morto.
    expect(screen.queryByLabelText('Link do convite')).toBeNull()
    // Ramo `!team` (TeamPage.tsx:70-119): convite e renomear somem, sobe o formulário de criar.
    rerender(shell(contextValue({ team: null, snapshot: null, members: [], invites: [] }), toastSpy()))
    expect(screen.queryByLabelText('E-mail para convidar')).toBeNull()
    expect(screen.queryByRole('button', { name: 'Sair da equipe' })).toBeNull()
    expect(screen.getByRole('button', { name: 'Criar equipe' })).toBeTruthy()
  })

  it('não oferece sair da equipe por outra pessoa', () => {
    // A RPC é self-scoped (ruling 2): expor o botão na linha de outro membro prometeria um
    // "remover alguém" que o banco recusa.
    renderPage(contextValue({
      members: [
        { user_id: 'u9', email: 'outro@ber.dev', full_name: 'Outro', role: 'admin', joined_at: '2026-11-22T12:00:00Z' },
      ],
    }))
    expect(screen.queryByRole('button', { name: 'Sair da equipe' })).toBeNull()
  })
})
