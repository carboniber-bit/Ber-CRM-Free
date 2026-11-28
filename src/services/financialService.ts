import { requireSupabase, throwDbError } from '../lib/db'
import type { CashFlowBucket, CashFlowGranularity, ExpenseCategoryTotal, FinancialSummary, UpcomingPayment } from '../types/finance'

const granularities: CashFlowGranularity[] = ['day', 'week', 'month', 'year']

function recordData(data: unknown, message: string): Record<string, unknown> {
  const value = Array.isArray(data) ? data[0] : data
  if (!value || typeof value !== 'object' || Array.isArray(value)) throw new Error(message)
  return value as Record<string, unknown>
}

function cents(value: unknown): number {
  // A RPC já retorna bigint; number só é aceito se representar exatamente o agregado.
  const parsed = typeof value === 'number'
    ? value
    : typeof value === 'string' && /^-?\d+$/.test(value) ? Number(value) : Number.NaN
  if (!Number.isSafeInteger(parsed)) throw new Error('Resposta financeira inválida.')
  return parsed
}

function text(value: unknown): string {
  if (typeof value !== 'string') throw new Error('Resposta financeira inválida.')
  return value
}

function dueItem(value: unknown): UpcomingPayment {
  const row = recordData(value, 'Vencimento financeiro inválido.')
  return {
    contract_id: text(row.contract_id), client_id: text(row.client_id),
    description: text(row.description), due_date: text(row.due_date), amount_cents: cents(row.amount_cents),
  }
}

function dueItems(value: unknown): UpcomingPayment[] {
  if (!Array.isArray(value)) throw new Error('Resposta financeira inválida.')
  return value.map(dueItem)
}

export async function getFinancialSummary(start: string, end: string): Promise<FinancialSummary> {
  const { data, error } = await requireSupabase().rpc('get_financial_summary', { p_start: start, p_end: end })
  throwDbError(error)
  const row = recordData(data, 'Não foi possível carregar o resumo financeiro.')
  return {
    contractedCents: cents(row.contracted_cents),
    receivedHistoricalCents: cents(row.received_historical_cents),
    pendingCents: cents(row.pending_cents),
    periodReceiptsCents: cents(row.period_receipts_cents),
    periodExpensesCents: cents(row.period_expenses_cents),
    periodProfitCents: cents(row.period_profit_cents),
    overdueCents: cents(row.overdue_cents),
    overdue: dueItems(row.overdue),
    upcoming: dueItems(row.upcoming),
  }
}

export async function getCashFlow(
  start: string,
  end: string,
  granularity: CashFlowGranularity,
): Promise<CashFlowBucket[]> {
  if (!granularities.includes(granularity)) throw new Error('Agrupamento de fluxo de caixa inválido.')
  const { data, error } = await requireSupabase().rpc('get_cash_flow', {
    p_start: start, p_end: end, p_bucket: granularity,
  })
  throwDbError(error)
  if (!Array.isArray(data)) throw new Error('Não foi possível carregar o fluxo de caixa.')
  return data.map((value) => {
    const row = recordData(value, 'Fluxo de caixa inválido.')
    return {
      label: text(row.label), receiptsCents: cents(row.receipts_cents),
      expensesCents: cents(row.expenses_cents), netCents: cents(row.net_cents),
      balanceCents: cents(row.balance_cents),
    }
  })
}

export async function getExpenseCategoryTotals(start: string, end: string): Promise<ExpenseCategoryTotal[]> {
  const { data, error } = await requireSupabase().rpc('get_expense_category_totals', { p_start: start, p_end: end })
  throwDbError(error)
  if (!Array.isArray(data)) throw new Error('Não foi possível carregar as despesas por categoria.')
  return data.map((value) => {
    const row = recordData(value, 'Despesa por categoria inválida.')
    return {
      categoryId: row.category_id === null ? null : text(row.category_id),
      name: text(row.name), amountCents: cents(row.amount_cents),
    }
  })
}
