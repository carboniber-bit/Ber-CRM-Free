// @vitest-environment jsdom
import { act, cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import type { CashFlowBucket, ContractListItem, ExpenseCategoryTotal, FinancialSummary } from '../types/finance'
import { TeamContext, type TeamContextValue } from '../components/teams/teamContext'
import { FIRST_MEMBER_ID, SECOND_MEMBER_ID, teamValueFixture } from '../test/teamFixtures'
import type { TeamMember } from '../types/team'

const mocks = vi.hoisted(() => ({
  getFinancialSummary: vi.fn(), getCashFlow: vi.fn(), getExpenseCategoryTotals: vi.fn(), listContracts: vi.fn(),
}))
vi.mock('../services/financialService', () => mocks)
vi.mock('../services/contractService', () => ({ listContracts: mocks.listContracts }))
vi.mock('../components/finance/FinancialCharts', () => ({
  FinancialCharts: (props: {
    summary: FinancialSummary
    cashFlow: CashFlowBucket[]
    monthlyFlow: CashFlowBucket[]
    categoryTotals: ExpenseCategoryTotal[]
  }) => <div
    data-testid="charts"
    data-summary={JSON.stringify(props.summary)}
    data-cash-flow={JSON.stringify(props.cashFlow)}
    data-monthly-flow={JSON.stringify(props.monthlyFlow)}
    data-category-totals={JSON.stringify(props.categoryTotals)}
  >Gráficos financeiros</div>,
}))
vi.mock('../components/finance/ContractPanel', () => ({
  ContractPanel: ({ contracts = [] }: { contracts?: ContractListItem[] }) => <div data-testid="contracts" data-contracts={JSON.stringify(contracts)}>Painel de contratos</div>,
}))
vi.mock('../components/finance/ExpensePanel', () => ({
  ExpensePanel: ({ members = [] }: { members?: TeamMember[] }) => (
    <div data-testid="expense-panel" data-members={JSON.stringify(members.map((m) => m.user_id))}>
      Painel de despesas
    </div>
  ),
}))
vi.mock('../lib/finance', async (importOriginal) => {
  const actual = await importOriginal<typeof import('../lib/finance')>()
  return { ...actual, getSaoPauloToday: () => '2026-11-25' }
})
import { FinancePage } from './FinancePage'

const summary: FinancialSummary = {
  contractedCents: 100000, receivedHistoricalCents: 30000, pendingCents: 70000,
  periodReceiptsCents: 30000, periodExpensesCents: 12000, periodProfitCents: 18000,
  overdueCents: 0, overdue: [], upcoming: [],
}
const flow = [{ label: '2026-11-01', receiptsCents: 30000, expensesCents: 12000, netCents: 18000, balanceCents: 18000 }]
const contract: ContractListItem = {
  id: 'contract-1', owner_id: 'owner-1', client_id: 'client-1', source_link_id: null,
  creation_key: null, service: 'Contrato real', total_value_cents: 100000,
  contracted_at: '2026-11-01', due_date: null, payment_method: null, payment_terms: null,
  status: 'active', notes: null, cancelled_at: null, created_at: '2026-11-01', updated_at: '2026-11-01',
  client_name: 'Cliente real',
}

function deferred<T>() {
  let resolve!: (value: T) => void
  let reject!: (reason: unknown) => void
  const promise = new Promise<T>((done, fail) => { resolve = done; reject = fail })
  return { promise, resolve, reject }
}

function chartsData(attribute: string): unknown {
  return JSON.parse(screen.getByTestId('charts').getAttribute(attribute) ?? 'null')
}

function renderPage(value: TeamContextValue = teamValueFixture()) {
  return render(
    <TeamContext.Provider value={value}>
      <FinancePage />
    </TeamContext.Provider>,
  )
}

afterEach(cleanup)
describe('FinancePage', () => {
  beforeEach(() => {
    Object.values(mocks).forEach((mock) => mock.mockReset())
    mocks.getFinancialSummary.mockResolvedValue(summary)
    mocks.getCashFlow.mockResolvedValue(flow)
    mocks.getExpenseCategoryTotals.mockResolvedValue([])
    mocks.listContracts.mockResolvedValue([])
  })

  it('falha inicial continua erro integral com opção de repetição', async () => {
    mocks.getFinancialSummary.mockRejectedValue(new Error('Falha de rede'))
    renderPage()
    expect((await screen.findByRole('alert')).textContent).toContain('Não foi possível carregar os dados financeiros.')
    expect(screen.queryByText('R$ 1.000,00')).toBeNull()
    expect(screen.queryByText('Painel de contratos')).toBeNull()
    expect(screen.getByRole('button', { name: 'Tentar novamente' })).not.toBeNull()
  })

  it('falha de refresh preserva o último snapshot e permite retry', async () => {
    renderPage()
    await screen.findByText('R$ 1.000,00')
    const displayedPeriod = screen.getByText(/Período exibido:/).textContent
    mocks.getFinancialSummary.mockRejectedValue(new Error('Falha de rede'))
    fireEvent.click(screen.getByRole('button', { name: 'Atualizar' }))
    expect((await screen.findByRole('alert')).textContent).toContain('Último snapshot válido preservado.')
    expect(screen.getByText('R$ 1.000,00').textContent).toBe('R$ 1.000,00')
    expect(screen.getByText(/Período exibido:/).textContent).toBe(displayedPeriod)
    mocks.getFinancialSummary.mockResolvedValue(summary)
    fireEvent.click(screen.getByRole('button', { name: 'Tentar novamente' }))
    await waitFor(() => expect(screen.queryByRole('alert')).toBeNull())
    expect(screen.getByText('R$ 1.000,00')).not.toBeNull()
  })

  it('descarta resposta obsoleta de um filtro anterior', async () => {
    renderPage()
    await screen.findByText('R$ 1.000,00')
    const older = deferred<FinancialSummary>()
    const newer = deferred<FinancialSummary>()
    mocks.getFinancialSummary.mockImplementationOnce(() => older.promise).mockImplementationOnce(() => newer.promise)
    fireEvent.change(screen.getByLabelText('Período'), { target: { value: 'year' } })
    await waitFor(() => expect(mocks.getFinancialSummary).toHaveBeenCalledTimes(2))
    fireEvent.change(screen.getByLabelText('Período'), { target: { value: 'day' } })
    await waitFor(() => expect(mocks.getFinancialSummary).toHaveBeenCalledTimes(3))
    await act(async () => { newer.resolve({ ...summary, contractedCents: 200000 }); await newer.promise })
    expect(await screen.findByText('R$ 2.000,00')).not.toBeNull()
    await act(async () => { older.resolve({ ...summary, contractedCents: 50000 }); await older.promise })
    expect(screen.queryByText('R$ 500,00')).toBeNull()
    expect(screen.getByText('R$ 2.000,00')).not.toBeNull()
  })

  it('navega entre visão geral, receitas, despesas e fluxo', async () => {
    renderPage()
    await screen.findByText('R$ 1.000,00')
    fireEvent.click(screen.getByRole('button', { name: 'Receitas' }))
    expect(await screen.findByText('Painel de contratos')).not.toBeNull()
    fireEvent.click(screen.getByRole('button', { name: 'Despesas' }))
    expect(await screen.findByText('Painel de despesas')).not.toBeNull()
    fireEvent.click(screen.getByRole('button', { name: 'Fluxo de caixa' }))
    expect(screen.getByText('Gráficos financeiros')).not.toBeNull()
  })

  it('só instala o snapshot depois que todas as requisições paralelas resolvem', async () => {
    const categories = deferred<ExpenseCategoryTotal[]>()
    mocks.getExpenseCategoryTotals.mockReturnValueOnce(categories.promise)
    renderPage()

    await waitFor(() => expect(mocks.getFinancialSummary).toHaveBeenCalledTimes(1))
    expect(screen.queryByText('R$ 1.000,00')).toBeNull()
    expect(screen.queryByTestId('charts')).toBeNull()
    expect(screen.getByRole('status').textContent).toContain('Carregando dados financeiros')

    await act(async () => { categories.resolve([]); await categories.promise })
    expect(await screen.findByText('R$ 1.000,00')).not.toBeNull()
    expect(screen.getByTestId('charts')).not.toBeNull()
  })

  it('falha de refresh não sobrescreve nenhum campo do snapshot válido', async () => {
    renderPage()
    await screen.findByText('R$ 1.000,00')
    const displayedPeriod = screen.getByText(/Período exibido:/).textContent
    const nextSummary = { ...summary, contractedCents: 900000, periodProfitCents: 70000 }
    const nextFlow = [{ label: '2026-11-25', receiptsCents: 90000, expensesCents: 20000, netCents: 70000, balanceCents: 70000 }]
    mocks.getFinancialSummary.mockResolvedValue(nextSummary)
    mocks.getCashFlow.mockResolvedValue(nextFlow)
    mocks.getExpenseCategoryTotals.mockRejectedValue(new Error('Falha nas categorias'))
    mocks.listContracts.mockResolvedValue([contract])

    fireEvent.change(screen.getByLabelText('Período'), { target: { value: 'year' } })
    expect((await screen.findByRole('alert')).textContent).toContain('Último snapshot válido preservado.')

    expect(screen.getByText('R$ 1.000,00')).not.toBeNull()
    expect(screen.queryByText('R$ 9.000,00')).toBeNull()
    expect(screen.getByText(/Período exibido:/).textContent).toBe(displayedPeriod)
    expect(chartsData('data-summary')).toEqual(summary)
    expect(chartsData('data-cash-flow')).toEqual(flow)
    expect(chartsData('data-monthly-flow')).toEqual(flow)
    expect(chartsData('data-category-totals')).toEqual([])

    fireEvent.click(screen.getByRole('button', { name: 'Receitas' }))
    expect(JSON.parse(screen.getByTestId('contracts').getAttribute('data-contracts') ?? '[]')).toEqual([])
  })

  it('mantém o fluxo mensal em mês quando o agrupamento visível do caixa muda', async () => {
    renderPage()
    await screen.findByText('R$ 1.000,00')
    expect(mocks.getCashFlow).toHaveBeenCalledTimes(1)
    mocks.getCashFlow.mockClear()
    const dailyFlow = [{ label: '2026-11-25', receiptsCents: 30000, expensesCents: 12000, netCents: 18000, balanceCents: 18000 }]
    const monthlyFlow = [{ label: '2026-11-01', receiptsCents: 45000, expensesCents: 20000, netCents: 25000, balanceCents: 25000 }]
    mocks.getCashFlow.mockResolvedValueOnce(dailyFlow).mockResolvedValueOnce(monthlyFlow)

    fireEvent.change(screen.getByLabelText('Agrupamento do caixa'), { target: { value: 'day' } })

    await waitFor(() => expect(mocks.getCashFlow).toHaveBeenCalledTimes(2))
    expect(mocks.getCashFlow).toHaveBeenNthCalledWith(1, '2026-11-01', '2026-12-01', 'day')
    expect(mocks.getCashFlow).toHaveBeenNthCalledWith(2, '2026-11-01', '2026-12-01', 'month')
    await waitFor(() => expect(chartsData('data-cash-flow')).toEqual(dailyFlow))
    expect(chartsData('data-monthly-flow')).toEqual(monthlyFlow)
  })

  it('rejeição obsoleta não derruba o snapshot mais novo', async () => {
    renderPage()
    await screen.findByText('R$ 1.000,00')
    const older = deferred<FinancialSummary>()
    const newer = deferred<FinancialSummary>()
    mocks.getFinancialSummary.mockImplementationOnce(() => older.promise).mockImplementationOnce(() => newer.promise)
    fireEvent.change(screen.getByLabelText('Período'), { target: { value: 'year' } })
    await waitFor(() => expect(mocks.getFinancialSummary).toHaveBeenCalledTimes(2))
    fireEvent.change(screen.getByLabelText('Período'), { target: { value: 'day' } })
    await waitFor(() => expect(mocks.getFinancialSummary).toHaveBeenCalledTimes(3))

    await act(async () => { newer.resolve({ ...summary, contractedCents: 200000 }); await newer.promise })
    expect(await screen.findByText('R$ 2.000,00')).not.toBeNull()
    await act(async () => { older.reject(new Error('Falha obsoleta')); await older.promise.catch(() => undefined) })

    expect(screen.getByText('R$ 2.000,00')).not.toBeNull()
    expect(screen.queryByRole('alert')).toBeNull()
  })

  it('repetição após falha inicial volta a carregar o snapshot integral', async () => {
    mocks.getFinancialSummary.mockRejectedValueOnce(new Error('Falha inicial'))
    renderPage()
    await screen.findByRole('alert')

    fireEvent.click(screen.getByRole('button', { name: 'Tentar novamente' }))

    expect(await screen.findByText('R$ 1.000,00')).not.toBeNull()
    expect(screen.queryByRole('alert')).toBeNull()
  })

  it('normaliza espaços não separáveis em todos os valores monetários da página', async () => {
    mocks.getFinancialSummary.mockResolvedValue({
      ...summary,
      upcoming: [{ contract_id: 'c1', client_id: 'client-1', description: 'Parcela 1', due_date: '2026-12-01', amount_cents: 70000 }],
    })
    const { container } = renderPage()
    await screen.findByText('R$ 1.000,00')

    expect(screen.getByText('R$ 1.000,00').textContent).toBe('R$ 1.000,00')
    for (const value of screen.getAllByText('R$ 700,00')) expect(value.textContent).toBe('R$ 700,00')
    expect(container.textContent).not.toContain('\u00a0')

    fireEvent.click(screen.getByRole('button', { name: 'Fluxo de caixa' }))
    expect(screen.getByText('R$ 300,00').textContent).toBe('R$ 300,00')
    expect(container.textContent).not.toContain('\u00a0')
  })

  it('repassa os membros da equipe para o painel de despesas', async () => {
    renderPage()
    await screen.findByText('R$ 1.000,00')
    fireEvent.click(screen.getByRole('button', { name: 'Despesas' }))

    const panel = await screen.findByTestId('expense-panel')
    expect(JSON.parse(panel.getAttribute('data-members') ?? '[]')).toEqual([
      FIRST_MEMBER_ID, SECOND_MEMBER_ID,
    ])
  })
})
