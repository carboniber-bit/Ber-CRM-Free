// @vitest-environment jsdom
import { cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import type { ContractFinancials, ContractListItem, InstallmentFinancial } from '../../types/finance'

const mocks = vi.hoisted(() => ({ recordPayment: vi.fn(), listRevenueCategories: vi.fn() }))
vi.mock('../../services/contractService', () => ({
  recordPayment: mocks.recordPayment, listRevenueCategories: mocks.listRevenueCategories,
}))

import { PaymentDialog } from './PaymentDialog'

const contract: ContractListItem = {
  id: 'contract-1', owner_id: 'owner', client_id: 'client-1', source_link_id: null,
  creation_key: null, service: 'Site', total_value_cents: 100000, contracted_at: '2026-11-01',
  due_date: '2026-12-01', payment_method: null, payment_terms: null, status: 'active',
  notes: null, cancelled_at: null, created_at: '', updated_at: '', client_name: 'Empresa A',
}

const installment = (id: string, position: number, amountCents: number, dueDate: string): InstallmentFinancial => ({
  id, owner_id: 'owner', contract_id: 'contract-1', position, amount_cents: amountCents,
  due_date: dueDate, notes: null, created_at: '', updated_at: '', allocated_cents: 0,
  remaining_cents: amountCents, status: 'pending',
})

const financials: ContractFinancials = {
  contract,
  installments: [installment('i1', 0, 60000, '2026-12-01'), installment('i2', 1, 40000, '2026-12-15')],
  payments: [], allocations: [], receivedCents: 0, pendingCents: 100000,
}

const withPriorRefund: ContractFinancials = {
  ...financials,
  installments: [
    { ...installment('i1', 0, 60000, '2026-12-01'), allocated_cents: 20000, remaining_cents: 40000, status: 'partial' },
    { ...installment('i2', 1, 40000, '2026-12-15'), allocated_cents: 10000, remaining_cents: 30000, status: 'partial' },
  ],
  payments: [
    {
      id: 'receipt-1', owner_id: 'owner', contract_id: 'contract-1', idempotency_key: 'receipt-key',
      related_payment_id: null, type: 'receipt', amount_cents: 60000,
      received_at: '2026-11-25T12:00:00-03:00', payment_method: 'pix', notes: null,
      created_by: 'owner', created_at: '', revenue_category_id: null,
    },
    {
      id: 'refund-1', owner_id: 'owner', contract_id: 'contract-1', idempotency_key: 'refund-key',
      related_payment_id: 'receipt-1', type: 'refund', amount_cents: 30000,
      received_at: '2026-11-26T12:00:00-03:00', payment_method: 'pix', notes: null,
      created_by: 'owner', created_at: '', revenue_category_id: null,
    },
  ],
  allocations: [
    {
      id: 'receipt-i1', owner_id: 'owner', contract_id: 'contract-1', payment_id: 'receipt-1',
      installment_id: 'i1', amount_cents: 40000, created_at: '',
    },
    {
      id: 'receipt-i2', owner_id: 'owner', contract_id: 'contract-1', payment_id: 'receipt-1',
      installment_id: 'i2', amount_cents: 20000, created_at: '',
    },
    {
      id: 'refund-i1', owner_id: 'owner', contract_id: 'contract-1', payment_id: 'refund-1',
      installment_id: 'i1', amount_cents: 20000, created_at: '',
    },
    {
      id: 'refund-i2', owner_id: 'owner', contract_id: 'contract-1', payment_id: 'refund-1',
      installment_id: 'i2', amount_cents: 10000, created_at: '',
    },
  ],
  receivedCents: 30000,
  pendingCents: 70000,
}

afterEach(cleanup)

describe('PaymentDialog', () => {
  beforeEach(() => {
    mocks.recordPayment.mockReset()
    mocks.listRevenueCategories.mockReset().mockResolvedValue([])
  })

  it('exige valor e não registra sem payload válido', async () => {
    render(<PaymentDialog open financials={financials} onClose={vi.fn()} onSaved={vi.fn()} />)
    fireEvent.click(screen.getByRole('button', { name: 'Registrar recebimento' }))
    expect((await screen.findByText('Informe um valor válido.')).textContent).toBe('Informe um valor válido.')
    expect(mocks.recordPayment).not.toHaveBeenCalled()
  })

  it('exige que as alocações somem o recebimento', async () => {
    render(<PaymentDialog open financials={financials} onClose={vi.fn()} onSaved={vi.fn()} />)
    fireEvent.change(screen.getByLabelText('Valor (R$) *'), { target: { value: '300,00' } })
    fireEvent.change(screen.getByLabelText('Alocação parcela 1'), { target: { value: '200,00' } })
    fireEvent.click(screen.getByRole('button', { name: 'Registrar recebimento' }))
    expect((await screen.findByText('A soma das alocações deve ser igual ao valor do pagamento.')).textContent)
      .toBe('A soma das alocações deve ser igual ao valor do pagamento.')
    expect(mocks.recordPayment).not.toHaveBeenCalled()
  })

  it('congela payload e idempotency_key após falha e reutiliza no retry', async () => {
    mocks.recordPayment.mockRejectedValueOnce(new Error('Falha temporária.')).mockResolvedValueOnce({ id: 'payment-1' })
    const onSaved = vi.fn()
    const view = render(<PaymentDialog open financials={financials} onClose={vi.fn()} onSaved={onSaved} />)
    fireEvent.change(screen.getByLabelText('Valor (R$) *'), { target: { value: '300,00' } })
    fireEvent.change(screen.getByLabelText('Alocação parcela 1'), { target: { value: '300,00' } })
    fireEvent.click(screen.getByRole('button', { name: 'Registrar recebimento' }))
    expect((await screen.findByText('Falha temporária.')).textContent).toBe('Falha temporária.')
    expect((screen.getByLabelText('Valor (R$) *') as HTMLInputElement).disabled).toBe(true)
    view.rerender(<PaymentDialog open financials={financials} initialType="refund" onClose={vi.fn()} onSaved={onSaved} />)
    expect((screen.getByLabelText('Valor (R$) *') as HTMLInputElement).disabled).toBe(true)
    fireEvent.click(screen.getByRole('button', { name: 'Tentar novamente' }))
    await waitFor(() => expect(onSaved).toHaveBeenCalledTimes(1))
    expect(mocks.recordPayment.mock.calls[0][1]).toEqual(mocks.recordPayment.mock.calls[1][1])
    expect(mocks.recordPayment.mock.calls[0][1].idempotencyKey).toBe(mocks.recordPayment.mock.calls[1][1].idempotencyKey)
  })

  it('renova a chave ao abrir nova ação', async () => {
    mocks.recordPayment.mockRejectedValueOnce(new Error('Falha temporária.')).mockResolvedValueOnce({ id: 'payment-2' })
    const view = render(<PaymentDialog open financials={financials} onClose={vi.fn()} onSaved={vi.fn()} />)
    fireEvent.change(screen.getByLabelText('Valor (R$) *'), { target: { value: '100,00' } })
    fireEvent.change(screen.getByLabelText('Alocação parcela 1'), { target: { value: '100,00' } })
    fireEvent.click(screen.getByRole('button', { name: 'Registrar recebimento' }))
    await screen.findByText('Falha temporária.')
    const firstKey = mocks.recordPayment.mock.calls[0][1].idempotencyKey
    view.rerender(<PaymentDialog open={false} financials={financials} onClose={vi.fn()} onSaved={vi.fn()} />)
    view.rerender(<PaymentDialog open financials={financials} initialType="refund" onClose={vi.fn()} onSaved={vi.fn()} />)
    fireEvent.change(screen.getByLabelText('Valor (R$) *'), { target: { value: '100,00' } })
    fireEvent.click(screen.getByRole('button', { name: 'Registrar estorno' }))
    await screen.findByText('Selecione o recebimento original.')
    expect(mocks.recordPayment).toHaveBeenCalledTimes(1)
    view.rerender(<PaymentDialog open={false} financials={financials} onClose={vi.fn()} onSaved={vi.fn()} />)
    view.rerender(<PaymentDialog open financials={financials} onClose={vi.fn()} onSaved={vi.fn()} />)
    fireEvent.change(screen.getByLabelText('Valor (R$) *'), { target: { value: '100,00' } })
    fireEvent.change(screen.getByLabelText('Alocação parcela 1'), { target: { value: '100,00' } })
    fireEvent.click(screen.getByRole('button', { name: 'Registrar recebimento' }))
    await waitFor(() => expect(mocks.recordPayment).toHaveBeenCalledTimes(2))
    expect(mocks.recordPayment.mock.calls[1][1].idempotencyKey).not.toBe(firstKey)
  })

  it('estorno exige recebimento original e limita o valor', async () => {
    const withReceipt: ContractFinancials = {
      ...financials,
      payments: [{
        id: 'receipt-1', owner_id: 'owner', contract_id: 'contract-1', idempotency_key: 'key',
        related_payment_id: null, type: 'receipt', amount_cents: 30000,
        received_at: '2026-11-25T12:00:00-03:00', payment_method: 'pix', notes: null,
        created_by: 'owner', created_at: '', revenue_category_id: null,
      }],
      allocations: [{
        id: 'a1', owner_id: 'owner', contract_id: 'contract-1', payment_id: 'receipt-1',
        installment_id: 'i1', amount_cents: 30000, created_at: '',
      }],
    }
    render(<PaymentDialog open financials={withReceipt} initialType="refund" onClose={vi.fn()} onSaved={vi.fn()} />)
    fireEvent.change(screen.getByLabelText('Valor (R$) *'), { target: { value: '400,00' } })
    fireEvent.click(screen.getByRole('button', { name: 'Registrar estorno' }))
    expect((await screen.findByText('O estorno não pode exceder o recebimento original.')).textContent)
      .toBe('O estorno não pode exceder o recebimento original.')
    expect(mocks.recordPayment).not.toHaveBeenCalled()
  })

  it('rejeita recebimento acima do saldo pendente sem chamar o RPC', async () => {
    render(<PaymentDialog open financials={{ ...financials, pendingCents: 70000 }} onClose={vi.fn()} onSaved={vi.fn()} />)
    fireEvent.change(screen.getByLabelText('Valor (R$) *'), { target: { value: '700,01' } })
    fireEvent.change(screen.getByLabelText('Alocação parcela 1'), { target: { value: '600,00' } })
    fireEvent.change(screen.getByLabelText('Alocação parcela 2'), { target: { value: '100,01' } })
    fireEvent.click(screen.getByRole('button', { name: 'Registrar recebimento' }))
    expect((await screen.findByText('O recebimento excede o saldo contratado.')).textContent)
      .toBe('O recebimento excede o saldo contratado.')
    expect(mocks.recordPayment).not.toHaveBeenCalled()
  })

  it('desconta estornos anteriores do teto geral do estorno', async () => {
    render(<PaymentDialog open financials={withPriorRefund} initialType="refund" onClose={vi.fn()} onSaved={vi.fn()} />)
    fireEvent.change(screen.getByLabelText('Valor (R$) *'), { target: { value: '300,01' } })
    fireEvent.click(screen.getByRole('button', { name: 'Registrar estorno' }))
    expect((await screen.findByText('O estorno não pode exceder o recebimento original.')).textContent)
      .toBe('O estorno não pode exceder o recebimento original.')
    expect(mocks.recordPayment).not.toHaveBeenCalled()
  })

  it('desconta estornos anteriores do teto por parcela', async () => {
    render(<PaymentDialog open financials={withPriorRefund} initialType="refund" onClose={vi.fn()} onSaved={vi.fn()} />)
    fireEvent.change(screen.getByLabelText('Valor (R$) *'), { target: { value: '250,00' } })
    fireEvent.change(screen.getByLabelText('Alocação parcela 1'), { target: { value: '200,01' } })
    fireEvent.change(screen.getByLabelText('Alocação parcela 2'), { target: { value: '49,99' } })
    fireEvent.click(screen.getByRole('button', { name: 'Registrar estorno' }))
    expect((await screen.findByText('O estorno excede o valor alocado à parcela.')).textContent)
      .toBe('O estorno excede o valor alocado à parcela.')
    expect(mocks.recordPayment).not.toHaveBeenCalled()
  })

  it('envia payload válido com alocação em múltiplas parcelas', async () => {
    mocks.recordPayment.mockResolvedValueOnce({ id: 'payment-multi' })
    const onSaved = vi.fn()
    render(<PaymentDialog open financials={financials} onClose={vi.fn()} onSaved={onSaved} />)
    fireEvent.change(screen.getByLabelText('Valor (R$) *'), { target: { value: '500,00' } })
    fireEvent.change(screen.getByLabelText('Alocação parcela 1'), { target: { value: '300,00' } })
    fireEvent.change(screen.getByLabelText('Alocação parcela 2'), { target: { value: '200,00' } })
    fireEvent.click(screen.getByRole('button', { name: 'Registrar recebimento' }))
    await waitFor(() => expect(onSaved).toHaveBeenCalledTimes(1))
    expect(mocks.recordPayment).toHaveBeenCalledWith('contract-1', expect.objectContaining({
      type: 'receipt', amountCents: 50000, relatedPaymentId: null,
      allocations: [
        { installmentId: 'i1', amountCents: 30000 },
        { installmentId: 'i2', amountCents: 20000 },
      ],
    }))
  })

  it('envia allocations vazio quando o contrato não tem parcelas', async () => {
    mocks.recordPayment.mockResolvedValueOnce({ id: 'payment-no-installments' })
    const onSaved = vi.fn()
    render(<PaymentDialog open financials={{ ...financials, installments: [] }} onClose={vi.fn()} onSaved={onSaved} />)
    fireEvent.change(screen.getByLabelText('Valor (R$) *'), { target: { value: '100,00' } })
    fireEvent.click(screen.getByRole('button', { name: 'Registrar recebimento' }))
    await waitFor(() => expect(onSaved).toHaveBeenCalledTimes(1))
    expect(mocks.recordPayment).toHaveBeenCalledWith('contract-1', expect.objectContaining({
      type: 'receipt', amountCents: 10000, allocations: [],
    }))
  })

  it('oferece no estorno a alocação líquida de parcela já quitada', async () => {
    const paidInstallment = { ...installment('i1', 0, 60000, '2026-11-20'), allocated_cents: 60000, remaining_cents: 0, status: 'paid' as const }
    const withReceipt: ContractFinancials = {
      ...financials,
      installments: [paidInstallment],
      payments: [{
        id: 'receipt-1', owner_id: 'owner', contract_id: 'contract-1', idempotency_key: 'key',
        related_payment_id: null, type: 'receipt', amount_cents: 60000,
        received_at: '2026-11-25T12:00:00-03:00', payment_method: 'pix', notes: null,
        created_by: 'owner', created_at: '', revenue_category_id: null,
      }],
      allocations: [{
        id: 'a1', owner_id: 'owner', contract_id: 'contract-1', payment_id: 'receipt-1',
        installment_id: 'i1', amount_cents: 60000, created_at: '',
      }],
    }
    render(<PaymentDialog open financials={withReceipt} initialType="refund" onClose={vi.fn()} onSaved={vi.fn()} />)
    expect(screen.queryByLabelText('Alocação parcela 1')).not.toBeNull()
  })

  it('oferece as categorias de receita ativas e envia a escolhida', async () => {
    mocks.listRevenueCategories.mockResolvedValue([
      { id: 'category-1', owner_id: 'owner', name: 'Consultoria', archived_at: null, created_at: '', updated_at: '' },
    ])
    mocks.recordPayment.mockResolvedValueOnce({ id: 'payment-category' })
    const onSaved = vi.fn()
    render(<PaymentDialog open financials={financials} onClose={vi.fn()} onSaved={onSaved} />)
    const select = (await screen.findByLabelText('Categoria de receita (opcional)')) as HTMLSelectElement
    expect(select.querySelector('option[value=""]')?.textContent).toBe('Sem categoria')
    expect(select.querySelector('option[value="category-1"]')?.textContent).toBe('Consultoria')
    fireEvent.change(select, { target: { value: 'category-1' } })
    fireEvent.change(screen.getByLabelText('Valor (R$) *'), { target: { value: '100,00' } })
    fireEvent.change(screen.getByLabelText('Alocação parcela 1'), { target: { value: '100,00' } })
    fireEvent.click(screen.getByRole('button', { name: 'Registrar recebimento' }))
    await waitFor(() => expect(onSaved).toHaveBeenCalledTimes(1))
    expect(mocks.recordPayment).toHaveBeenCalledWith('contract-1', expect.objectContaining({
      type: 'receipt', amountCents: 10000, revenueCategoryId: 'category-1',
    }))
  })

  it('registra sem categoria quando a listagem de categorias falha', async () => {
    mocks.listRevenueCategories.mockRejectedValueOnce(new Error('falha ao listar categorias'))
    mocks.recordPayment.mockResolvedValueOnce({ id: 'payment-no-category' })
    const onSaved = vi.fn()
    render(<PaymentDialog open financials={financials} onClose={vi.fn()} onSaved={onSaved} />)
    fireEvent.change(await screen.findByLabelText('Categoria de receita (opcional)'), { target: { value: '' } })
    fireEvent.change(screen.getByLabelText('Valor (R$) *'), { target: { value: '100,00' } })
    fireEvent.change(screen.getByLabelText('Alocação parcela 1'), { target: { value: '100,00' } })
    fireEvent.click(screen.getByRole('button', { name: 'Registrar recebimento' }))
    await waitFor(() => expect(onSaved).toHaveBeenCalledTimes(1))
    expect(mocks.recordPayment).toHaveBeenCalledWith('contract-1', expect.objectContaining({
      amountCents: 10000, revenueCategoryId: null,
    }))
  })
})
