// @vitest-environment jsdom
import { act, cleanup, fireEvent, render, screen, waitFor, within } from '@testing-library/react'
import { MemoryRouter } from 'react-router-dom'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import type {
  ContractFinancials, ContractListItem, FinancialExpense, InstallmentFinancial,
} from '../../types/finance'
import { TeamContext } from '../../components/teams/teamContext'
import { FIRST_MEMBER_ID, SECOND_MEMBER_ID, teamValueFixture } from '../../test/teamFixtures'
import type { TeamMember } from '../../types/team'

const mocks = vi.hoisted(() => ({
  listContracts: vi.fn(),
  getContractFinancials: vi.fn(),
  listExpensesForClient: vi.fn(),
  contractPanelOnChanged: vi.fn(),
}))
vi.mock('../../services/contractService', () => mocks)
vi.mock('../../services/expenseService', () => ({ listExpensesForClient: mocks.listExpensesForClient }))
vi.mock('../finance/ContractPanel', () => ({
  ContractPanel: ({ clientId, clientName, contracts = [], onChanged }: {
    clientId?: string
    clientName?: string
    contracts?: ContractListItem[]
    onChanged?: () => void | Promise<void>
  }) => {
    mocks.contractPanelOnChanged.mockImplementation(() => void onChanged?.())
    return (
      <div data-testid="contract-panel" data-client-id={clientId} data-client-name={clientName} data-contracts={JSON.stringify(contracts)}>
        Contratos do cliente {clientId}
        <button type="button" onClick={() => void onChanged?.()}>Simular alteração de contrato</button>
      </div>
    )
  },
}))
vi.mock('../finance/ExpensePanel', () => ({
  ExpensePanel: ({ clientId, onChanged, members = [] }: {
    clientId?: string
    onChanged?: () => void | Promise<void>
    members?: TeamMember[]
  }) => (
    <div
      data-testid="expense-panel"
      data-client-id={clientId}
      data-members={JSON.stringify(members.map((member) => member.user_id))}
    >
      Despesas do cliente {clientId}
      <button type="button" onClick={() => void onChanged?.()}>Simular alteração de despesa</button>
    </div>
  ),
}))
import { ClientFinancePanel } from './ClientFinancePanel'

const contract: ContractListItem = {
  id: 'contract-1', owner_id: 'owner', client_id: 'client-1', source_link_id: null, creation_key: null,
  service: 'Site', total_value_cents: 100000, contracted_at: '2026-11-01', due_date: '2026-12-01',
  payment_method: null, payment_terms: null, status: 'active', notes: null, cancelled_at: null,
  created_at: '', updated_at: '', client_name: 'Empresa A',
}
const detail: ContractFinancials = {
  contract, installments: [], payments: [], allocations: [], receivedCents: 30000, pendingCents: 70000,
}

function makeInstallment(overrides: Partial<InstallmentFinancial> = {}): InstallmentFinancial {
  return {
    id: 'installment-1', owner_id: 'owner', contract_id: 'contract-1', position: 0,
    amount_cents: 20000, due_date: '2026-11-20', notes: null, created_at: '', updated_at: '',
    allocated_cents: 0, remaining_cents: 20000, status: 'overdue',
    ...overrides,
  }
}

function makeExpense(overrides: Partial<FinancialExpense> = {}): FinancialExpense {
  return {
    id: 'expense-1', owner_id: 'owner', description: 'Hospedagem', category_id: null,
    amount_cents: 12000, expense_date: '2026-11-10', due_date: '2026-11-10', paid_at: '2026-11-10T12:00:00Z',
    payment_method: 'pix', status: 'paid', project_id: null, contract_id: 'contract-1', notes: null,
    cancelled_at: null, created_at: '', updated_at: '',
    ...overrides,
  }
}

function deferred<T>() {
  let resolve!: (value: T) => void
  let reject!: (reason: unknown) => void
  const promise = new Promise<T>((resolvePromise, rejectPromise) => {
    resolve = resolvePromise
    reject = rejectPromise
  })
  return { promise, resolve, reject }
}

function renderPanel(clientId = 'client-1', clientName = 'Empresa A', refreshToken?: number) {
  return render(
    <TeamContext.Provider value={teamValueFixture()}>
      <MemoryRouter>
        <ClientFinancePanel clientId={clientId} clientName={clientName} refreshToken={refreshToken} />
      </MemoryRouter>
    </TeamContext.Provider>,
  )
}

