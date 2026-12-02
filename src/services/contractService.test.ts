import { beforeEach, describe, expect, it, vi } from 'vitest'

const db = vi.hoisted(() => ({ rpc: vi.fn(), from: vi.fn() }))
vi.mock('../lib/db', async (importOriginal) => {
  const actual = await importOriginal<typeof import('../lib/db')>()
  return { ...actual, requireSupabase: vi.fn(() => ({ rpc: db.rpc, from: db.from })) }
})

import {
  cancelContract,
  createContract,
  getContractFinancials,
  listContracts,
  listPayments,
  recordPayment,
  replaceInstallments,
} from './contractService'

function query<T>(data: T, error: unknown = null) {
  const result = { data, error }
  const chain = Promise.resolve(result) as Promise<typeof result> & {
    select: ReturnType<typeof vi.fn>
    eq: ReturnType<typeof vi.fn>
    order: ReturnType<typeof vi.fn>
    maybeSingle: ReturnType<typeof vi.fn>
  }
  chain.select = vi.fn(() => chain)
  chain.eq = vi.fn(() => chain)
  chain.order = vi.fn(() => chain)
  chain.maybeSingle = vi.fn(() => chain)
  return chain
}

const contractRow = {
  id: 'contract-1', owner_id: 'owner', client_id: 'client-1', source_link_id: null,
  creation_key: '11111111-1111-4111-8111-111111111111', service: 'Site', total_value: '1000.00',
  contracted_at: '2026-11-01', due_date: '2026-12-01', payment_method: 'pix', payment_terms: null,
  status: 'active', notes: null, cancelled_at: null, created_at: '', updated_at: '',
}

beforeEach(() => {
  db.rpc.mockReset()
  db.from.mockReset()
})

