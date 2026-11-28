import { useEffect, useRef, useState } from 'react'
import { formatMoney, parseMoneyInput, toMoneyDecimal } from '../../lib/money'
import { getSaoPauloToday } from '../../lib/finance'
import { createExpense, updateExpense, updateExpenseNotes } from '../../services/expenseService'
import type { ExpenseCategory, ExpenseWrite, FinancialExpense } from '../../types/finance'

export interface ExpenseProjectOption { id: string; name: string; client_id: string }
export interface ExpenseContractOption { id: string; service: string; client_id: string }
export interface ExpenseFormProps {
  open: boolean
  expense?: FinancialExpense
  categories: ExpenseCategory[]
  projects: ExpenseProjectOption[]
  contracts: ExpenseContractOption[]
  onClose: () => void
  onSaved: () => void | Promise<void>
}

const fieldClass = 'w-full rounded-lg border border-line bg-elevated px-3 py-2 text-sm text-ink'

export function ExpenseForm({ open, expense, categories, projects, contracts, onClose, onSaved }: ExpenseFormProps) {
  const [description, setDescription] = useState('')
  const [categoryId, setCategoryId] = useState('')
  const [amount, setAmount] = useState('')
  const [expenseDate, setExpenseDate] = useState(getSaoPauloToday())
  const [dueDate, setDueDate] = useState('')
  const [projectId, setProjectId] = useState('')
  const [contractId, setContractId] = useState('')
  const [notes, setNotes] = useState('')
  const [error, setError] = useState('')
  const [saving, setSaving] = useState(false)
  const savingRef = useRef(false)
  const sessionRef = useRef(0)
  const notesOnly = Boolean(expense && expense.status !== 'pending')

  useEffect(() => {
    const session = ++sessionRef.current
    savingRef.current = false
    if (open) {
      setSaving(false)
      setDescription(expense?.description ?? '')
      setCategoryId(expense?.category_id ?? '')
      setAmount(expense ? toMoneyDecimal(expense.amount_cents).replace('.', ',') : '')
      setExpenseDate(expense?.expense_date ?? getSaoPauloToday())
      setDueDate(expense?.due_date ?? '')
      setProjectId(expense?.project_id ?? '')
      setContractId(expense?.contract_id ?? '')
      setNotes(expense?.notes ?? '')
      setError('')
    }
    return () => {
      if (sessionRef.current === session) sessionRef.current += 1
    }
  }, [open, expense])

  function changeProject(next: string) {
    setProjectId(next)
    const project = projects.find((item) => item.id === next)
    const contract = contracts.find((item) => item.id === contractId)
    if (project && contract && project.client_id !== contract.client_id) setContractId('')
  }

  function changeContract(next: string) {
    setContractId(next)
    const contract = contracts.find((item) => item.id === next)
    const project = projects.find((item) => item.id === projectId)
    if (contract && project && contract.client_id !== project.client_id) setProjectId('')
  }

  async function save() {
    if (savingRef.current) return
    const session = sessionRef.current
    if (notesOnly && expense) {
      savingRef.current = true
      setSaving(true); setError('')
      try {
        await updateExpenseNotes(expense.id, { notes })
        if (sessionRef.current !== session) return
        await onSaved()
        if (sessionRef.current !== session) return
        onClose()
      } catch (cause) {
        if (sessionRef.current === session) setError(cause instanceof Error ? cause.message : 'Não foi possível salvar as notas.')
      } finally {
        if (sessionRef.current === session) { savingRef.current = false; setSaving(false) }
      }
      return
    }
    const cents = parseMoneyInput(amount)
    const project = projects.find((item) => item.id === projectId)
    const contract = contracts.find((item) => item.id === contractId)
    if (!description.trim() || cents === null || !expenseDate) { setError('Informe descrição, valor e data da despesa.'); return }
    if (project && contract && project.client_id !== contract.client_id) { setError('Projeto e contrato devem pertencer ao mesmo cliente.'); return }
    if (dueDate && dueDate < expenseDate) { setError('O vencimento não pode anteceder a data da despesa.'); return }
    const input: ExpenseWrite = {
      description, categoryId: categoryId || null, amountCents: cents, expenseDate,
      dueDate: dueDate || null, projectId: projectId || null, contractId: contractId || null, notes,
    }
    savingRef.current = true
    setSaving(true); setError('')
    try {
      if (expense) await updateExpense(expense.id, input)
      else await createExpense(input)
      if (sessionRef.current !== session) return
      await onSaved()
      if (sessionRef.current !== session) return
      onClose()
    } catch (cause) {
      if (sessionRef.current === session) setError(cause instanceof Error ? cause.message : 'Não foi possível salvar a despesa.')
    } finally {
      if (sessionRef.current === session) { savingRef.current = false; setSaving(false) }
    }
  }

  if (!open) return null
  return <div className="fixed inset-0 z-50 flex items-center justify-center bg-bg/70 p-4">
    <form role="dialog" aria-modal="true" aria-label={expense ? 'Editar despesa' : 'Nova despesa'}
      aria-describedby={notesOnly && expense ? (error ? 'expense-form-description expense-form-error' : 'expense-form-description') : (error ? 'expense-form-error' : undefined)}
      className="max-h-[90vh] w-full max-w-xl overflow-y-auto rounded-xl border border-line bg-surface p-6"
      onSubmit={(event) => { event.preventDefault(); void save() }}>
      <h2 className="text-lg font-semibold">{notesOnly ? 'Notas complementares' : expense ? 'Editar despesa' : 'Nova despesa'}</h2>
      {notesOnly && expense && <p id="expense-form-description" className="mt-2 text-sm text-muted">{expense.description} · {formatMoney(expense.amount_cents)}. Valor, data e status estão imutáveis.</p>}
      {!notesOnly && <div className="mt-4 grid gap-3 md:grid-cols-2">
        <label className="text-sm text-muted">Descrição *<input className={fieldClass} value={description} onChange={(event) => setDescription(event.target.value)} /></label>
        <label className="text-sm text-muted">Categoria<select className={fieldClass} value={categoryId} onChange={(event) => setCategoryId(event.target.value)}><option value="">Sem categoria</option>{categories.map((category) => <option key={category.id} value={category.id}>{category.name}</option>)}</select></label>
        <label className="text-sm text-muted">Valor (R$) *<input className={fieldClass} inputMode="decimal" value={amount} onChange={(event) => setAmount(event.target.value)} /></label>
        <label className="text-sm text-muted">Data da despesa *<input type="date" className={fieldClass} value={expenseDate} onChange={(event) => setExpenseDate(event.target.value)} /></label>
        <label className="text-sm text-muted">Vencimento<input type="date" className={fieldClass} value={dueDate} onChange={(event) => setDueDate(event.target.value)} /></label>
        <label className="text-sm text-muted">Projeto<select className={fieldClass} value={projectId} onChange={(event) => changeProject(event.target.value)}><option value="">Sem projeto</option>{projects.map((project) => <option key={project.id} value={project.id}>{project.name}</option>)}</select></label>
        <label className="text-sm text-muted">Contrato<select className={fieldClass} value={contractId} onChange={(event) => changeContract(event.target.value)}><option value="">Sem contrato</option>{contracts.map((contract) => <option key={contract.id} value={contract.id}>{contract.service}</option>)}</select></label>
        <label className="text-sm text-muted md:col-span-2">Notas<textarea className={fieldClass} value={notes} onChange={(event) => setNotes(event.target.value)} /></label>
      </div>}
      {notesOnly && <label className="mt-4 block text-sm text-muted">Notas complementares<textarea className={fieldClass} value={notes} onChange={(event) => setNotes(event.target.value)} /></label>}
      {error && <p id="expense-form-error" role="alert" className="mt-3 text-sm text-danger">{error}</p>}
      <div className="mt-6 flex justify-end gap-2"><button type="button" className="rounded-lg border border-line px-4 py-2 text-sm" onClick={onClose}>Fechar</button>
        <button type="submit" className="rounded-lg bg-primary px-4 py-2 text-sm font-semibold text-bg" disabled={saving}>{saving ? 'Salvando...' : notesOnly ? 'Salvar notas' : 'Salvar despesa'}</button></div>
    </form>
  </div>
}
