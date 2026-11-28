// @vitest-environment jsdom
import { act, cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import type { ContractFinancials, ContractListItem } from '../../types/finance'

const mocks = vi.hoisted(() => ({
  listContracts: vi.fn(), getContractFinancials: vi.fn(), createContract: vi.fn(),
  adjustContract: vi.fn(), cancelContract: vi.fn(), recordPayment: vi.fn(), replaceInstallments: vi.fn(),
}))
vi.mock('../../services/contractService', () => mocks)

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
    mocks.getContractFinancials.mockResolvedValue(financials)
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
    fireEvent.click(screen.getByRole('button', { name: 'Tentar novamente' }))
    await waitFor(() => expect(screen.queryByRole('alert')).toBeNull())
    expect(screen.getByText('R$ 300,00')).not.toBeNull()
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
