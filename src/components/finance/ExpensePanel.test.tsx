// @vitest-environment jsdom
import { act, cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import type { ExpenseCategory, FinancialExpense } from '../../types/finance'
import { FIRST_MEMBER_ID, SECOND_MEMBER_ID, memberFixtures } from '../../test/teamFixtures'

const mocks = vi.hoisted(() => ({
  listExpenses: vi.fn(), listExpensesForClient: vi.fn(), listCategories: vi.fn(), payExpense: vi.fn(), cancelExpense: vi.fn(),
}))
vi.mock('../../services/expenseService', () => mocks)
import { ExpensePanel } from './ExpensePanel'

const category: ExpenseCategory = { id: 'cat-1', owner_id: 'owner', name: 'Hospedagem', archived_at: null, created_at: '', updated_at: '' }
const expense: FinancialExpense = {
  id: 'expense-1', owner_id: 'owner', description: 'Servidor', category_id: 'cat-1', amount_cents: 1250,
  expense_date: '2026-11-01', due_date: '2026-10-31', paid_at: null, payment_method: null, status: 'pending',
  project_id: null, contract_id: null, notes: null, cancelled_at: null, created_at: '', updated_at: '',
}

function deferred<T>() {
  let resolve!: (value: T) => void
  let reject!: (reason?: unknown) => void
  const promise = new Promise<T>((resolvePromise, rejectPromise) => { resolve = resolvePromise; reject = rejectPromise })
  return { promise, resolve, reject }
}

afterEach(cleanup)

describe('ExpensePanel', () => {
  beforeEach(() => {
    Object.values(mocks).forEach((mock) => mock.mockReset())
    mocks.listExpenses.mockResolvedValue([expense])
    mocks.listCategories.mockResolvedValue([category])
  })

  it('marca vencimento e oferece edição, baixa e cancelamento da pendente', async () => {
    render(<ExpensePanel projects={[]} contracts={[]} />)
    expect((await screen.findByText('Servidor')).textContent).toBe('Servidor')
    expect(screen.getByText('Vencida').textContent).toBe('Vencida')
    expect(screen.getByRole('button', { name: 'Editar despesa' })).not.toBeNull()
    expect(screen.getByRole('button', { name: 'Pagar despesa' })).not.toBeNull()
    expect(screen.getByRole('button', { name: 'Cancelar despesa' })).not.toBeNull()
  })

  it('painel do cliente usa a coleção restrita por vínculos', async () => {
    mocks.listExpensesForClient.mockResolvedValue([])
    render(<ExpensePanel clientId="client-1" projects={[]} contracts={[]} />)
    await screen.findByText('Nenhuma despesa cadastrada.')
    expect(mocks.listExpensesForClient).toHaveBeenCalledWith('client-1', {})
    expect(mocks.listExpenses).not.toHaveBeenCalled()
  })

  it('filtro de status usa a coleção sem apagar dados exibidos', async () => {
    render(<ExpensePanel projects={[]} contracts={[]} />)
    await screen.findByText('Servidor')
    fireEvent.change(screen.getByLabelText('Status das despesas'), { target: { value: 'paid' } })
    expect(mocks.listExpenses).toHaveBeenCalledWith({ status: 'paid' })
    expect(screen.getByText('Servidor')).not.toBeNull()
  })

  it('descarta resposta obsoleta do filtro anterior', async () => {
    const pending = deferred<FinancialExpense[]>()
    const paid = deferred<FinancialExpense[]>()
    mocks.listExpenses.mockReturnValueOnce(pending.promise).mockReturnValueOnce(paid.promise)
    render(<ExpensePanel projects={[]} contracts={[]} />)
    await waitFor(() => expect(mocks.listExpenses).toHaveBeenCalledTimes(1))
    fireEvent.change(screen.getByLabelText('Status das despesas'), { target: { value: 'paid' } })
    await waitFor(() => expect(mocks.listExpenses).toHaveBeenCalledTimes(2))
    await act(async () => { paid.resolve([{ ...expense, status: 'paid', paid_at: '2026-11-25T03:00:00Z' }]); await paid.promise })
    expect(await screen.findByText('Paga')).not.toBeNull()
    await act(async () => { pending.resolve([expense]); await pending.promise })
    expect(screen.queryByText('Vencida')).toBeNull()
    expect(screen.getByText('Paga')).not.toBeNull()
  })

  it('descarta resposta obsoleta de cliente anterior', async () => {
    const first = deferred<FinancialExpense[]>()
    const second = deferred<FinancialExpense[]>()
    mocks.listExpensesForClient.mockReturnValueOnce(first.promise).mockReturnValueOnce(second.promise)
    const view = render(<ExpensePanel clientId="client-1" projects={[]} contracts={[]} />)
    await waitFor(() => expect(mocks.listExpensesForClient).toHaveBeenCalledWith('client-1', {}))
    view.rerender(<ExpensePanel clientId="client-2" projects={[]} contracts={[]} />)
    await waitFor(() => expect(mocks.listExpensesForClient).toHaveBeenCalledWith('client-2', {}))
    await act(async () => { second.resolve([{ ...expense, id: 'expense-2', description: 'Despesa B' }]); await second.promise })
    expect(await screen.findByText('Despesa B')).not.toBeNull()
    await act(async () => { first.resolve([{ ...expense, description: 'Despesa A' }]); await first.promise })
    expect(screen.queryByText('Despesa A')).toBeNull()
    expect(screen.getByText('Despesa B')).not.toBeNull()
  })

  it('vincula a descrição do cancelamento de despesa', async () => {
    render(<ExpensePanel projects={[]} contracts={[]} />)
    await screen.findByText('Servidor')
    fireEvent.click(screen.getByRole('button', { name: 'Cancelar despesa' }))
    const dialog = screen.getByRole('dialog', { name: 'Cancelar despesa' })
    expect(dialog.getAttribute('aria-modal')).toBe('true')
    expect(dialog.getAttribute('aria-describedby')).toBe('cancel-expense-description')
    expect(document.getElementById('cancel-expense-description')?.textContent).toContain('O registro será preservado.')
  })

  it.each([
    ['2026-11-25', '2026-11-25T03:00:00.000Z'],
    ['2027-01-01', '2027-01-01T03:00:00.000Z'],
    ['2018-11-05', '2018-11-05T02:00:00.000Z'],
  ])('converte %s para meia-noite de São Paulo', async (date, expectedIso) => {
    render(<ExpensePanel projects={[]} contracts={[]} />)
    await screen.findByText('Servidor')
    fireEvent.click(screen.getByRole('button', { name: 'Pagar despesa' }))
    fireEvent.change(screen.getByLabelText('Data do pagamento'), { target: { value: date } })
    fireEvent.click(screen.getByRole('button', { name: 'Confirmar pagamento' }))
    await waitFor(() => expect(mocks.payExpense).toHaveBeenCalledWith('expense-1', expectedIso, 'pix'))
  })

  it('rejeita data sem meia-noite válida em São Paulo', async () => {
    render(<ExpensePanel projects={[]} contracts={[]} />)
    await screen.findByText('Servidor')
    fireEvent.click(screen.getByRole('button', { name: 'Pagar despesa' }))
    fireEvent.change(screen.getByLabelText('Data do pagamento'), { target: { value: '2018-11-04' } })
    fireEvent.click(screen.getByRole('button', { name: 'Confirmar pagamento' }))
    expect(await screen.findByRole('alert')).not.toBeNull()
    expect(screen.getByRole('alert').textContent).toContain('Não existe meia-noite')
    const dialog = screen.getByRole('dialog', { name: 'Pagar despesa' })
    expect(dialog.getAttribute('aria-describedby')).toBe('pay-expense-description pay-expense-error')
    expect(document.getElementById('pay-expense-description')?.textContent).toContain('Servidor')
    expect(document.getElementById('pay-expense-error')).toBe(screen.getByRole('alert'))
    expect(mocks.payExpense).not.toHaveBeenCalled()
  })

  it.each(['paid', 'cancelled'] as const)('despesa %s oferece somente edição de notas', async (status) => {
    mocks.listExpenses.mockResolvedValue([{ ...expense, status, paid_at: status === 'paid' ? '2026-11-02T03:00:00Z' : null, cancelled_at: status === 'cancelled' ? '2026-11-03T12:00:00Z' : null }])
    render(<ExpensePanel projects={[]} contracts={[]} />)
    await screen.findByText(status === 'paid' ? 'Paga' : 'Cancelada')
    expect(screen.queryByRole('button', { name: 'Editar despesa' })).toBeNull()
    expect(screen.queryByRole('button', { name: 'Pagar despesa' })).toBeNull()
    expect(screen.queryByRole('button', { name: 'Cancelar despesa' })).toBeNull()
    fireEvent.click(screen.getByRole('button', { name: 'Editar notas' }))
    expect(screen.getByRole('dialog', { name: 'Editar despesa' })).not.toBeNull()
    expect(screen.queryByLabelText('Valor (R$) *')).toBeNull()
    expect(screen.queryByLabelText('Data da despesa *')).toBeNull()
    expect(screen.getByRole('button', { name: 'Salvar notas' })).not.toBeNull()
  })

  it('preserva as despesas exibidas quando um refresh falha', async () => {
    mocks.listExpenses.mockResolvedValueOnce([expense]).mockRejectedValueOnce(new Error('Falha de atualização'))
    render(<ExpensePanel projects={[]} contracts={[]} />)
    await screen.findByText('Servidor')
    fireEvent.change(screen.getByLabelText('Status das despesas'), { target: { value: 'paid' } })
    expect((await screen.findByRole('alert')).textContent).toContain('Falha de atualização')
    expect(screen.getByText('Servidor')).not.toBeNull()
    expect(screen.getByText('Vencida')).not.toBeNull()
  })

  it('impede fechamento rápido do pagamento pendente e preserva uma única requisição', async () => {
    const request = deferred<FinancialExpense>()
    mocks.payExpense.mockReturnValueOnce(request.promise).mockResolvedValueOnce({ ...expense, status: 'paid' })
    render(<ExpensePanel projects={[]} contracts={[]} />)
    await screen.findByText('Servidor')
    fireEvent.click(screen.getByRole('button', { name: 'Pagar despesa' }))
    const dialog = screen.getByRole('dialog', { name: 'Pagar despesa' })
    const form = dialog.querySelector('form') as HTMLFormElement
    const close = screen.getByRole('button', { name: 'Fechar' })
    act(() => {
      fireEvent.submit(form)
      fireEvent.click(close)
    })
    expect(screen.getByRole('dialog', { name: 'Pagar despesa' })).toBe(dialog)
    expect((screen.getByRole('button', { name: 'Fechar' }) as HTMLButtonElement).disabled).toBe(true)
    expect(mocks.payExpense).toHaveBeenCalledTimes(1)
    fireEvent.click(screen.getByRole('button', { name: 'Fechar' }))
    expect(screen.getByRole('dialog', { name: 'Pagar despesa' })).toBe(dialog)
    expect(mocks.payExpense).toHaveBeenCalledTimes(1)

    await act(async () => { request.resolve({ ...expense, status: 'paid' }); await request.promise })
    await waitFor(() => expect(screen.queryByRole('dialog', { name: 'Pagar despesa' })).toBeNull())
    expect(mocks.payExpense).toHaveBeenCalledTimes(1)
  })

  it('impede fechamento rápido do cancelamento pendente e preserva uma única requisição', async () => {
    const request = deferred<FinancialExpense>()
    mocks.cancelExpense.mockReturnValueOnce(request.promise).mockResolvedValueOnce({ ...expense, status: 'cancelled' })
    render(<ExpensePanel projects={[]} contracts={[]} />)
    await screen.findByText('Servidor')
    fireEvent.click(screen.getByRole('button', { name: 'Cancelar despesa' }))
    const dialog = screen.getByRole('dialog', { name: 'Cancelar despesa' })
    const confirm = screen.getByRole('button', { name: 'Confirmar cancelamento' })
    const back = screen.getByRole('button', { name: 'Voltar' })
    act(() => {
      fireEvent.click(confirm)
      fireEvent.click(back)
    })
    expect(screen.getByRole('dialog', { name: 'Cancelar despesa' })).toBe(dialog)
    expect((screen.getByRole('button', { name: 'Voltar' }) as HTMLButtonElement).disabled).toBe(true)
    expect(mocks.cancelExpense).toHaveBeenCalledTimes(1)
    fireEvent.click(screen.getByRole('button', { name: 'Voltar' }))
    expect(screen.getByRole('dialog', { name: 'Cancelar despesa' })).toBe(dialog)
    expect(mocks.cancelExpense).toHaveBeenCalledTimes(1)

    await act(async () => { request.resolve({ ...expense, status: 'cancelled' }); await request.promise })
    await waitFor(() => expect(screen.queryByRole('dialog', { name: 'Cancelar despesa' })).toBeNull())
    expect(mocks.cancelExpense).toHaveBeenCalledTimes(1)
  })

  it('impede pagamento duplicado síncrono e permite retry após falha', async () => {
    const request = deferred<FinancialExpense>()
    mocks.payExpense.mockReturnValueOnce(request.promise).mockResolvedValueOnce({ ...expense, status: 'paid' })
    render(<ExpensePanel projects={[]} contracts={[]} />)
    await screen.findByText('Servidor')
    fireEvent.click(screen.getByRole('button', { name: 'Pagar despesa' }))
    fireEvent.change(screen.getByLabelText('Data do pagamento'), { target: { value: '2026-11-25' } })
    const dialog = screen.getByRole('dialog', { name: 'Pagar despesa' })
    const form = dialog.querySelector('form') as HTMLFormElement
    fireEvent.submit(form)
    const submit = screen.getByRole('button', { name: 'Salvando...' }) as HTMLButtonElement
    expect(submit.disabled).toBe(true)
    fireEvent.submit(form)
    expect(mocks.payExpense).toHaveBeenCalledTimes(1)
    await act(async () => { request.reject(new Error('Falha no pagamento')); await request.promise.catch(() => undefined) })
    expect((await screen.findByRole('alert')).textContent).toBe('Falha no pagamento')
    expect((screen.getByRole('button', { name: 'Confirmar pagamento' }) as HTMLButtonElement).disabled).toBe(false)
    fireEvent.submit(form)
    await waitFor(() => expect(mocks.payExpense).toHaveBeenCalledTimes(2))
  })

  it('libera a guarda de pagamento após sucesso', async () => {
    const request = deferred<FinancialExpense>()
    mocks.payExpense.mockReturnValueOnce(request.promise).mockResolvedValueOnce({ ...expense, status: 'paid' })
    render(<ExpensePanel projects={[]} contracts={[]} />)
    await screen.findByText('Servidor')
    fireEvent.click(screen.getByRole('button', { name: 'Pagar despesa' }))
    let dialog = screen.getByRole('dialog', { name: 'Pagar despesa' })
    fireEvent.submit(dialog.querySelector('form') as HTMLFormElement)
    await act(async () => { request.resolve({ ...expense, status: 'paid' }); await request.promise })
    await waitFor(() => expect(screen.queryByRole('dialog', { name: 'Pagar despesa' })).toBeNull())
    await waitFor(() => expect(mocks.listExpenses).toHaveBeenCalledTimes(2))
    fireEvent.click(screen.getByRole('button', { name: 'Pagar despesa' }))
    dialog = screen.getByRole('dialog', { name: 'Pagar despesa' })
    fireEvent.submit(dialog.querySelector('form') as HTMLFormElement)
    await waitFor(() => expect(mocks.payExpense).toHaveBeenCalledTimes(2))
  })

  it('impede cancelamento duplicado síncrono e permite retry após falha', async () => {
    const request = deferred<FinancialExpense>()
    mocks.cancelExpense.mockReturnValueOnce(request.promise).mockResolvedValueOnce({ ...expense, status: 'cancelled' })
    render(<ExpensePanel projects={[]} contracts={[]} />)
    await screen.findByText('Servidor')
    fireEvent.click(screen.getByRole('button', { name: 'Cancelar despesa' }))
    const confirm = screen.getByRole('button', { name: 'Confirmar cancelamento' }) as HTMLButtonElement
    act(() => { fireEvent.click(confirm); fireEvent.click(confirm) })
    expect(mocks.cancelExpense).toHaveBeenCalledTimes(1)
    expect((screen.getByRole('button', { name: 'Cancelando...' }) as HTMLButtonElement).disabled).toBe(true)
    await act(async () => { request.reject(new Error('Falha no cancelamento')); await request.promise.catch(() => undefined) })
    expect((await screen.findByRole('alert')).textContent).toBe('Falha no cancelamento')
    expect((screen.getByRole('button', { name: 'Confirmar cancelamento' }) as HTMLButtonElement).disabled).toBe(false)
    fireEvent.click(screen.getByRole('button', { name: 'Confirmar cancelamento' }))
    await waitFor(() => expect(mocks.cancelExpense).toHaveBeenCalledTimes(2))
  })

  it('libera a guarda de cancelamento após sucesso', async () => {
    const request = deferred<FinancialExpense>()
    mocks.cancelExpense.mockReturnValueOnce(request.promise).mockResolvedValueOnce({ ...expense, status: 'cancelled' })
    render(<ExpensePanel projects={[]} contracts={[]} />)
    await screen.findByText('Servidor')
    fireEvent.click(screen.getByRole('button', { name: 'Cancelar despesa' }))
    fireEvent.click(screen.getByRole('button', { name: 'Confirmar cancelamento' }))
    await act(async () => { request.resolve({ ...expense, status: 'cancelled' }); await request.promise })
    await waitFor(() => expect(screen.queryByRole('dialog', { name: 'Cancelar despesa' })).toBeNull())
    await waitFor(() => expect(mocks.listExpenses).toHaveBeenCalledTimes(2))
    fireEvent.click(screen.getByRole('button', { name: 'Cancelar despesa' }))
    fireEvent.click(screen.getByRole('button', { name: 'Confirmar cancelamento' }))
    await waitFor(() => expect(mocks.cancelExpense).toHaveBeenCalledTimes(2))
  })

  it('pareia despesa e autor no painel', async () => {
    mocks.listExpenses.mockResolvedValue([
      { ...expense, owner_id: FIRST_MEMBER_ID },
      {
        ...expense, id: 'expense-2', description: 'Luz', category_id: null,
        expense_date: '2026-11-02', owner_id: SECOND_MEMBER_ID,
      },
    ])
    const { container } = render(<ExpensePanel projects={[]} contracts={[]} members={memberFixtures} />)
    await screen.findByText('Servidor')

    const pares = Array.from(container.querySelectorAll('article')).map((cartao) => ({
      despesa: cartao.querySelector('h3')?.textContent?.trim(),
      linha: cartao.querySelector('p')?.textContent,
    }))
    expect(pares).toEqual([
      { despesa: 'Servidor', linha: 'Hospedagem · 2026-11-01 · por Bernardo' },
      { despesa: 'Luz', linha: 'Sem categoria · 2026-11-02 · por irmao@ber.dev' },
    ])
  })

  it('omite o autor no painel quando a conta não tem equipe', async () => {
    const { container } = render(<ExpensePanel projects={[]} contracts={[]} members={[]} />)
    await screen.findByText('Servidor')

    expect(container.querySelector('article p')?.textContent).toBe('Hospedagem · 2026-11-01')
  })

  it('mantém a linha da despesa intacta sem o prop members', async () => {
    const { container } = render(<ExpensePanel projects={[]} contracts={[]} />)
    await screen.findByText('Servidor')

    expect(container.querySelector('article p')?.textContent).toBe('Hospedagem · 2026-11-01')
  })
})
