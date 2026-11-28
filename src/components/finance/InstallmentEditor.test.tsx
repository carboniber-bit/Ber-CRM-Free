// @vitest-environment jsdom
import { cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import type { ContractListItem, InstallmentFinancial } from '../../types/finance'

const mocks = vi.hoisted(() => ({ replaceInstallments: vi.fn() }))
vi.mock('../../services/contractService', () => ({ replaceInstallments: mocks.replaceInstallments }))

import { InstallmentEditor } from './InstallmentEditor'

const contract: ContractListItem = {
  id: 'contract-1', owner_id: 'owner', client_id: 'client-1', source_link_id: null,
  creation_key: null, service: 'Site', total_value_cents: 100000, contracted_at: '2026-11-01',
  due_date: '2026-12-01', payment_method: null, payment_terms: null, status: 'active',
  notes: null, cancelled_at: null, created_at: '', updated_at: '', client_name: 'Empresa A',
}
const installments: InstallmentFinancial[] = [{
  id: 'i1', owner_id: 'owner', contract_id: 'contract-1', position: 0, amount_cents: 100000,
  due_date: '2026-12-01', notes: null, created_at: '', updated_at: '', allocated_cents: 0,
  remaining_cents: 100000, status: 'pending',
}]

afterEach(cleanup)

describe('InstallmentEditor', () => {
  beforeEach(() => mocks.replaceInstallments.mockReset())

  it('bloqueia soma diferente do total', async () => {
    render(<InstallmentEditor open contract={contract} installments={installments} onClose={vi.fn()} onSaved={vi.fn()} />)
    fireEvent.change(screen.getByLabelText('Valor da parcela 1 (R$) *'), { target: { value: '900,00' } })
    fireEvent.click(screen.getByRole('button', { name: 'Salvar parcelas' }))
    expect((await screen.findByText('A soma das parcelas deve ser igual ao valor do contrato.')).textContent)
      .toBe('A soma das parcelas deve ser igual ao valor do contrato.')
    const dialog = screen.getByRole('dialog', { name: 'Editar parcelas' })
    expect(dialog.getAttribute('aria-modal')).toBe('true')
    expect(dialog.getAttribute('aria-describedby')).toBe('installment-editor-description installment-editor-error')
    expect(document.getElementById('installment-editor-description')?.textContent).toContain('Total:')
    expect(document.getElementById('installment-editor-error')).toBe(screen.getByRole('alert'))
    expect(mocks.replaceInstallments).not.toHaveBeenCalled()
  })

  it('salva valores em centavos', async () => {
    mocks.replaceInstallments.mockResolvedValue(installments)
    const onSaved = vi.fn()
    render(<InstallmentEditor open contract={contract} installments={installments} onClose={vi.fn()} onSaved={onSaved} />)
    fireEvent.click(screen.getByRole('button', { name: 'Salvar parcelas' }))
    await waitFor(() => expect(onSaved).toHaveBeenCalledTimes(1))
    expect(mocks.replaceInstallments).toHaveBeenCalledWith('contract-1', [
      { amountCents: 100000, dueDate: '2026-12-01', notes: '' },
    ])
  })

  it('preserva o erro do servidor e não avisa sucesso quando a escrita falha', async () => {
    mocks.replaceInstallments.mockRejectedValueOnce(new Error('Não foi possível substituir as parcelas.'))
    const onSaved = vi.fn()
    const onClose = vi.fn()
    render(<InstallmentEditor open contract={contract} installments={installments} onClose={onClose} onSaved={onSaved} />)
    fireEvent.click(screen.getByRole('button', { name: 'Salvar parcelas' }))
    expect((await screen.findByRole('alert')).textContent).toBe('Não foi possível substituir as parcelas.')
    expect(screen.getByRole('dialog', { name: 'Editar parcelas' })).not.toBeNull()
    expect(onSaved).not.toHaveBeenCalled()
    expect(onClose).not.toHaveBeenCalled()
  })

  it('remove a última parcela e envia array vazio', async () => {
    mocks.replaceInstallments.mockResolvedValue([])
    const onSaved = vi.fn()
    render(<InstallmentEditor open contract={contract} installments={installments} onClose={vi.fn()} onSaved={onSaved} />)
    fireEvent.click(screen.getByRole('button', { name: 'Remover' }))
    expect(screen.queryByLabelText('Valor da parcela 1 (R$) *')).toBeNull()
    fireEvent.click(screen.getByRole('button', { name: 'Salvar parcelas' }))
    await waitFor(() => expect(onSaved).toHaveBeenCalledTimes(1))
    expect(mocks.replaceInstallments).toHaveBeenCalledWith('contract-1', [])
  })
})
