// @vitest-environment jsdom
import { act, cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import type { ContractFinancials, ContractListItem } from '../../types/finance'

const mocks = vi.hoisted(() => ({
  listContracts: vi.fn(), getContractFinancials: vi.fn(), createContract: vi.fn(),
  adjustContract: vi.fn(), cancelContract: vi.fn(), recordPayment: vi.fn(), replaceInstallments: vi.fn(),
  listRevenueCategories: vi.fn(),
  requireSupabase: vi.fn(),
}))
vi.mock('../../services/contractService', () => mocks)
vi.mock('../../lib/db', async (importOriginal) => ({
  ...await importOriginal<typeof import('../../lib/db')>(),
  requireSupabase: mocks.requireSupabase,
}))

import { ContractPanel } from './ContractPanel'

const contract: ContractListItem = {
  id: 'contract-1', owner_id: 'owner', client_id: 'client-1', source_link_id: null,
  creation_key: null, service: 'Site', total_value_cents: 100000, contracted_at: '2026-11-01',
  due_date: '2026-12-01', payment_method: null, payment_terms: null, status: 'active',
  notes: null, cancelled_at: null, created_at: '', updated_at: '', client_name: 'Empresa A',
}
const financials: ContractFinancials = {
  contract, installments: [], payments: [], allocations: [], receivedCents: 30000, pendingCents: 70000,
}

function deferred<T>() {
  let resolve!: (value: T) => void
  let reject!: (reason: unknown) => void
  const promise = new Promise<T>((resolvePromise, rejectPromise) => { resolve = resolvePromise; reject = rejectPromise })
  return { promise, resolve, reject }
}

afterEach(cleanup)

describe('ContractPanel', () => {
  beforeEach(() => {
    Object.values(mocks).forEach((mock) => mock.mockReset())
    mocks.listRevenueCategories.mockResolvedValue([])
    mocks.getContractFinancials.mockResolvedValue(financials)
    mocks.requireSupabase.mockReturnValue({
      from: vi.fn(() => ({
        select: vi.fn().mockReturnThis(),
        eq: vi.fn().mockReturnThis(),
        order: vi.fn().mockResolvedValue({ data: [{ id: 'client-1', name: 'Empresa A' }], error: null }),
      })),
    })
  })

  it('mostra contratado, recebido e pendente separadamente', async () => {
    render(<ContractPanel contracts={[contract]} />)
    await screen.findByText('R$ 300,00')
    expect(screen.getByText('Site').textContent).toBe('Site')
    expect(screen.getByText('R$ 1.000,00').textContent).toBe('R$ 1.000,00')
    expect(screen.getByText('R$ 700,00').textContent).toBe('R$ 700,00')
    expect(mocks.getContractFinancials).toHaveBeenCalledWith('contract-1')
  })

  it('contrato cancelado permanece leitura e sem ações de recebimento', async () => {
    render(<ContractPanel contracts={[{ ...contract, status: 'cancelled' }]} />)
    await screen.findByText('Cancelado')
    expect(screen.queryByRole('button', { name: 'Receber' })).toBeNull()
    expect(screen.queryByRole('button', { name: 'Cancelar contrato' })).toBeNull()
    expect(screen.queryByText('R$ 700,00')).toBeNull()
  })

  it('bloqueia a reescrita de parcelas após o primeiro pagamento e explica o motivo', async () => {
    mocks.getContractFinancials.mockResolvedValue({
      ...financials,
      payments: [{
        id: 'p1', owner_id: 'owner', contract_id: 'contract-1', idempotency_key: 'key-1',
        related_payment_id: null, type: 'receipt', amount_cents: 30000,
        received_at: '2026-11-26T12:00:00Z', payment_method: 'pix', notes: null,
        created_by: 'owner', created_at: '2026-11-26T12:00:00Z',
      }],
    })
    render(<ContractPanel contracts={[contract]} />)
    await screen.findByText('R$ 300,00')
    expect(screen.queryByRole('button', { name: 'Parcelas' })).toBeNull()
    expect(screen.getByText('As parcelas não podem ser reescritas após o primeiro pagamento.')).not.toBeNull()
  })

  it('preserva o último snapshot e exibe erro inline quando o refresh falha', async () => {
    mocks.getContractFinancials.mockResolvedValueOnce(financials).mockRejectedValueOnce(new Error('Falha de refresh'))
    const view = render(<ContractPanel contracts={[contract]} />)
    await screen.findByText('R$ 300,00')
    view.rerender(<ContractPanel contracts={[contract]} />)
    expect((await screen.findByRole('alert')).textContent).toContain('Falha de refresh')
    expect(screen.getByText('Site')).not.toBeNull()
    expect(screen.getByText('R$ 300,00')).not.toBeNull()
    for (const name of ['Parcelas', 'Ajustar total', 'Receber', 'Estornar', 'Cancelar contrato']) {
      expect((screen.getByRole('button', { name }) as HTMLButtonElement).disabled).toBe(false)
    }
    fireEvent.click(screen.getByRole('button', { name: 'Tentar novamente' }))
    for (const name of ['Parcelas', 'Ajustar total', 'Receber', 'Estornar', 'Cancelar contrato']) {
      expect((screen.getByRole('button', { name }) as HTMLButtonElement).disabled).toBe(true)
    }
    await waitFor(() => expect(screen.queryByRole('alert')).toBeNull())
    expect(screen.getByText('R$ 300,00')).not.toBeNull()
    expect((screen.getByRole('button', { name: 'Receber' }) as HTMLButtonElement).disabled).toBe(false)
  })

  it('desabilita mutações e fecha o pagamento durante o refresh após um recebimento', async () => {
    const refresh = deferred<ContractFinancials | null>()
    mocks.getContractFinancials.mockResolvedValueOnce(financials).mockReturnValueOnce(refresh.promise)
    mocks.recordPayment.mockResolvedValueOnce({ id: 'payment-1' })
    render(<ContractPanel contracts={[contract]} />)
    await screen.findByText('R$ 300,00')

    fireEvent.click(screen.getByRole('button', { name: 'Receber' }))
    fireEvent.change(screen.getByLabelText('Valor (R$) *'), { target: { value: '100,00' } })
    fireEvent.click(screen.getByRole('button', { name: 'Registrar recebimento' }))

    await waitFor(() => expect(mocks.getContractFinancials).toHaveBeenCalledTimes(2))
    expect(screen.queryByRole('dialog', { name: 'Registrar recebimento' })).toBeNull()
    for (const name of ['Parcelas', 'Ajustar total', 'Receber', 'Estornar', 'Cancelar contrato']) {
      expect((screen.getByRole('button', { name }) as HTMLButtonElement).disabled).toBe(true)
    }
    expect(screen.getByRole('status').textContent).toBe('Atualizando contratos...')
    expect(screen.getByText('R$ 300,00')).not.toBeNull()

    const updated: ContractFinancials = {
      ...financials,
      payments: [{
        id: 'payment-1', owner_id: 'owner', contract_id: 'contract-1', idempotency_key: 'key-1',
        related_payment_id: null, type: 'receipt', amount_cents: 10000,
        received_at: '2026-11-28T12:00:00Z', payment_method: 'pix', notes: null,
        revenue_category_id: null,
        created_by: 'owner', created_at: '2026-11-28T12:00:00Z',
      }],
      receivedCents: 40000,
      pendingCents: 60000,
    }
    await act(async () => { refresh.resolve(updated); await refresh.promise })
    await screen.findByText('R$ 400,00')
    expect(screen.queryByRole('button', { name: 'Parcelas' })).toBeNull()
    for (const name of ['Ajustar total', 'Receber', 'Estornar', 'Cancelar contrato']) {
      expect((screen.getByRole('button', { name }) as HTMLButtonElement).disabled).toBe(false)
    }
    expect(screen.getByText('R$ 600,00')).not.toBeNull()
  })

  it.each([
    { action: 'Parcelas', dialog: 'Editar parcelas' },
    { action: 'Ajustar total', dialog: 'Ajustar total do contrato' },
    { action: 'Receber', dialog: 'Registrar recebimento' },
    { action: 'Cancelar contrato', dialog: 'Cancelar contrato' },
  ])('fecha $dialog quando um refresh externo começa', async ({ action, dialog }) => {
    const refresh = deferred<ContractFinancials | null>()
    mocks.getContractFinancials.mockResolvedValueOnce(financials).mockReturnValueOnce(refresh.promise)
    const view = render(<ContractPanel contracts={[contract]} />)
    await screen.findByText('R$ 300,00')
    fireEvent.click(screen.getByRole('button', { name: action }))
    expect(screen.getByRole('dialog', { name: dialog })).not.toBeNull()

    view.rerender(<ContractPanel contracts={[contract]} />)
    await waitFor(() => expect(mocks.getContractFinancials).toHaveBeenCalledTimes(2))
    expect(screen.queryByRole('dialog', { name: dialog })).toBeNull()
    expect((screen.getByRole('button', { name: 'Receber' }) as HTMLButtonElement).disabled).toBe(true)
    await act(async () => { refresh.resolve(financials); await refresh.promise })
    await waitFor(() => expect((screen.getByRole('button', { name: 'Receber' }) as HTMLButtonElement).disabled).toBe(false))
  })

  it('descarta resposta obsoleta de contrato anterior', async () => {
    const other = { ...contract, id: 'contract-2', service: 'Outro', client_name: 'Empresa B' }
    const otherFinancials = { ...financials, contract: other }
    const first = deferred<ContractFinancials | null>()
    const second = deferred<ContractFinancials | null>()
    mocks.getContractFinancials.mockReturnValueOnce(first.promise).mockReturnValueOnce(second.promise)
    const view = render(<ContractPanel contracts={[contract]} />)
    await waitFor(() => expect(mocks.getContractFinancials).toHaveBeenCalledWith('contract-1'))
    view.rerender(<ContractPanel contracts={[other]} />)
    await waitFor(() => expect(mocks.getContractFinancials).toHaveBeenCalledWith('contract-2'))
    await act(async () => { second.resolve(otherFinancials); await second.promise })
    expect(await screen.findByText('Outro')).not.toBeNull()
    await act(async () => { first.resolve(financials); await first.promise })
    expect(screen.queryByText('Site')).toBeNull()
    expect(screen.getByText('Outro')).not.toBeNull()
  })

  it('descarta a resposta de clientes de uma abertura anterior do novo contrato', async () => {
    type ClientQueryResult = { data: Array<{ id: string; name: string }>; error: null }
    const first = deferred<ClientQueryResult>()
    const second = deferred<ClientQueryResult>()
    const order = vi.fn().mockReturnValueOnce(first.promise).mockReturnValueOnce(second.promise)
    const query = {
      select: vi.fn().mockReturnThis(),
      eq: vi.fn().mockReturnThis(),
      order,
    }
    mocks.requireSupabase.mockReturnValue({ from: vi.fn(() => query) })
    render(<ContractPanel contracts={[contract]} />)
    await screen.findByText('R$ 300,00')

    fireEvent.click(screen.getByRole('button', { name: 'Novo contrato' }))
    await waitFor(() => expect(order).toHaveBeenCalledTimes(1))
    fireEvent.click(screen.getByRole('button', { name: 'Fechar' }))
    fireEvent.click(screen.getByRole('button', { name: 'Novo contrato' }))
    await waitFor(() => expect(order).toHaveBeenCalledTimes(2))

    await act(async () => {
      second.resolve({ data: [{ id: 'client-2', name: 'Empresa Nova' }], error: null })
      await second.promise
    })
    expect(await screen.findByRole('option', { name: 'Empresa Nova' })).not.toBeNull()
    await act(async () => {
      first.resolve({ data: [{ id: 'client-1', name: 'Empresa Antiga' }], error: null })
      await first.promise
    })
    expect(screen.getByRole('option', { name: 'Empresa Nova' })).not.toBeNull()
    expect(screen.queryByRole('option', { name: 'Empresa Antiga' })).toBeNull()
  })

  it('congela o payload da criação após a primeira tentativa e renova a chave ao reabrir', async () => {
    mocks.createContract
      .mockRejectedValueOnce(new Error('Falha temporária.'))
      .mockResolvedValueOnce({ id: 'contract-created' })
      .mockResolvedValueOnce({ id: 'contract-reopened' })
    render(<ContractPanel contracts={[contract]} />)
    await screen.findByText('R$ 300,00')

    fireEvent.click(screen.getByRole('button', { name: 'Novo contrato' }))
    await screen.findByRole('option', { name: 'Empresa A' })
    fireEvent.change(screen.getByLabelText('Cliente *'), { target: { value: 'client-1' } })
    fireEvent.change(screen.getByLabelText('Serviço *'), { target: { value: 'Site original' } })
    fireEvent.change(screen.getByLabelText('Valor total (R$) *'), { target: { value: '1.000,00' } })
    fireEvent.change(screen.getByLabelText('Data da contratação *'), { target: { value: '2026-11-01' } })
    fireEvent.change(screen.getByLabelText('Vencimento geral'), { target: { value: '2026-12-01' } })
    fireEvent.change(screen.getByLabelText('Forma de pagamento'), { target: { value: 'cartao' } })
    fireEvent.change(screen.getByLabelText('Condições de pagamento'), { target: { value: '2x' } })
    fireEvent.change(screen.getByLabelText('Notas'), { target: { value: 'Observação original' } })
    fireEvent.click(screen.getByRole('button', { name: 'Salvar contrato' }))

    expect((await screen.findByRole('alert')).textContent).toBe('Falha temporária.')
    const editableLabels = [
      'Cliente *', 'Serviço *', 'Valor total (R$) *', 'Data da contratação *',
      'Vencimento geral', 'Forma de pagamento', 'Condições de pagamento', 'Notas',
    ]
    for (const label of editableLabels) {
      expect((screen.getByLabelText(label) as HTMLInputElement).disabled).toBe(true)
    }
    const firstPayload = mocks.createContract.mock.calls[0][0]
    expect(firstPayload).toEqual({
      creationKey: expect.any(String), clientId: 'client-1', service: 'Site original', totalValueCents: 100000,
      contractedAt: '2026-11-01', dueDate: '2026-12-01', paymentMethod: 'cartao',
      paymentTerms: '2x', notes: 'Observação original',
    })

    fireEvent.change(screen.getByLabelText('Serviço *'), { target: { value: 'Site alterado' } })
    fireEvent.change(screen.getByLabelText('Valor total (R$) *'), { target: { value: '250,00' } })
    fireEvent.change(screen.getByLabelText('Vencimento geral'), { target: { value: '2026-12-20' } })
    fireEvent.change(screen.getByLabelText('Forma de pagamento'), { target: { value: 'pix' } })
    fireEvent.change(screen.getByLabelText('Condições de pagamento'), { target: { value: 'À vista' } })
    fireEvent.change(screen.getByLabelText('Notas'), { target: { value: 'Observação alterada' } })
    fireEvent.click(screen.getByRole('button', { name: 'Tentar novamente' }))
    await waitFor(() => expect(mocks.createContract).toHaveBeenCalledTimes(2))
    const retryPayload = mocks.createContract.mock.calls[1][0]
    expect(retryPayload).toBe(firstPayload)
    expect(retryPayload).toEqual(firstPayload)
    expect(retryPayload.creationKey).toBe(firstPayload.creationKey)
    await waitFor(() => expect(screen.queryByRole('dialog', { name: 'Novo contrato' })).toBeNull())

    fireEvent.click(screen.getByRole('button', { name: 'Novo contrato' }))
    await screen.findByRole('option', { name: 'Empresa A' })
    fireEvent.change(screen.getByLabelText('Cliente *'), { target: { value: 'client-1' } })
    fireEvent.change(screen.getByLabelText('Serviço *'), { target: { value: 'Contrato reaberto' } })
    fireEvent.change(screen.getByLabelText('Valor total (R$) *'), { target: { value: '250,00' } })
    fireEvent.change(screen.getByLabelText('Data da contratação *'), { target: { value: '2026-11-02' } })
    fireEvent.click(screen.getByRole('button', { name: 'Salvar contrato' }))
    await waitFor(() => expect(mocks.createContract).toHaveBeenCalledTimes(3))
    expect(mocks.createContract.mock.calls[2][0].creationKey).not.toBe(firstPayload.creationKey)
  })

  it('vincula descrições e alertas dos diálogos de contrato', async () => {
    render(<ContractPanel contracts={[contract]} clientId="client-1" clientName="Empresa A" />)
    await screen.findByText('R$ 300,00')

    fireEvent.click(screen.getByRole('button', { name: 'Ajustar total' }))
    fireEvent.change(screen.getByLabelText('Novo total (R$) *'), { target: { value: '' } })
    fireEvent.click(screen.getByRole('button', { name: 'Salvar ajuste' }))
    let dialog = screen.getByRole('dialog', { name: 'Ajustar total do contrato' })
    expect(dialog.getAttribute('aria-describedby')).toBe('adjust-contract-description adjust-contract-error')
    expect(document.getElementById('adjust-contract-description')?.textContent).toContain('Recebido líquido atual:')
    expect(document.getElementById('adjust-contract-error')).toBe(screen.getByRole('alert'))
    fireEvent.click(screen.getByRole('button', { name: 'Fechar' }))

    fireEvent.click(screen.getByRole('button', { name: 'Cancelar contrato' }))
    dialog = screen.getByRole('dialog', { name: 'Cancelar contrato' })
    expect(dialog.getAttribute('aria-describedby')).toBe('cancel-contract-description')
    expect(document.getElementById('cancel-contract-description')?.textContent).toContain('Recebimentos e estornos históricos permanecem.')
    fireEvent.click(screen.getByRole('button', { name: 'Voltar' }))

    fireEvent.click(screen.getByRole('button', { name: 'Novo contrato' }))
    fireEvent.click(screen.getByRole('button', { name: 'Salvar contrato' }))
    dialog = screen.getByRole('dialog', { name: 'Novo contrato' })
    expect(dialog.getAttribute('aria-describedby')).toBe('new-contract-error')
    expect(document.getElementById('new-contract-error')).toBe(screen.getByRole('alert'))
  })
})
