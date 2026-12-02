import { requireSupabase, throwDbError } from '../lib/db'
import { fromMoneyDecimal, toMoneyDecimal } from '../lib/money'
import { calculateContractBalance, calculateInstallmentFinancial, getSaoPauloToday } from '../lib/finance'
import type { Contract, ContractStatus } from '../types/contract'
import type {
  ContractFinancials, ContractListItem, CreateContractInput, FinancialPayment,
  Installment, InstallmentFinancial, PaymentAllocation, PaymentInput, PaymentResult,
  RevenueCategory,
} from '../types/finance'

type ContractRow = Omit<Contract, 'total_value_cents'> & { total_value: string | number }
type JoinedContractRow = ContractRow & { clients: { name: string } | Array<{ name: string }> | null }
type InstallmentRow = Omit<Installment, 'amount_cents'> & { amount: string | number }
type PaymentRow = Omit<FinancialPayment, 'amount_cents' | 'revenue_category_id'> & {
  amount: string | number
  revenue_category_id?: string | null
}
type AllocationRow = Omit<PaymentAllocation, 'amount_cents'> & { amount: string | number }
type EmbeddedPaymentRow = PaymentRow & { financial_payment_allocations: AllocationRow[] }
type EmbeddedContractRow = JoinedContractRow & {
  contract_installments: InstallmentRow[]
  financial_payments: EmbeddedPaymentRow[]
}

export interface ContractFilters {
  clientId?: string
  status?: ContractStatus
}

function objectData<T>(data: unknown, message: string): T {
  const value = Array.isArray(data) ? data[0] : data
  if (!value || typeof value !== 'object') throw new Error(message)
  return value as T
}

function arrayData<T>(data: unknown, message: string): T[] {
  if (!Array.isArray(data)) throw new Error(message)
  return data as T[]
}

function clientName(row: JoinedContractRow): string {
  if (Array.isArray(row.clients)) return row.clients[0]?.name ?? 'Cliente sem nome'
  return row.clients?.name ?? 'Cliente sem nome'
}

function toBaseContract(row: ContractRow): Contract {
  const { total_value, ...rest } = row
  return { ...rest, total_value_cents: fromMoneyDecimal(total_value) }
}

function toContract(row: JoinedContractRow): ContractListItem {
  return { ...toBaseContract(row), client_name: clientName(row) }
}

function toInstallment(row: InstallmentRow): Installment {
  const { amount, ...rest } = row
  return { ...rest, amount_cents: fromMoneyDecimal(amount) }
}

function toPayment(row: PaymentRow): FinancialPayment {
  const { amount, revenue_category_id: revenueCategoryId, ...rest } = row
  return {
    ...rest, amount_cents: fromMoneyDecimal(amount),
    revenue_category_id: revenueCategoryId ?? null,
  }
}

function toAllocation(row: AllocationRow): PaymentAllocation {
  const { amount, ...rest } = row
  return { ...rest, amount_cents: fromMoneyDecimal(amount) }
}

export async function listContracts(filters: ContractFilters = {}): Promise<ContractListItem[]> {
  let query = requireSupabase().from('contracts').select('*, clients(name)').order('contracted_at', { ascending: false }).order('id')
  if (filters.clientId) query = query.eq('client_id', filters.clientId)
  if (filters.status) query = query.eq('status', filters.status)
  const { data, error } = await query
  throwDbError(error)
  return arrayData<JoinedContractRow>(data, 'Não foi possível carregar os contratos.').map(toContract)
}

export async function listPayments(contractId?: string): Promise<FinancialPayment[]> {
  let query = requireSupabase().from('financial_payments').select('*').order('received_at', { ascending: false }).order('id')
  if (contractId) query = query.eq('contract_id', contractId)
  const { data, error } = await query
  throwDbError(error)
  return arrayData<PaymentRow>(data, 'Não foi possível carregar os pagamentos.').map(toPayment)
}

export async function listRevenueCategories(): Promise<RevenueCategory[]> {
  const { data, error } = await requireSupabase()
    .from('revenue_categories').select('*').is('archived_at', null).order('name')
  throwDbError(error)
  return (data ?? []) as RevenueCategory[]
}

