import { useCallback, useEffect, useRef, useState } from 'react'
import { requireSupabase, throwDbError } from '../../lib/db'
import { formatMoney } from '../../lib/money'
import { getSaoPauloToday } from '../../lib/finance'
import { teamMemberName } from '../../lib/teams'
import { listContracts } from '../../services/contractService'
import {
  cancelExpense, listCategories, listExpenses, listExpensesForClient, payExpense,
} from '../../services/expenseService'
import type { ExpenseFilters } from '../../services/expenseService'
import type { ContractListItem } from '../../types/finance'
import type { ExpenseCategory, ExpenseStatus, FinancialExpense } from '../../types/finance'
import type { TeamMember } from '../../types/team'
import { CategoryManager } from './CategoryManager'
import { ExpenseForm } from './ExpenseForm'
import type { ExpenseContractOption, ExpenseProjectOption } from './ExpenseForm'

export interface ExpensePanelProps {
  clientId?: string
  projects?: ExpenseProjectOption[]
  contracts?: ExpenseContractOption[]
  showForm?: boolean
  onChanged?: () => void | Promise<void>
  members?: TeamMember[]
}
const fieldClass = 'w-full rounded-lg border border-line bg-elevated px-3 py-2 text-sm text-ink'
const saoPauloDateTimeFormatter = new Intl.DateTimeFormat('en-CA', {
  timeZone: 'America/Sao_Paulo',
  year: 'numeric', month: '2-digit', day: '2-digit',
  hour: '2-digit', minute: '2-digit', second: '2-digit', hourCycle: 'h23',
})

function saoPauloDateToIso(value: string): string {
  const match = /^(\d{4})-(\d{2})-(\d{2})$/.exec(value)
  if (!match) throw new Error('Informe uma data válida.')
  const year = Number(match[1])
  const month = Number(match[2])
  const day = Number(match[3])
  const midnightUtc = Date.UTC(year, month - 1, day)
  const date = new Date(midnightUtc)
  if (date.getUTCFullYear() !== year || date.getUTCMonth() !== month - 1 || date.getUTCDate() !== day) {
    throw new Error('Informe uma data válida.')
  }

  const readLocalParts = (instant: Date) => Object.fromEntries(
    saoPauloDateTimeFormatter.formatToParts(instant).map((part) => [part.type, part.value]),
  )
  const localPartsAsUtc = (parts: Record<string, string>) => Date.UTC(
    Number(parts.year), Number(parts.month) - 1, Number(parts.day),
    Number(parts.hour), Number(parts.minute), Number(parts.second),
  )

  const probe = new Date(Date.UTC(year, month - 1, day, 12))
  const offset = localPartsAsUtc(readLocalParts(probe)) - probe.getTime()
  const result = new Date(midnightUtc - offset)
  const resultParts = readLocalParts(result)
  if (
    Number(resultParts.year) !== year
    || Number(resultParts.month) !== month
    || Number(resultParts.day) !== day
    || Number(resultParts.hour) !== 0
    || Number(resultParts.minute) !== 0
    || Number(resultParts.second) !== 0
  ) {
    throw new Error('Não existe meia-noite em São Paulo nesta data.')
  }
  return result.toISOString()
}

