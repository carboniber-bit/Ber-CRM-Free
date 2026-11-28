// @vitest-environment jsdom
import { act, cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import type { ExpenseCategory, FinancialExpense } from '../../types/finance'

const mocks = vi.hoisted(() => ({ createExpense: vi.fn(), updateExpense: vi.fn(), updateExpenseNotes: vi.fn() }))
vi.mock('../../services/expenseService', () => mocks)
import { ExpenseForm } from './ExpenseForm'

const category: ExpenseCategory = { id: 'cat-1', owner_id: 'owner', name: 'Hospedagem', archived_at: null, created_at: '', updated_at: '' }
const paid: FinancialExpense = {
  id: 'expense-1', owner_id: 'owner', description: 'Servidor', category_id: 'cat-1', amount_cents: 1250,
  expense_date: '2026-11-01', due_date: '2026-11-02', paid_at: '2026-11-02', payment_method: 'pix', status: 'paid',
  project_id: null, contract_id: null, notes: '', cancelled_at: null, created_at: '', updated_at: '',
}
const pending: FinancialExpense = {
  ...paid, due_date: '2026-11-02', paid_at: null, payment_method: null, status: 'pending', notes: null,
}

function deferred<T>() {
  let resolve!: (value: T) => void
  let reject!: (reason?: unknown) => void
  const promise = new Promise<T>((resolvePromise, rejectPromise) => { resolve = resolvePromise; reject = rejectPromise })
  return { promise, resolve, reject }
}

afterEach(cleanup)

describe('ExpenseForm', () => {
  beforeEach(() => Object.values(mocks).forEach((mock) => mock.mockReset()))

  it('cria despesa pendente com categoria e valor em centavos', async () => {
    mocks.createExpense.mockResolvedValue({ ...paid, status: 'pending' })
    render(<ExpenseForm open categories={[category]} projects={[]} contracts={[]} onClose={vi.fn()} onSaved={vi.fn()} />)
    fireEvent.change(screen.getByLabelText('Descrição *'), { target: { value: 'Domínio' } })
    fireEvent.change(screen.getByLabelText('Categoria'), { target: { value: 'cat-1' } })
    fireEvent.change(screen.getByLabelText('Valor (R$) *'), { target: { value: '12,50' } })
    fireEvent.click(screen.getByRole('button', { name: 'Salvar despesa' }))
    await waitFor(() => expect(mocks.createExpense).toHaveBeenCalledWith(expect.objectContaining({ description: 'Domínio', categoryId: 'cat-1', amountCents: 1250 })))
  })

  it('despesa paga expõe somente notas e chama updateExpenseNotes', async () => {
    mocks.updateExpenseNotes.mockResolvedValue({ ...paid, notes: 'Nota fiscal recebida' })
    render(<ExpenseForm open expense={paid} categories={[category]} projects={[]} contracts={[]} onClose={vi.fn()} onSaved={vi.fn()} />)
    expect(screen.queryByLabelText('Valor (R$) *')).toBeNull()
    expect(screen.queryByLabelText('Data da despesa *')).toBeNull()
    fireEvent.change(screen.getByLabelText('Notas complementares'), { target: { value: 'Nota fiscal recebida' } })
    fireEvent.click(screen.getByRole('button', { name: 'Salvar notas' }))
    await waitFor(() => expect(mocks.updateExpenseNotes).toHaveBeenCalledWith('expense-1', { notes: 'Nota fiscal recebida' }))
    expect(mocks.updateExpense).not.toHaveBeenCalled()
  })

  it('vincula a descrição e o alerta do formulário de despesa paga', async () => {
    mocks.updateExpenseNotes.mockRejectedValue(new Error('Falha ao salvar notas'))
    render(<ExpenseForm open expense={paid} categories={[category]} projects={[]} contracts={[]} onClose={vi.fn()} onSaved={vi.fn()} />)
    fireEvent.click(screen.getByRole('button', { name: 'Salvar notas' }))
    const alert = await screen.findByRole('alert')
    const dialog = screen.getByRole('dialog', { name: 'Editar despesa' })
    expect(dialog.getAttribute('aria-describedby')).toBe('expense-form-description expense-form-error')
    expect(document.getElementById('expense-form-description')?.textContent).toContain('Valor, data e status estão imutáveis.')
    expect(document.getElementById('expense-form-error')).toBe(alert)
  })

  it('aceita despesa pendente com valor zero', async () => {
    mocks.createExpense.mockResolvedValue(pending)
    render(<ExpenseForm open categories={[]} projects={[]} contracts={[]} onClose={vi.fn()} onSaved={vi.fn()} />)
    fireEvent.change(screen.getByLabelText('Descrição *'), { target: { value: 'Cortesia' } })
    fireEvent.change(screen.getByLabelText('Valor (R$) *'), { target: { value: '0,00' } })
    fireEvent.click(screen.getByRole('button', { name: 'Salvar despesa' }))
    await waitFor(() => expect(mocks.createExpense).toHaveBeenCalledWith(expect.objectContaining({ description: 'Cortesia', amountCents: 0 })))
  })

  it('despesa cancelada também expõe somente notas', async () => {
    const cancelled: FinancialExpense = { ...paid, status: 'cancelled', paid_at: null, payment_method: null, cancelled_at: '2026-11-03T12:00:00Z' }
    mocks.updateExpenseNotes.mockResolvedValue({ ...cancelled, notes: 'Cancelamento justificado' })
    render(<ExpenseForm open expense={cancelled} categories={[category]} projects={[]} contracts={[]} onClose={vi.fn()} onSaved={vi.fn()} />)
    for (const label of ['Descrição *', 'Categoria', 'Valor (R$) *', 'Data da despesa *', 'Vencimento', 'Projeto', 'Contrato']) {
      expect(screen.queryByLabelText(label)).toBeNull()
    }
    fireEvent.change(screen.getByLabelText('Notas complementares'), { target: { value: 'Cancelamento justificado' } })
    fireEvent.click(screen.getByRole('button', { name: 'Salvar notas' }))
    await waitFor(() => expect(mocks.updateExpenseNotes).toHaveBeenCalledWith('expense-1', { notes: 'Cancelamento justificado' }))
    expect(mocks.updateExpense).not.toHaveBeenCalled()
  })

  it('limpa o vínculo incompatível ao alternar projeto e contrato', () => {
    const projects = [
      { id: 'project-1', name: 'Projeto A', client_id: 'client-1' },
      { id: 'project-2', name: 'Projeto B', client_id: 'client-2' },
    ]
    const contracts = [
      { id: 'contract-1', service: 'Contrato A', client_id: 'client-1' },
      { id: 'contract-2', service: 'Contrato B', client_id: 'client-2' },
    ]
    render(<ExpenseForm open categories={[]} projects={projects} contracts={contracts} onClose={vi.fn()} onSaved={vi.fn()} />)
    const project = screen.getByLabelText('Projeto') as HTMLSelectElement
    const contract = screen.getByLabelText('Contrato') as HTMLSelectElement
    fireEvent.change(project, { target: { value: 'project-1' } })
    fireEvent.change(contract, { target: { value: 'contract-2' } })
    expect(project.value).toBe('')
    fireEvent.change(project, { target: { value: 'project-2' } })
    fireEvent.change(contract, { target: { value: 'contract-1' } })
    expect(project.value).toBe('')
    fireEvent.change(contract, { target: { value: 'contract-1' } })
    fireEvent.change(project, { target: { value: 'project-2' } })
    expect(contract.value).toBe('')
  })

  it('rejeita projeto e contrato de clientes diferentes já vinculados', async () => {
    render(<ExpenseForm open expense={{ ...pending, project_id: 'project-1', contract_id: 'contract-2' }} categories={[]}
      projects={[{ id: 'project-1', name: 'Projeto A', client_id: 'client-1' }, { id: 'project-2', name: 'Projeto B', client_id: 'client-2' }]}
      contracts={[{ id: 'contract-1', service: 'Contrato A', client_id: 'client-1' }, { id: 'contract-2', service: 'Contrato B', client_id: 'client-2' }]}
      onClose={vi.fn()} onSaved={vi.fn()} />)
    fireEvent.click(screen.getByRole('button', { name: 'Salvar despesa' }))
    expect((await screen.findByRole('alert')).textContent).toBe('Projeto e contrato devem pertencer ao mesmo cliente.')
    expect(mocks.updateExpense).not.toHaveBeenCalled()
  })

  it('impede criação duplicada síncrona e permite retry após falha', async () => {
    const request = deferred<FinancialExpense>()
    mocks.createExpense.mockReturnValueOnce(request.promise).mockResolvedValueOnce(pending)
    const onSaved = vi.fn()
    render(<ExpenseForm open categories={[]} projects={[]} contracts={[]} onClose={vi.fn()} onSaved={onSaved} />)
    fireEvent.change(screen.getByLabelText('Descrição *'), { target: { value: 'Domínio' } })
    fireEvent.change(screen.getByLabelText('Valor (R$) *'), { target: { value: '12,50' } })
    const dialog = screen.getByRole('dialog', { name: 'Nova despesa' })
    fireEvent.submit(dialog)
    const submit = screen.getByRole('button', { name: 'Salvando...' }) as HTMLButtonElement
    expect(submit.disabled).toBe(true)
    fireEvent.submit(dialog)
    expect(mocks.createExpense).toHaveBeenCalledTimes(1)
    await act(async () => { request.reject(new Error('Falha temporária')); await request.promise.catch(() => undefined) })
    expect((await screen.findByRole('alert')).textContent).toBe('Falha temporária')
    expect((screen.getByRole('button', { name: 'Salvar despesa' }) as HTMLButtonElement).disabled).toBe(false)
    fireEvent.submit(dialog)
    await waitFor(() => expect(mocks.createExpense).toHaveBeenCalledTimes(2))
    await waitFor(() => expect(onSaved).toHaveBeenCalledTimes(1))
  })

  it('impede atualização duplicada síncrona e libera a guarda após sucesso', async () => {
    const request = deferred<FinancialExpense>()
    mocks.updateExpense.mockReturnValueOnce(request.promise).mockResolvedValueOnce(pending)
    const onSaved = vi.fn()
    render(<ExpenseForm open expense={pending} categories={[category]} projects={[]} contracts={[]} onClose={vi.fn()} onSaved={onSaved} />)
    const dialog = screen.getByRole('dialog', { name: 'Editar despesa' })
    fireEvent.submit(dialog)
    expect((screen.getByRole('button', { name: 'Salvando...' }) as HTMLButtonElement).disabled).toBe(true)
    fireEvent.submit(dialog)
    expect(mocks.updateExpense).toHaveBeenCalledTimes(1)
    await act(async () => { request.resolve(pending); await request.promise })
    await waitFor(() => expect(onSaved).toHaveBeenCalledTimes(1))
    expect((screen.getByRole('button', { name: 'Salvar despesa' }) as HTMLButtonElement).disabled).toBe(false)
    fireEvent.submit(dialog)
    await waitFor(() => expect(mocks.updateExpense).toHaveBeenCalledTimes(2))
  })

  it('impede notas duplicadas síncronas e permite retry após falha', async () => {
    const request = deferred<FinancialExpense>()
    mocks.updateExpenseNotes.mockReturnValueOnce(request.promise).mockResolvedValueOnce({ ...paid, notes: 'Nota fiscal' })
    render(<ExpenseForm open expense={paid} categories={[category]} projects={[]} contracts={[]} onClose={vi.fn()} onSaved={vi.fn()} />)
    fireEvent.change(screen.getByLabelText('Notas complementares'), { target: { value: 'Nota fiscal' } })
    const dialog = screen.getByRole('dialog', { name: 'Editar despesa' })
    fireEvent.submit(dialog)
    expect((screen.getByRole('button', { name: 'Salvando...' }) as HTMLButtonElement).disabled).toBe(true)
    fireEvent.submit(dialog)
    expect(mocks.updateExpenseNotes).toHaveBeenCalledTimes(1)
    await act(async () => { request.reject(new Error('Falha temporária')); await request.promise.catch(() => undefined) })
    expect((await screen.findByRole('alert')).textContent).toBe('Falha temporária')
    fireEvent.submit(dialog)
    await waitFor(() => expect(mocks.updateExpenseNotes).toHaveBeenCalledTimes(2))
  })
})