export async function getContractFinancials(id: string): Promise<ContractFinancials | null> {
  const contractResult = await requireSupabase()
    .from('contracts')
    .select('*, clients(name), contract_installments(*), financial_payments(*, financial_payment_allocations(*))')
    .eq('id', id)
    .maybeSingle()
  throwDbError(contractResult.error)
  if (!contractResult.data) return null
  const { contract_installments: installmentRows, financial_payments: paymentRows, ...joinedContract } =
    contractResult.data as unknown as EmbeddedContractRow
  const contract = toContract(joinedContract)
  const installments = arrayData<InstallmentRow>(installmentRows, 'Não foi possível carregar as parcelas.')
    .map(toInstallment)
    .sort((a, b) => a.position - b.position || a.id.localeCompare(b.id))
  const embeddedPayments = arrayData<EmbeddedPaymentRow>(paymentRows, 'Não foi possível carregar os pagamentos.')
  const payments = embeddedPayments
    .map(({ financial_payment_allocations: _allocations, ...payment }) => toPayment(payment))
    .sort((a, b) => b.received_at.localeCompare(a.received_at) || a.id.localeCompare(b.id))
  const allocations = embeddedPayments
    .flatMap((payment) => arrayData<AllocationRow>(
      payment.financial_payment_allocations, 'Não foi possível carregar as alocações.',
    ).map(toAllocation))
    .sort((a, b) => a.created_at.localeCompare(b.created_at) || a.id.localeCompare(b.id))
  const paymentById = new Map(payments.map((payment) => [payment.id, payment]))
  const allocated = new Map<string, number>()
  for (const allocation of allocations) {
    const payment = paymentById.get(allocation.payment_id)
    if (!payment) continue
    const signed = payment.type === 'receipt' ? allocation.amount_cents : -allocation.amount_cents
    const nextAllocated = (allocated.get(allocation.installment_id) ?? 0) + signed
    if (!Number.isSafeInteger(nextAllocated)) {
      throw new Error('Total financeiro excede o limite de centavos.')
    }
    allocated.set(allocation.installment_id, nextAllocated)
  }
  const today = getSaoPauloToday()
  const financialInstallments: InstallmentFinancial[] = installments.map((installment) => {
    const allocatedCents = allocated.get(installment.id) ?? 0
    const { status, remainingCents } = calculateInstallmentFinancial(
      installment.amount_cents, allocatedCents, installment.due_date, today,
    )
    return {
      ...installment, allocated_cents: allocatedCents, remaining_cents: remainingCents, status,
    }
  })
  const historicalPendingCents = calculateContractBalance(contract.total_value_cents, payments)
  const pendingCents = contract.status === 'cancelled' ? 0 : historicalPendingCents
  return {
    contract, installments: financialInstallments, payments, allocations,
    receivedCents: contract.total_value_cents - historicalPendingCents, pendingCents,
  }
}

export async function createContract(input: CreateContractInput): Promise<Contract> {
  const { data, error } = await requireSupabase().rpc('create_contract', {
    p_payload: {
      creation_key: input.creationKey, client_id: input.clientId, service: input.service.trim(),
      total_value: toMoneyDecimal(input.totalValueCents), contracted_at: input.contractedAt,
      due_date: input.dueDate, payment_method: input.paymentMethod.trim() || null,
      payment_terms: input.paymentTerms.trim() || null, notes: input.notes.trim() || null,
    },
  })
  throwDbError(error)
  const row = objectData<ContractRow>(data, 'Não foi possível salvar o contrato.')
  return toBaseContract(row)
}

export async function replaceInstallments(
  contractId: string,
  installments: Array<{ amountCents: number; dueDate: string; notes: string }>,
): Promise<Installment[]> {
  const { data, error } = await requireSupabase().rpc('replace_contract_installments', {
    p_contract_id: contractId,
    p_installments: installments.map((installment) => ({
      amount: toMoneyDecimal(installment.amountCents), due_date: installment.dueDate,
      notes: installment.notes.trim() || null,
    })),
  })
  throwDbError(error)
  return arrayData<InstallmentRow>(data, 'Não foi possível salvar as parcelas.').map(toInstallment)
}

export async function adjustContract(id: string, totalCents: number): Promise<Contract> {
  const { data, error } = await requireSupabase().rpc('adjust_contract', {
    p_contract_id: id, p_new_total: toMoneyDecimal(totalCents),
  })
  throwDbError(error)
  const row = objectData<ContractRow>(data, 'Não foi possível ajustar o contrato.')
  return toBaseContract(row)
}

export async function cancelContract(id: string): Promise<Contract> {
  const { data, error } = await requireSupabase().rpc('cancel_contract', { p_contract_id: id })
  throwDbError(error)
  const row = objectData<ContractRow>(data, 'Não foi possível cancelar o contrato.')
  return toBaseContract(row)
}

export async function recordPayment(contractId: string, input: PaymentInput): Promise<PaymentResult> {
  const payload = {
    contract_id: contractId, idempotency_key: input.idempotencyKey, type: input.type,
    amount: toMoneyDecimal(input.amountCents), received_at: input.receivedAt,
    payment_method: input.paymentMethod.trim() || null, notes: input.notes.trim() || null,
    related_payment_id: input.relatedPaymentId,
    allocations: input.allocations.map((allocation) => ({
      installment_id: allocation.installmentId, amount: toMoneyDecimal(allocation.amountCents),
    })),
  }
  // Sem categoria, o payload legado é exatamente o que `record_payment` já recebia:
  // a chave extra só entra no caminho do wrapper.
  const { data, error } = await requireSupabase().rpc(
    input.revenueCategoryId ? 'record_payment_with_revenue_category' : 'record_payment',
    {
      p_payload: input.revenueCategoryId
        ? { ...payload, revenue_category_id: input.revenueCategoryId }
        : payload,
    },
  )
  throwDbError(error)
  const row = objectData<PaymentRow & { allocations: AllocationRow[]; already_existed: boolean }>(
    data, 'Não foi possível registrar o pagamento.',
  )
  return {
    ...toPayment(row), allocations: arrayData<AllocationRow>(row.allocations, 'Não foi possível ler as alocações.').map(toAllocation),
    already_existed: row.already_existed === true,
  }
}