function indicator(label: string) {
  return within(screen.getByRole('group', { name: label }))
}

afterEach(cleanup)

describe('ClientFinancePanel', () => {
  beforeEach(() => {
    Object.values(mocks).forEach((mock) => mock.mockReset())
    mocks.listContracts.mockResolvedValue([contract])
    mocks.getContractFinancials.mockResolvedValue(detail)
    mocks.listExpensesForClient.mockResolvedValue([])
  })

  it('soma contratado ativo, recebido líquido e pendente somente do cliente', async () => {
    renderPanel()
    await screen.findByText('Contratos do cliente client-1')
    expect(indicator('Contratado ativo').getByText('R$ 1.000,00').textContent).toBe('R$ 1.000,00')
    expect(indicator('Recebido líquido histórico').getByText('R$ 300,00').textContent).toBe('R$ 300,00')
    expect(indicator('Pendente ativo').getByText('R$ 700,00').textContent).toBe('R$ 700,00')
    expect(mocks.listContracts).toHaveBeenCalledWith({ clientId: 'client-1' })
    expect(mocks.listExpensesForClient).toHaveBeenCalledWith('client-1', {})
  })

  it('mantém recebido histórico separado dos totais ativos e soma despesas pagas e parcelas vencidas', async () => {
    const cancelled: ContractListItem = {
      ...contract, id: 'contract-2', service: 'Consultoria', total_value_cents: 50000, status: 'cancelled',
    }
    const secondActive: ContractListItem = {
      ...contract, id: 'contract-3', service: 'Landing page', total_value_cents: 25000,
    }
    const financials: Record<string, ContractFinancials> = {
      'contract-1': { ...detail, installments: [makeInstallment()] },
      'contract-2': {
        contract: cancelled,
        installments: [makeInstallment({ id: 'cancelled-installment', contract_id: 'contract-2', remaining_cents: 50000 })],
        payments: [], allocations: [], receivedCents: 20000, pendingCents: 0,
      },
      'contract-3': {
        contract: secondActive, installments: [], payments: [], allocations: [], receivedCents: 10000, pendingCents: 15000,
      },
    }
    mocks.listContracts.mockResolvedValue([contract, cancelled, secondActive])
    mocks.getContractFinancials.mockImplementation(async (id: string) => financials[id])
    mocks.listExpensesForClient.mockResolvedValue([
      makeExpense(),
      makeExpense({ id: 'expense-2', amount_cents: 3000 }),
      makeExpense({ id: 'expense-3', amount_cents: 9000, status: 'pending', paid_at: null }),
      makeExpense({ id: 'expense-4', amount_cents: 4000, status: 'cancelled', paid_at: null }),
    ])

    const { container } = renderPanel()
    await screen.findByText('Contratos do cliente client-1')

    expect(indicator('Contratado ativo').getByText('R$ 1.250,00')).toBeTruthy()
    expect(indicator('Recebido líquido histórico').getByText('R$ 600,00')).toBeTruthy()
    expect(indicator('Pendente ativo').getByText('R$ 850,00')).toBeTruthy()
    expect(indicator('Despesas pagas').getByText('R$ 150,00')).toBeTruthy()
    expect(indicator('Parcelas vencidas').getByText('R$ 200,00')).toBeTruthy()
    expect(screen.getByText('Site · parcela 1 · 2026-11-20')).toBeTruthy()
    expect(screen.queryByText(/Consultoria · parcela/)).toBeNull()
    expect(container.textContent).not.toContain('\u00a0')
  })

  it('usa status no carregamento inicial e só mostra alerta na falha real', async () => {
    const pending = deferred<ContractListItem[]>()
    mocks.listContracts.mockReturnValueOnce(pending.promise)
    renderPanel()

    expect(screen.getByRole('status').textContent).toContain('Carregando financeiro do cliente')
    expect(screen.queryByRole('alert')).toBeNull()
    expect(screen.queryByText('R$ 1.000,00')).toBeNull()

    await act(async () => { pending.resolve([contract]); await pending.promise })
    expect(await screen.findByText('R$ 1.000,00')).toBeTruthy()
    expect(screen.queryByRole('status')).toBeNull()
  })

  it('só instala o snapshot completo depois que contratos, detalhes e despesas resolvem', async () => {
    const expenses = deferred<FinancialExpense[]>()
    mocks.listExpensesForClient.mockReturnValueOnce(expenses.promise)
    renderPanel()

    await waitFor(() => expect(mocks.listExpensesForClient).toHaveBeenCalledTimes(1))
    expect(screen.queryByText('R$ 1.000,00')).toBeNull()
    expect(screen.queryByTestId('contract-panel')).toBeNull()
    expect(screen.queryByTestId('expense-panel')).toBeNull()
    expect(screen.getByRole('status')).toBeTruthy()

    await act(async () => { expenses.resolve([makeExpense()]); await expenses.promise })
    expect(await screen.findByText('R$ 1.000,00')).toBeTruthy()
    expect(indicator('Despesas pagas').getByText('R$ 120,00')).toBeTruthy()
    expect(screen.getByTestId('contract-panel')).toBeTruthy()
    expect(screen.getByTestId('expense-panel')).toBeTruthy()
  })

  it('passa o contexto do cliente e os contratos carregados para os painéis existentes', async () => {
    renderPanel()
    const contracts = await screen.findByTestId('contract-panel')
    const expenses = screen.getByTestId('expense-panel')

    expect(contracts.getAttribute('data-client-id')).toBe('client-1')
    expect(contracts.getAttribute('data-client-name')).toBe('Empresa A')
    expect(JSON.parse(contracts.getAttribute('data-contracts') ?? '[]')).toEqual([contract])
    expect(expenses.getAttribute('data-client-id')).toBe('client-1')
  })

  it('falha inicial é integral, explica o erro e oferece retry', async () => {
    mocks.listContracts.mockRejectedValueOnce(new Error('Falha de rede'))
    renderPanel()

    const alert = await screen.findByRole('alert')
    expect(alert.textContent).toContain('Não foi possível carregar o financeiro do cliente. Falha de rede')
    expect(screen.queryByText('R$ 1.000,00')).toBeNull()
    expect(screen.queryByTestId('contract-panel')).toBeNull()
    fireEvent.click(screen.getByRole('button', { name: 'Tentar novamente' }))
    expect(await screen.findByText('R$ 1.000,00')).toBeTruthy()
    expect(screen.queryByRole('alert')).toBeNull()
  })

  it('falha de atualização preserva os últimos valores e oferece retry', async () => {
    renderPanel()
    await screen.findByText('R$ 1.000,00')
    mocks.listContracts.mockRejectedValue(new Error('Falha de rede'))
    fireEvent.click(screen.getByRole('button', { name: /Atualizar financeiro/ }))
    expect((await screen.findByRole('alert')).textContent).toContain('Últimos valores válidos preservados.')
    expect(screen.getByText('R$ 1.000,00').textContent).toBe('R$ 1.000,00')
    expect(JSON.parse(screen.getByTestId('contract-panel').getAttribute('data-contracts') ?? '[]')).toEqual([contract])
    mocks.listContracts.mockResolvedValue([contract])
    fireEvent.click(screen.getByRole('button', { name: 'Tentar novamente' }))
    await waitFor(() => expect(screen.queryByRole('alert')).toBeNull())
  })

  it('falha parcial de refresh não sobrescreve nenhum campo do snapshot válido', async () => {
    renderPanel()
    await screen.findByText('R$ 1.000,00')
    const nextContract = { ...contract, id: 'contract-2', service: 'Novo serviço', total_value_cents: 900000 }
    mocks.listContracts.mockResolvedValue([nextContract])
    mocks.getContractFinancials.mockResolvedValue({
      contract: nextContract, installments: [], payments: [], allocations: [], receivedCents: 90000, pendingCents: 810000,
    })
    mocks.listExpensesForClient.mockRejectedValue(new Error('Falha nas despesas'))

    fireEvent.click(screen.getByRole('button', { name: /Atualizar financeiro/ }))
    expect((await screen.findByRole('alert')).textContent).toContain('Últimos valores válidos preservados.')
    expect(indicator('Contratado ativo').getByText('R$ 1.000,00')).toBeTruthy()
    expect(indicator('Recebido líquido histórico').getByText('R$ 300,00')).toBeTruthy()
    expect(indicator('Pendente ativo').getByText('R$ 700,00')).toBeTruthy()
    expect(screen.queryByText('R$ 9.000,00')).toBeNull()
    expect(JSON.parse(screen.getByTestId('contract-panel').getAttribute('data-contracts') ?? '[]')).toEqual([contract])
  })

  it('painéis existentes solicitam a atualização do snapshot após mutações', async () => {
    renderPanel()
    await screen.findByText('Contratos do cliente client-1')
    fireEvent.click(screen.getByRole('button', { name: 'Simular alteração de contrato' }))
    await waitFor(() => expect(mocks.listContracts).toHaveBeenCalledTimes(2))
    fireEvent.click(screen.getByRole('button', { name: 'Simular alteração de despesa' }))
    await waitFor(() => expect(mocks.listContracts).toHaveBeenCalledTimes(3))
  })

  it('descarta respostas obsoletas de refreshes sobrepostos', async () => {
    renderPanel()
    await screen.findByText('R$ 1.000,00')
    const older = deferred<ContractListItem[]>()
    const newer = deferred<ContractListItem[]>()
    mocks.listContracts.mockReturnValueOnce(older.promise).mockReturnValueOnce(newer.promise)

    fireEvent.click(screen.getByRole('button', { name: 'Simular alteração de contrato' }))
    await waitFor(() => expect(mocks.listContracts).toHaveBeenCalledTimes(2))
    fireEvent.click(screen.getByRole('button', { name: 'Simular alteração de despesa' }))
    await waitFor(() => expect(mocks.listContracts).toHaveBeenCalledTimes(3))

    const nextContract = { ...contract, total_value_cents: 200000 }
    mocks.getContractFinancials.mockResolvedValue({ ...detail, contract: nextContract, receivedCents: 20000, pendingCents: 180000 })
    await act(async () => { newer.resolve([nextContract]); await newer.promise })
    expect(await screen.findByText('R$ 2.000,00')).toBeTruthy()
    await act(async () => { older.resolve([contract]); await older.promise })
    expect(indicator('Contratado ativo').getByText('R$ 2.000,00')).toBeTruthy()
    expect(screen.queryByText('R$ 1.000,00')).toBeNull()
    expect(screen.queryByRole('alert')).toBeNull()
  })

  it('invalida sincronicamente a resposta anterior ao solicitar outro refresh', async () => {
    renderPanel()
    await screen.findByText('R$ 1.000,00')
    const staleContract = { ...contract, total_value_cents: 200000 }
    const olderExpenses = deferred<FinancialExpense[]>()
    mocks.listContracts.mockResolvedValueOnce([staleContract])
    mocks.getContractFinancials.mockResolvedValueOnce({
      ...detail, contract: staleContract, receivedCents: 20000, pendingCents: 180000,
    })
    mocks.listExpensesForClient.mockReturnValueOnce(olderExpenses.promise)

    fireEvent.click(screen.getByRole('button', { name: 'Simular alteração de contrato' }))
    await waitFor(() => expect(mocks.listExpensesForClient).toHaveBeenCalledTimes(2))

    const newer = deferred<ContractListItem[]>()
    mocks.listContracts.mockReturnValueOnce(newer.promise)
    await act(async () => {
      mocks.contractPanelOnChanged()
      olderExpenses.resolve([])
      await olderExpenses.promise
      await Promise.resolve()
    })
    await waitFor(() => expect(mocks.listContracts).toHaveBeenCalledTimes(3))

    expect(indicator('Contratado ativo').getByText('R$ 1.000,00')).toBeTruthy()
    expect(screen.queryByText('R$ 2.000,00')).toBeNull()
    expect((screen.getByRole('button', { name: /Atualizar financeiro/ }) as HTMLButtonElement).disabled).toBe(true)

    const nextContract = { ...contract, total_value_cents: 300000 }
    mocks.getContractFinancials.mockResolvedValueOnce({
      ...detail, contract: nextContract, receivedCents: 30000, pendingCents: 270000,
    })
    await act(async () => { newer.resolve([nextContract]); await newer.promise })
    expect(await screen.findByText('R$ 3.000,00')).toBeTruthy()
  })

  it('invalida sincronicamente a falha anterior ao solicitar outro refresh', async () => {
    renderPanel()
    await screen.findByText('R$ 1.000,00')
    const olderExpenses = deferred<FinancialExpense[]>()
    mocks.listExpensesForClient.mockReturnValueOnce(olderExpenses.promise)

    fireEvent.click(screen.getByRole('button', { name: 'Simular alteração de contrato' }))
    await waitFor(() => expect(mocks.listExpensesForClient).toHaveBeenCalledTimes(2))

    const newer = deferred<ContractListItem[]>()
    mocks.listContracts.mockReturnValueOnce(newer.promise)
    await act(async () => {
      mocks.contractPanelOnChanged()
      olderExpenses.reject(new Error('Falha obsoleta'))
      await olderExpenses.promise.catch(() => undefined)
      await Promise.resolve()
    })
    await waitFor(() => expect(mocks.listContracts).toHaveBeenCalledTimes(3))

    expect(screen.queryByRole('alert')).toBeNull()
    expect(indicator('Contratado ativo').getByText('R$ 1.000,00')).toBeTruthy()
    expect((screen.getByRole('button', { name: /Atualizar financeiro/ }) as HTMLButtonElement).disabled).toBe(true)

    await act(async () => { newer.resolve([contract]); await newer.promise })
    expect(await screen.findByText('R$ 1.000,00')).toBeTruthy()
    expect(screen.queryByRole('alert')).toBeNull()
  })

  it('recarrega quando refreshToken muda sem descartar o snapshot e limpando o erro anterior', async () => {
    const { rerender } = renderPanel()
    await screen.findByText('R$ 1.000,00')
    mocks.listContracts.mockRejectedValueOnce(new Error('Falha de atualização'))
    fireEvent.click(screen.getByRole('button', { name: /Atualizar financeiro/ }))
    expect((await screen.findByRole('alert')).textContent).toContain('Últimos valores válidos preservados.')

    const pending = deferred<ContractListItem[]>()
    mocks.listContracts.mockReturnValueOnce(pending.promise)
    rerender(
      <TeamContext.Provider value={teamValueFixture()}>
        <MemoryRouter>
          <ClientFinancePanel clientId="client-1" clientName="Empresa A" refreshToken={1} />
        </MemoryRouter>
      </TeamContext.Provider>,
    )

    expect(mocks.listContracts).toHaveBeenCalledTimes(3)
    expect(indicator('Contratado ativo').getByText('R$ 1.000,00')).toBeTruthy()
    expect(JSON.parse(screen.getByTestId('contract-panel').getAttribute('data-contracts') ?? '[]')).toEqual([contract])
    expect(screen.queryByRole('alert')).toBeNull()
    expect((screen.getByRole('button', { name: /Atualizar financeiro/ }) as HTMLButtonElement).disabled).toBe(true)

    const nextContract = { ...contract, total_value_cents: 400000 }
    mocks.getContractFinancials.mockResolvedValueOnce({
      ...detail, contract: nextContract, receivedCents: 40000, pendingCents: 360000,
    })
    await act(async () => { pending.resolve([nextContract]); await pending.promise })
    expect(await screen.findByText('R$ 4.000,00')).toBeTruthy()
  })

  it('não reaproveita o snapshot de outro cliente quando a troca falha', async () => {
    const { rerender } = renderPanel()
    await screen.findByText('R$ 1.000,00')
    mocks.listContracts.mockRejectedValue(new Error('Falha de rede'))
    rerender(
      <TeamContext.Provider value={teamValueFixture()}>
        <MemoryRouter>
          <ClientFinancePanel clientId="client-2" clientName="Empresa B" />
        </MemoryRouter>
      </TeamContext.Provider>,
    )
    await screen.findByText(/Falha de rede/)
    expect(screen.queryByText('R$ 1.000,00')).toBeNull()
    expect(screen.queryByText('Financeiro de Empresa A')).toBeNull()
    expect(screen.getByRole('alert').textContent).toContain('Não foi possível carregar')
  })

  it('repassa os membros da equipe para o painel de despesas do cliente', async () => {
    renderPanel()
    await screen.findByText('R$ 1.000,00')

    const panel = screen.getByTestId('expense-panel')
    expect(JSON.parse(panel.getAttribute('data-members') ?? '[]')).toEqual([
      FIRST_MEMBER_ID, SECOND_MEMBER_ID,
    ])
  })
})