describe('contractService', () => {
  it('envia centavos e alocações como decimal e preserva idempotency_key', async () => {
    db.rpc.mockResolvedValue({
      data: { ...contractRow, id: 'payment-1', amount: '300.00', allocations: [], already_existed: false },
      error: null,
    })
    const result = await recordPayment('contract-1', {
      idempotencyKey: '11111111-1111-4111-8111-111111111111',
      type: 'receipt', amountCents: 30000, receivedAt: '2026-11-25T12:00:00-03:00',
      paymentMethod: 'pix', notes: '', relatedPaymentId: null,
      allocations: [{ installmentId: 'installment-1', amountCents: 30000 }],
    })
    expect(db.rpc).toHaveBeenCalledWith('record_payment', {
      p_payload: {
        contract_id: 'contract-1', idempotency_key: '11111111-1111-4111-8111-111111111111',
        type: 'receipt', amount: '300.00', received_at: '2026-11-25T12:00:00-03:00',
        payment_method: 'pix', notes: null, related_payment_id: null,
        allocations: [{ installment_id: 'installment-1', amount: '300.00' }],
      },
    })
    expect(result.amount_cents).toBe(30000)
  })

  it('envia categoria de receita pela RPC wrapper sem tocar no caminho legado', async () => {
    db.rpc.mockResolvedValue({
      data: { ...contractRow, id: 'payment-1', amount: '1.00', allocations: [], already_existed: false },
      error: null,
    })
    await recordPayment('contract-1', {
      idempotencyKey: '11111111-1111-4111-8111-111111111111', type: 'receipt',
      amountCents: 100, receivedAt: '2026-11-25T12:00:00-03:00', paymentMethod: 'pix',
      notes: '', relatedPaymentId: null, revenueCategoryId: 'category-1', allocations: [],
    })
    expect(db.rpc).toHaveBeenCalledWith('record_payment_with_revenue_category', expect.objectContaining({
      p_payload: expect.objectContaining({ revenue_category_id: 'category-1' }),
    }))
    expect(db.rpc).not.toHaveBeenCalledWith('record_payment', expect.anything())
  })

  it('omite a chave de categoria no payload legado quando revenueCategoryId é null', async () => {
    db.rpc.mockResolvedValue({
      data: { ...contractRow, id: 'payment-1', amount: '1.00', allocations: [], already_existed: false },
      error: null,
    })
    await recordPayment('contract-1', {
      idempotencyKey: '11111111-1111-4111-8111-111111111111', type: 'receipt',
      amountCents: 100, receivedAt: '2026-11-25T12:00:00-03:00', paymentMethod: 'pix',
      notes: '', relatedPaymentId: null, revenueCategoryId: null, allocations: [],
    })
    expect(db.rpc).toHaveBeenCalledTimes(1)
    const [rpcName, args] = db.rpc.mock.calls[0] as [string, { p_payload: Record<string, unknown> }]
    expect(rpcName).toBe('record_payment')
    expect(args.p_payload).not.toHaveProperty('revenue_category_id')
  })

  it('lista categorias de receita ativas ordenadas pelo nome', async () => {
    const { listRevenueCategories } = await import('./contractService')
    const chain: Record<string, ReturnType<typeof vi.fn>> = {}
    chain.select = vi.fn(() => chain)
    chain.is = vi.fn(() => chain)
    chain.order = vi.fn().mockResolvedValue({ data: [{ id: 'category-1', name: 'Consultoria' }], error: null })
    db.from.mockReturnValue(chain)

    const result = await listRevenueCategories()

    expect(db.from).toHaveBeenCalledWith('revenue_categories')
    expect(chain.select).toHaveBeenCalledWith('*')
    expect(chain.is).toHaveBeenCalledWith('archived_at', null)
    expect(chain.order).toHaveBeenCalledWith('name')
    expect(result).toEqual([{ id: 'category-1', name: 'Consultoria' }])
  })

  it('rejeita JSON inválido da RPC', async () => {
    db.rpc.mockResolvedValue({ data: null, error: null })
    await expect(recordPayment('contract-1', {
      idempotencyKey: '11111111-1111-4111-8111-111111111111', type: 'receipt',
      amountCents: 100, receivedAt: '2026-11-25T12:00:00-03:00', paymentMethod: '',
      notes: '', relatedPaymentId: null, allocations: [],
    })).rejects.toThrow('Não foi possível registrar o pagamento.')
  })

  it('filtra contratos por clientId e normaliza o valor', async () => {
    const contracts = query([{ ...contractRow, clients: { name: 'Empresa A' } }])
    db.from.mockReturnValue(contracts)
    const result = await listContracts({ clientId: 'client-1' })
    expect(contracts.eq).toHaveBeenCalledWith('client_id', 'client-1')
    expect(result[0].client_name).toBe('Empresa A')
    expect(result[0].total_value_cents).toBe(100000)
  })

  it('lista pagamentos de um contrato sem consultar tabelas deletadas', async () => {
    const payments = query([{
      ...contractRow, id: 'payment-1', idempotency_key: '11111111-1111-4111-8111-111111111111',
      related_payment_id: null, type: 'receipt', amount: '300.00',
      received_at: '2026-11-25T12:00:00-03:00', created_by: 'owner', created_at: '',
    }])
    db.from.mockReturnValue(payments)
    const result = await listPayments('contract-1')
    expect(db.from).toHaveBeenCalledWith('financial_payments')
    expect(payments.eq).toHaveBeenCalledWith('contract_id', 'contract-1')
    expect(result[0].amount_cents).toBe(30000)
    expect(result[0].revenue_category_id).toBeNull()
  })

  it('calcula saldo do contrato e status líquido das parcelas em uma única consulta', async () => {
    const embedded = query({
      ...contractRow,
      clients: [{ name: 'Empresa A' }],
      contract_installments: [
        { id: 'i1', owner_id: 'owner', contract_id: 'contract-1', position: 0, amount: '600.00', due_date: '2000-01-01', notes: null, created_at: '', updated_at: '' },
        { id: 'i2', owner_id: 'owner', contract_id: 'contract-1', position: 1, amount: '400.00', due_date: '2999-01-01', notes: null, created_at: '', updated_at: '' },
      ],
      financial_payments: [
        {
          id: 'p1', owner_id: 'owner', contract_id: 'contract-1', idempotency_key: 'key-1',
          related_payment_id: null, type: 'receipt', amount: '300.00', received_at: '',
          payment_method: null, notes: null, created_by: null, created_at: '',
          financial_payment_allocations: [
            { id: 'a1', owner_id: 'owner', contract_id: 'contract-1', payment_id: 'p1', installment_id: 'i1', amount: '200.00', created_at: '' },
            { id: 'a2', owner_id: 'owner', contract_id: 'contract-1', payment_id: 'p1', installment_id: 'i2', amount: '100.00', created_at: '' },
          ],
        },
        {
          id: 'p2', owner_id: 'owner', contract_id: 'contract-1', idempotency_key: 'key-2',
          related_payment_id: 'p1', type: 'refund', amount: '50.00', received_at: '',
          payment_method: null, notes: null, created_by: null, created_at: '',
          financial_payment_allocations: [
            { id: 'a3', owner_id: 'owner', contract_id: 'contract-1', payment_id: 'p2', installment_id: 'i1', amount: '50.00', created_at: '' },
          ],
        },
      ],
    })
    db.from.mockReturnValue(embedded)
    const result = await getContractFinancials('contract-1')
    expect(db.from).toHaveBeenCalledTimes(1)
    expect(db.from).toHaveBeenCalledWith('contracts')
    expect(embedded.select).toHaveBeenCalledWith('*, clients(name), contract_installments(*), financial_payments(*, financial_payment_allocations(*))')
    expect(embedded.eq).toHaveBeenCalledWith('id', 'contract-1')
    expect(embedded.maybeSingle).toHaveBeenCalledTimes(1)
    expect(result?.receivedCents).toBe(25000)
    expect(result?.pendingCents).toBe(75000)
    expect(result?.installments[0]).toMatchObject({ allocated_cents: 15000, remaining_cents: 45000, status: 'overdue' })
    expect(result?.installments[1]).toMatchObject({ allocated_cents: 10000, remaining_cents: 30000, status: 'partial' })
  })

  it('zera o pendente de contrato cancelado sem apagar o recebido líquido histórico', async () => {
    const embedded = query({
      ...contractRow,
      status: 'cancelled',
      cancelled_at: '2026-11-26T12:00:00Z',
      clients: [{ name: 'Empresa A' }],
      contract_installments: [],
      financial_payments: [{
        id: 'p1', owner_id: 'owner', contract_id: 'contract-1', idempotency_key: 'key-1',
        related_payment_id: null, type: 'receipt', amount: '300.00', received_at: '',
        payment_method: null, notes: null, created_by: null, created_at: '',
        financial_payment_allocations: [],
      }],
    })
    db.from.mockReturnValue(embedded)
    const result = await getContractFinancials('contract-1')
    expect(result?.receivedCents).toBe(30000)
    expect(result?.pendingCents).toBe(0)
  })

  it('rejeita soma de alocações acima do limite seguro', async () => {
    const limit = '999999999999.99'
    const payments = Array.from({ length: 91 }, (_, index) => {
      const id = `p${index + 1}`
      return {
        id, owner_id: 'owner', contract_id: 'contract-1', type: 'receipt', amount: limit, received_at: '',
        financial_payment_allocations: [{
          id: `a-${id}`, owner_id: 'owner', contract_id: 'contract-1',
          payment_id: id, installment_id: 'i1', amount: limit, created_at: '',
        }],
      }
    })
    const embedded = query({
      ...contractRow, total_value: limit, clients: [],
      contract_installments: [{
        id: 'i1', owner_id: 'owner', contract_id: 'contract-1', position: 0,
        amount: limit, due_date: '2026-12-01', notes: null, created_at: '', updated_at: '',
      }],
      financial_payments: payments,
    })
    db.from.mockReturnValue(embedded)
    await expect(getContractFinancials('contract-1')).rejects.toThrow('Total financeiro excede o limite de centavos.')
    expect(db.from).toHaveBeenCalledTimes(1)
  })

  it('mantém a chave fornecida ao criar contrato', async () => {
    db.rpc.mockResolvedValue({ data: contractRow, error: null })
    await createContract({
      creationKey: '11111111-1111-4111-8111-111111111111', clientId: 'client-1', service: 'Site',
      totalValueCents: 100000, contractedAt: '2026-11-01', dueDate: '2026-12-01',
      paymentMethod: 'pix', paymentTerms: '', notes: '',
    })
    expect(db.rpc).toHaveBeenCalledWith('create_contract', {
      p_payload: expect.objectContaining({
        creation_key: '11111111-1111-4111-8111-111111111111', total_value: '1000.00',
      }),
    })
  })

  it('envia parcelas na ordem do array', async () => {
    db.rpc.mockResolvedValue({ data: [], error: null })
    await replaceInstallments('contract-1', [
      { amountCents: 60000, dueDate: '2026-12-01', notes: '' },
      { amountCents: 40000, dueDate: '2026-12-15', notes: '' },
    ])
    expect(db.rpc).toHaveBeenCalledWith('replace_contract_installments', {
      p_contract_id: 'contract-1',
      p_installments: [
        { amount: '600.00', due_date: '2026-12-01', notes: null },
        { amount: '400.00', due_date: '2026-12-15', notes: null },
      ],
    })
  })

  it('envia array vazio para representar contrato sem parcelas', async () => {
    db.rpc.mockResolvedValue({ data: [], error: null })
    await expect(replaceInstallments('contract-1', [])).resolves.toEqual([])
    expect(db.rpc).toHaveBeenCalledWith('replace_contract_installments', {
      p_contract_id: 'contract-1', p_installments: [],
    })
  })

  it('cancela contrato por RPC e nunca chama delete', async () => {
    db.rpc.mockResolvedValue({ data: { ...contractRow, status: 'cancelled' }, error: null })
    await cancelContract('contract-1')
    expect(db.rpc).toHaveBeenCalledWith('cancel_contract', { p_contract_id: 'contract-1' })
    expect(db.from).not.toHaveBeenCalled()
  })
})
