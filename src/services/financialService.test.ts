import { beforeEach, describe, expect, it, vi } from 'vitest'

const db = vi.hoisted(() => ({ rpc: vi.fn(), from: vi.fn() }))
vi.mock('../lib/db', async (importOriginal) => {
  const actual = await importOriginal<typeof import('../lib/db')>()
  return { ...actual, requireSupabase: vi.fn(() => ({ rpc: db.rpc, from: db.from })) }
})

import { getCashFlow, getExpenseCategoryTotals, getFinancialSummary } from './financialService'

beforeEach(() => db.rpc.mockReset())

describe('financialService', () => {
  it('normaliza resumo, overdue e próximos vencimentos para centavos', async () => {
    db.rpc.mockResolvedValue({
      data: {
        contracted_cents: 100000, received_historical_cents: 30000, pending_cents: 70000,
        period_receipts_cents: 30000, period_expenses_cents: 12000, period_profit_cents: 18000,
        overdue_cents: 0,
        overdue: [],
        upcoming: [{ contract_id: 'c1', client_id: 'client-1', description: 'Parcela 1', due_date: '2026-12-01', amount_cents: 70000 }],
      },
      error: null,
    })
    const result = await getFinancialSummary('2026-11-01', '2026-12-01')
    expect(result.pendingCents).toBe(70000)
    expect(result.overdue).toEqual([])
    expect(result.upcoming[0].amount_cents).toBe(70000)
    expect(db.rpc).toHaveBeenCalledWith('get_financial_summary', { p_start: '2026-11-01', p_end: '2026-12-01' })
  })

  it('normaliza buckets do fluxo de caixa', async () => {
    db.rpc.mockResolvedValue({
      data: [{ label: '2026-11-25', receipts_cents: 30000, expenses_cents: 12000, net_cents: 18000, balance_cents: 18000 }],
      error: null,
    })
    await expect(getCashFlow('2026-11-25', '2026-11-26', 'day')).resolves.toEqual([{
      label: '2026-11-25', receiptsCents: 30000, expensesCents: 12000, netCents: 18000, balanceCents: 18000,
    }])
  })

  it('normaliza despesas pagas por categoria', async () => {
    db.rpc.mockResolvedValue({
      data: [{ category_id: null, name: 'Sem categoria', amount_cents: 12000 }],
      error: null,
    })
    await expect(getExpenseCategoryTotals('2026-11-01', '2026-12-01')).resolves.toEqual([
      { categoryId: null, name: 'Sem categoria', amountCents: 12000 },
    ])
    expect(db.rpc).toHaveBeenCalledWith('get_expense_category_totals', { p_start: '2026-11-01', p_end: '2026-12-01' })
  })

  it('aceita agregação no limite seguro de number', async () => {
    db.rpc.mockResolvedValue({
      data: [{ label: '2026-11-25', receipts_cents: '9007199254740991', expenses_cents: 0, net_cents: '9007199254740991', balance_cents: '9007199254740991' }],
      error: null,
    })
    const result = await getCashFlow('2026-11-25', '2026-11-26', 'day')
    expect(result[0].balanceCents).toBe(Number.MAX_SAFE_INTEGER)
  })

  it('rejeita agregação acima de MAX_SAFE_INTEGER', async () => {
    db.rpc.mockResolvedValue({
      data: [{ label: '2026-11-25', receipts_cents: '9007199254740992', expenses_cents: 0, net_cents: '9007199254740992', balance_cents: '9007199254740992' }],
      error: null,
    })
    await expect(getCashFlow('2026-11-25', '2026-11-26', 'day')).rejects.toThrow('Resposta financeira inválida.')
  })

  it('rejeita payload nulo, bucket NULL e agrupamento inválido', async () => {
    db.rpc.mockResolvedValue({ data: null, error: null })
    await expect(getFinancialSummary('2026-11-01', '2026-12-01')).rejects.toThrow('Não foi possível carregar o resumo financeiro.')
    await expect(getCashFlow('2026-11-01', '2026-12-01', null as never)).rejects.toThrow('Agrupamento de fluxo de caixa inválido.')
    await expect(getCashFlow('2026-11-01', '2026-12-01', 'hour' as never)).rejects.toThrow('Agrupamento de fluxo de caixa inválido.')
    expect(db.rpc).toHaveBeenCalledTimes(1)
  })
})