export function ExpensePanel({ clientId, projects, contracts, showForm = true, onChanged, members }: ExpensePanelProps) {
  const [expenses, setExpenses] = useState<FinancialExpense[]>([])
  const [allCategories, setAllCategories] = useState<ExpenseCategory[]>([])
  const [projectOptions, setProjectOptions] = useState<ExpenseProjectOption[]>(projects ?? [])
  const [contractOptions, setContractOptions] = useState<ExpenseContractOption[]>(contracts ?? [])
  const [status, setStatus] = useState<ExpenseStatus | 'overdue' | ''>('')
  const [formOpen, setFormOpen] = useState(false)
  const [editing, setEditing] = useState<FinancialExpense | undefined>()
  const [paying, setPaying] = useState<FinancialExpense | null>(null)
  const [cancelling, setCancelling] = useState<FinancialExpense | null>(null)
  const [categoriesOpen, setCategoriesOpen] = useState(false)
  const [loading, setLoading] = useState(true)
  const [error, setError] = useState('')
  const requestVersion = useRef(0)
  const activeRef = useRef(true)
  const today = getSaoPauloToday()

  const load = useCallback(async () => {
    const version = ++requestVersion.current
    setLoading(true); setError('')
    try {
      const filters: ExpenseFilters = status === 'overdue'
        ? { status: 'pending' }
        : status ? { status } : {}
      const [nextExpenses, nextCategories] = await Promise.all([
        clientId ? listExpensesForClient(clientId, filters) : listExpenses(filters),
        listCategories(true),
      ])
      let nextProjectOptions = projects ?? []
      let nextContractOptions = contracts ?? []
      if (projects === undefined) {
        let projectQuery = requireSupabase().from('projects').select('id,name,client_id').neq('status', 'cancelled').order('name')
        if (clientId) projectQuery = projectQuery.eq('client_id', clientId)
        const { data, error: cause } = await projectQuery
        throwDbError(cause)
        if (!Array.isArray(data)) throw new Error('Não foi possível carregar os projetos.')
        nextProjectOptions = data as ExpenseProjectOption[]
      }
      if (contracts === undefined) {
        const nextContracts = await listContracts(clientId ? { clientId, status: 'active' } : { status: 'active' })
        nextContractOptions = nextContracts.map((contract: ContractListItem) => ({ id: contract.id, service: contract.service, client_id: contract.client_id }))
      }
      if (!activeRef.current || version !== requestVersion.current) return
      setProjectOptions(nextProjectOptions)
      setContractOptions(nextContractOptions)
      setExpenses(status === 'overdue' ? nextExpenses.filter((expense) => expense.status === 'pending' && expense.due_date !== null && expense.due_date < today) : nextExpenses)
      setAllCategories(nextCategories)
    } catch (cause) {
      if (!activeRef.current || version !== requestVersion.current) return
      setError(cause instanceof Error ? cause.message : 'Não foi possível carregar as despesas.')
    } finally {
      if (activeRef.current && version === requestVersion.current) setLoading(false)
    }
  }, [clientId, projects, contracts, status, today])

  useEffect(() => {
    activeRef.current = true
    void load()
    return () => {
      activeRef.current = false
      requestVersion.current += 1
    }
  }, [load])

  async function changed() {
    await load()
    await onChanged?.()
  }

  return <section className="space-y-4" aria-busy={loading}>
    <div className="flex flex-wrap items-center justify-between gap-3">
      <h2 className="text-lg font-semibold text-ink">Despesas</h2>
      <div className="flex gap-2">
        <label className="sr-only" htmlFor="expense-status">Status das despesas</label><select id="expense-status" className="rounded-lg border border-line bg-elevated px-3 py-2 text-sm" value={status} onChange={(event) => setStatus(event.target.value as ExpenseStatus | 'overdue' | '')}>
          <option value="">Todas</option><option value="pending">Pendentes</option><option value="paid">Pagas</option><option value="cancelled">Canceladas</option><option value="overdue">Vencidas</option>
        </select>
        {showForm && <button type="button" className="rounded-lg bg-primary px-4 py-2 text-sm font-semibold text-bg" onClick={() => { setEditing(undefined); setFormOpen(true) }}>Nova despesa</button>}
        <button type="button" className="rounded-lg border border-line px-3 py-2 text-sm" onClick={() => setCategoriesOpen((value) => !value)}>Categorias</button>
      </div>
    </div>
    {error && <div role="alert" className="rounded-lg border border-danger/40 p-4 text-sm text-danger">{error}<button type="button" className="ml-3 underline" onClick={() => void load()}>Tentar novamente</button></div>}
    {loading && !expenses.length && <p className="text-sm text-muted">Carregando despesas...</p>}
    {loading && expenses.length > 0 && <p role="status" className="text-sm text-muted">Atualizando despesas...</p>}
    {!loading && !error && !expenses.length && <p className="rounded-lg border border-line p-6 text-sm text-muted">Nenhuma despesa cadastrada.</p>}
    {expenses.length > 0 && <div className="space-y-3">
      {expenses.map((expense) => {
        const category = allCategories.find((item) => item.id === expense.category_id)
        const overdue = expense.status === 'pending' && expense.due_date !== null && expense.due_date < today
        return <article key={expense.id} className="rounded-xl border border-line bg-surface p-4">
          <div className="flex flex-wrap justify-between gap-3"><div><h3 className="font-semibold text-ink">{expense.description}</h3><p className="text-sm text-muted">{category?.name ?? 'Sem categoria'} · {expense.expense_date}{members?.length ? <span className="text-xs"> · por {teamMemberName(members, expense.owner_id)}</span> : null}</p></div>
            <div className="text-right"><p className="font-semibold text-ink">{formatMoney(expense.amount_cents)}</p><p className={`text-xs ${overdue ? 'text-danger' : 'text-muted'}`}>{overdue ? 'Vencida' : expense.status === 'paid' ? 'Paga' : expense.status === 'cancelled' ? 'Cancelada' : 'Pendente'}</p></div></div>
          {expense.notes && <p className="mt-2 whitespace-pre-wrap text-sm text-muted">{expense.notes}</p>}
          {expense.status !== 'pending' ? <div className="mt-3"><button type="button" aria-label="Editar notas" className="text-sm text-muted underline" onClick={() => { setEditing(expense); setFormOpen(true) }}>Editar notas</button></div>
            : <div className="mt-3 flex flex-wrap gap-2"><button type="button" aria-label="Editar despesa" className="rounded-lg border border-line px-3 py-2 text-sm" onClick={() => { setEditing(expense); setFormOpen(true) }}>Editar</button>
              <button type="button" aria-label="Pagar despesa" className="rounded-lg border border-line px-3 py-2 text-sm" onClick={() => setPaying(expense)}>Pagar</button>
              <button type="button" aria-label="Cancelar despesa" className="rounded-lg border border-danger/40 px-3 py-2 text-sm text-danger" onClick={() => setCancelling(expense)}>Cancelar</button></div>}
        </article>
      })}
    </div>}
    <ExpenseForm open={formOpen} expense={editing} categories={allCategories.filter((category) => !category.archived_at)} projects={projectOptions} contracts={contractOptions}
      onClose={() => { setFormOpen(false); setEditing(undefined) }} onSaved={() => void changed()} />
    {paying && <PayExpenseDialog expense={paying} onClose={() => setPaying(null)} onSaved={() => void changed()} />}
    {cancelling && <CancelExpenseDialog expense={cancelling} onClose={() => setCancelling(null)} onSaved={() => void changed()} />}
    {categoriesOpen && <CategoryManager onChanged={() => void load()} />}
  </section>
}

