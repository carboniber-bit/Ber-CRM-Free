import { beforeEach, describe, expect, it, vi } from 'vitest'

const db = vi.hoisted(() => ({ rpc: vi.fn(), from: vi.fn() }))
vi.mock('../lib/db', async (importOriginal) => {
  const actual = await importOriginal<typeof import('../lib/db')>()
  return { ...actual, requireSupabase: vi.fn(() => ({ rpc: db.rpc, from: db.from })) }
})

import {
  createExpense,
  listCategories,
  listExpenses,
  listExpensesForClient,
  listOverdueExpenses,
  payExpense,
  updateExpense,
  updateExpenseNotes,
} from './expenseService'

function query<T>(data: T, error: unknown = null) {
  const result = { data, error }
  const chain = Promise.resolve(result) as Promise<typeof result> & {
    select: ReturnType<typeof vi.fn>
    eq: ReturnType<typeof vi.fn>
    is: ReturnType<typeof vi.fn>
    gte: ReturnType<typeof vi.fn>
    lte: ReturnType<typeof vi.fn>
    lt: ReturnType<typeof vi.fn>
    or: ReturnType<typeof vi.fn>
    order: ReturnType<typeof vi.fn>
  }
  chain.select = vi.fn(() => chain)
  chain.eq = vi.fn(() => chain)
  chain.is = vi.fn(() => chain)
  chain.gte = vi.fn(() => chain)
  chain.lte = vi.fn(() => chain)
  chain.lt = vi.fn(() => chain)
  chain.or = vi.fn(() => chain)
  chain.order = vi.fn(() => chain)
  return chain
}

const expense = {
  id: 'expense-1', owner_id: 'owner', description: 'Hospedagem', category_id: null,
  amount: '120.00', expense_date: '2026-11-25', due_date: '2026-11-20', paid_at: null,
  payment_method: null, status: 'pending', project_id: null, contract_id: null,
  notes: null, cancelled_at: null, created_at: '', updated_at: '',
}

beforeEach(() => {
  db.rpc.mockReset()
  db.from.mockReset()
})

describe('expenseService', () => {
  it('cria despesa pendente em centavos', async () => {
    db.rpc.mockResolvedValue({ data: expense, error: null })
    const result = await createExpense({
      description: 'Hospedagem', categoryId: null, amountCents: 12000,
      expenseDate: '2026-11-25', dueDate: '2026-11-20', projectId: null,
      contractId: null, notes: '',
    })
    expect(db.rpc).toHaveBeenCalledWith('create_expense', {
      p_payload: {
        description: 'Hospedagem', category_id: null, amount: '120.00',
        expense_date: '2026-11-25', due_date: '2026-11-20', project_id: null,
        contract_id: null, notes: null,
      },
    })
    expect(result.status).toBe('pending')
    expect(result.amount_cents).toBe(12000)
  })

  it('edição pendente envia todos os campos financeiros', async () => {
    db.rpc.mockResolvedValue({ data: expense, error: null })
    await updateExpense('expense-1', {
      description: 'Hospedagem', categoryId: null, amountCents: 15000,
      expenseDate: '2026-11-26', dueDate: '2026-11-30', projectId: null,
      contractId: null, notes: '',
    })
    expect(db.rpc).toHaveBeenCalledWith('update_expense', {
      p_expense_id: 'expense-1',
      p_payload: expect.objectContaining({ amount: '150.00', expense_date: '2026-11-26' }),
    })
  })

  it('despesa paga envia somente ExpenseNotesInput', async () => {
    db.rpc.mockResolvedValue({ data: { ...expense, status: 'paid' }, error: null })
    await updateExpenseNotes('expense-1', { notes: 'Complemento' })
    expect(db.rpc).toHaveBeenCalledWith('update_expense', {
      p_expense_id: 'expense-1', p_payload: { notes: 'Complemento' },
    })
  })

  it('envia paid_at sem reinterpretar data no cliente', async () => {
    db.rpc.mockResolvedValue({ data: { ...expense, status: 'paid', paid_at: '2026-11-25T03:00:00Z' }, error: null })
    await payExpense('expense-1', '2026-11-25', 'pix')
    expect(db.rpc).toHaveBeenCalledWith('pay_expense', {
      p_expense_id: 'expense-1', p_payload: { paid_at: '2026-11-25', payment_method: 'pix' },
    })
  })

  it('aplica filtros de despesas com gte/lte no mock', async () => {
    const expenses = query([expense])
    db.from.mockReturnValue(expenses)
    await listExpenses({ status: 'pending', startDate: '2026-11-01', endDate: '2026-11-30' })
    expect(expenses.eq).toHaveBeenCalledWith('status', 'pending')
    expect(expenses.gte).toHaveBeenCalledWith('expense_date', '2026-11-01')
    expect(expenses.lte).toHaveBeenCalledWith('expense_date', '2026-11-30')
  })

  it('filtra categorias ativas com is e permite incluir arquivadas', async () => {
    const active = query([])
    db.from.mockReturnValueOnce(active)
    await listCategories()
    expect(active.is).toHaveBeenCalledWith('archived_at', null)

    const all = query([])
    db.from.mockReturnValueOnce(all)
    await listCategories(true)
    expect(all.is).not.toHaveBeenCalled()
  })

  it('busca despesas do cliente com or, aplica filtros e não consulta sem vínculos', async () => {
    const projects = query([{ id: 'project-1' }])
    const contracts = query([{ id: 'contract-1' }])
    const expenses = query([])
    db.from.mockImplementation((table: string) => ({
      projects, contracts, financial_expenses: expenses,
    })[table as 'projects'])
    await listExpensesForClient('client-1', { status: 'paid', startDate: '2026-11-01', endDate: '2026-11-30' })
    expect(expenses.or).toHaveBeenCalledWith('contract_id.in.(contract-1),project_id.in.(project-1)')
    expect(expenses.eq).toHaveBeenCalledWith('status', 'paid')
    expect(expenses.gte).toHaveBeenCalledWith('expense_date', '2026-11-01')
    expect(expenses.lte).toHaveBeenCalledWith('expense_date', '2026-11-30')

    db.from.mockImplementation((table: string) => ({
      projects: query([]), contracts: query([]),
    })[table as 'projects'])
    await expect(listExpensesForClient('client-2')).resolves.toEqual([])
  })

  it('lista coleção overdue com pendentes e vencimento anterior', async () => {
    const overdue = query([expense])
    db.from.mockReturnValue(overdue)
    const result = await listOverdueExpenses('2026-11-25')
    expect(overdue.eq).toHaveBeenCalledWith('status', 'pending')
    expect(overdue.lt).toHaveBeenCalledWith('due_date', '2026-11-25')
    expect(result[0].id).toBe('expense-1')
  })
})
