import { requireSupabase, throwDbError } from '../lib/db'
import { fromMoneyDecimal, toMoneyDecimal } from '../lib/money'
import { getSaoPauloToday } from '../lib/finance'
import type {
  ExpenseCategory, ExpenseNotesInput, ExpenseStatus, ExpenseWrite, FinancialExpense,
} from '../types/finance'

type ExpenseRow = Omit<FinancialExpense, 'amount_cents'> & { amount: string | number }

export interface ExpenseFilters {
  status?: ExpenseStatus
  categoryId?: string
  projectId?: string
  contractId?: string
  startDate?: string
  endDate?: string
}

function arrayData<T>(data: unknown, message: string): T[] {
  if (!Array.isArray(data)) throw new Error(message)
  return data as T[]
}

function objectData<T>(data: unknown, message: string): T {
  const value = Array.isArray(data) ? data[0] : data
  if (!value || typeof value !== 'object') throw new Error(message)
  return value as T
}

function toExpense(row: ExpenseRow): FinancialExpense {
  const { amount, ...rest } = row
  return { ...rest, amount_cents: fromMoneyDecimal(amount) }
}

function payload(input: ExpenseWrite) {
  return {
    description: input.description.trim(), category_id: input.categoryId,
    amount: toMoneyDecimal(input.amountCents), expense_date: input.expenseDate,
    due_date: input.dueDate, project_id: input.projectId, contract_id: input.contractId,
    notes: input.notes.trim() || null,
  }
}

export async function listExpenses(filters: ExpenseFilters = {}): Promise<FinancialExpense[]> {
  let query = requireSupabase().from('financial_expenses').select('*').order('expense_date', { ascending: false }).order('id')
  if (filters.status) query = query.eq('status', filters.status)
  if (filters.categoryId) query = query.eq('category_id', filters.categoryId)
  if (filters.projectId) query = query.eq('project_id', filters.projectId)
  if (filters.contractId) query = query.eq('contract_id', filters.contractId)
  if (filters.startDate) query = query.gte('expense_date', filters.startDate)
  if (filters.endDate) query = query.lte('expense_date', filters.endDate)
  const { data, error } = await query
  throwDbError(error)
  return arrayData<ExpenseRow>(data, 'Não foi possível carregar as despesas.').map(toExpense)
}

export async function listOverdueExpenses(today = getSaoPauloToday()): Promise<FinancialExpense[]> {
  const { data, error } = await requireSupabase()
    .from('financial_expenses').select('*')
    .eq('status', 'pending').lt('due_date', today)
    .order('due_date').order('id')
  throwDbError(error)
  return arrayData<ExpenseRow>(data, 'Não foi possível carregar as despesas vencidas.').map(toExpense)
}

export async function listExpensesForClient(
  clientId: string,
  filters: ExpenseFilters = {},
): Promise<FinancialExpense[]> {
  const [projects, contracts] = await Promise.all([
    requireSupabase().from('projects').select('id').eq('client_id', clientId),
    requireSupabase().from('contracts').select('id').eq('client_id', clientId),
  ])
  throwDbError(projects.error)
  throwDbError(contracts.error)
  const projectIds = arrayData<{ id: string }>(projects.data, 'Não foi possível carregar os projetos.').map((row) => row.id)
  const contractIds = arrayData<{ id: string }>(contracts.data, 'Não foi possível carregar os contratos.').map((row) => row.id)
  const relations: string[] = []
  if (contractIds.length) relations.push(`contract_id.in.(${contractIds.join(',')})`)
  if (projectIds.length) relations.push(`project_id.in.(${projectIds.join(',')})`)
  if (!relations.length) return []
  let query = requireSupabase().from('financial_expenses').select('*').or(relations.join(','))
  if (filters.status) query = query.eq('status', filters.status)
  if (filters.categoryId) query = query.eq('category_id', filters.categoryId)
  if (filters.projectId) query = query.eq('project_id', filters.projectId)
  if (filters.contractId) query = query.eq('contract_id', filters.contractId)
  if (filters.startDate) query = query.gte('expense_date', filters.startDate)
  if (filters.endDate) query = query.lte('expense_date', filters.endDate)
  const { data, error } = await query.order('expense_date', { ascending: false }).order('id')
  throwDbError(error)
  return arrayData<ExpenseRow>(data, 'Não foi possível carregar as despesas do cliente.').map(toExpense)
}

export async function createExpense(input: ExpenseWrite): Promise<FinancialExpense> {
  const { data, error } = await requireSupabase().rpc('create_expense', { p_payload: payload(input) })
  throwDbError(error)
  return toExpense(objectData<ExpenseRow>(data, 'Não foi possível salvar a despesa.'))
}

export async function updateExpense(id: string, input: ExpenseWrite): Promise<FinancialExpense> {
  const { data, error } = await requireSupabase().rpc('update_expense', { p_expense_id: id, p_payload: payload(input) })
  throwDbError(error)
  return toExpense(objectData<ExpenseRow>(data, 'Não foi possível atualizar a despesa.'))
}

export async function updateExpenseNotes(id: string, input: ExpenseNotesInput): Promise<FinancialExpense> {
  const { data, error } = await requireSupabase().rpc('update_expense', {
    p_expense_id: id, p_payload: { notes: input.notes.trim() || null },
  })
  throwDbError(error)
  return toExpense(objectData<ExpenseRow>(data, 'Não foi possível atualizar as notas.'))
}

export async function payExpense(id: string, paidAt: string, method: string): Promise<FinancialExpense> {
  const { data, error } = await requireSupabase().rpc('pay_expense', {
    p_expense_id: id, p_payload: { paid_at: paidAt, payment_method: method.trim() || null },
  })
  throwDbError(error)
  return toExpense(objectData<ExpenseRow>(data, 'Não foi possível pagar a despesa.'))
}

export async function cancelExpense(id: string): Promise<FinancialExpense> {
  const { data, error } = await requireSupabase().rpc('cancel_expense', { p_expense_id: id })
  throwDbError(error)
  return toExpense(objectData<ExpenseRow>(data, 'Não foi possível cancelar a despesa.'))
}

export async function listCategories(includeArchived = false): Promise<ExpenseCategory[]> {
  let query = requireSupabase().from('expense_categories').select('*').order('name')
  if (!includeArchived) query = query.is('archived_at', null)
  const { data, error } = await query
  throwDbError(error)
  return arrayData<ExpenseCategory>(data, 'Não foi possível carregar as categorias.')
}

export async function createCategory(name: string): Promise<ExpenseCategory> {
  const { data, error } = await requireSupabase().rpc('create_expense_category', { p_name: name.trim() })
  throwDbError(error)
  return objectData<ExpenseCategory>(data, 'Não foi possível salvar a categoria.')
}

export async function archiveCategory(id: string): Promise<ExpenseCategory> {
  const { data, error } = await requireSupabase().rpc('archive_expense_category', { p_category_id: id })
  throwDbError(error)
  return objectData<ExpenseCategory>(data, 'Não foi possível arquivar a categoria.')
}