function PayExpenseDialog({ expense, onClose, onSaved }: { expense: FinancialExpense; onClose: () => void; onSaved: () => void }) {
  const [paidAt, setPaidAt] = useState(getSaoPauloToday())
  const [method, setMethod] = useState('pix')
  const [saving, setSaving] = useState(false)
  const savingRef = useRef(false)
  const [error, setError] = useState('')
  function dismiss() {
    if (savingRef.current) return
    onClose()
  }
  async function pay() {
    if (savingRef.current) return
    if (!paidAt) { setError('Informe a data do pagamento.'); return }
    savingRef.current = true
    setSaving(true); setError('')
    try { await payExpense(expense.id, saoPauloDateToIso(paidAt), method); onSaved(); onClose() }
    catch (cause) { setError(cause instanceof Error ? cause.message : 'Não foi possível pagar a despesa.') }
    finally { savingRef.current = false; setSaving(false) }
  }
  return <div role="dialog" aria-modal="true" aria-label="Pagar despesa"
    aria-describedby={error ? 'pay-expense-description pay-expense-error' : 'pay-expense-description'}
    className="fixed inset-0 z-50 flex items-center justify-center bg-bg/70 p-4"><form className="w-full max-w-md rounded-xl border border-line bg-surface p-6" onSubmit={(event) => { event.preventDefault(); void pay() }}>
    <h2 className="text-lg font-semibold">Pagar despesa</h2><p id="pay-expense-description" className="mt-2 text-sm text-muted">{expense.description} · {formatMoney(expense.amount_cents)}</p>
    <label className="mt-4 block text-sm">Data do pagamento<input type="date" className={fieldClass} value={paidAt} onChange={(event) => setPaidAt(event.target.value)} /></label>
    <label className="mt-3 block text-sm">Forma de pagamento<select className={fieldClass} value={method} onChange={(event) => setMethod(event.target.value)}><option value="pix">Pix</option><option value="cartao">Cartão</option><option value="transferencia">Transferência</option><option value="dinheiro">Dinheiro</option></select></label>
    {error && <p id="pay-expense-error" role="alert" className="mt-3 text-sm text-danger">{error}</p>}
    <div className="mt-6 flex justify-end gap-2"><button type="button" className="rounded-lg border border-line px-4 py-2 text-sm" disabled={saving} onClick={dismiss}>Fechar</button><button type="submit" className="rounded-lg bg-primary px-4 py-2 text-sm font-semibold text-bg" disabled={saving}>{saving ? 'Salvando...' : 'Confirmar pagamento'}</button></div>
  </form></div>
}

function CancelExpenseDialog({ expense, onClose, onSaved }: { expense: FinancialExpense; onClose: () => void; onSaved: () => void }) {
  const [saving, setSaving] = useState(false)
  const savingRef = useRef(false)
  const [error, setError] = useState('')
  function dismiss() {
    if (savingRef.current) return
    onClose()
  }
  async function cancel() {
    if (savingRef.current) return
    savingRef.current = true
    setSaving(true); setError('')
    try { await cancelExpense(expense.id); onSaved(); onClose() }
    catch (cause) { setError(cause instanceof Error ? cause.message : 'Não foi possível cancelar a despesa.') }
    finally { savingRef.current = false; setSaving(false) }
  }
  return <div role="dialog" aria-modal="true" aria-label="Cancelar despesa"
    aria-describedby={error ? 'cancel-expense-description cancel-expense-error' : 'cancel-expense-description'}
    className="fixed inset-0 z-50 flex items-center justify-center bg-bg/70 p-4"><div className="w-full max-w-md rounded-xl border border-line bg-surface p-6">
    <h2 className="text-lg font-semibold">Cancelar despesa</h2><p id="cancel-expense-description" className="mt-2 text-sm text-muted">A despesa pendente será cancelada e não entrará no caixa. O registro será preservado.</p>
    {error && <p id="cancel-expense-error" role="alert" className="mt-3 text-sm text-danger">{error}</p>}
    <div className="mt-6 flex justify-end gap-2"><button type="button" className="rounded-lg border border-line px-4 py-2 text-sm" disabled={saving} onClick={dismiss}>Voltar</button><button type="button" className="rounded-lg bg-danger px-4 py-2 text-sm font-semibold text-bg" disabled={saving} onClick={() => void cancel()}>{saving ? 'Cancelando...' : 'Confirmar cancelamento'}</button></div>
  </div></div>
}
