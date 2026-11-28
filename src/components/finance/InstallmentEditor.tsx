import { useEffect, useState } from 'react'
import { replaceInstallments } from '../../services/contractService'
import { parseMoneyInput, toMoneyDecimal } from '../../lib/money'
import { getSaoPauloToday } from '../../lib/finance'
import type { ContractListItem, InstallmentFinancial } from '../../types/finance'

export interface InstallmentEditorProps {
  open: boolean
  contract: ContractListItem
  installments: InstallmentFinancial[]
  onClose: () => void
  onSaved: () => void
}

interface Row { amount: string; dueDate: string; notes: string }
const fieldClass = 'w-full rounded-lg border border-line bg-elevated px-3 py-2 text-sm text-ink'

export function InstallmentEditor({ open, contract, installments, onClose, onSaved }: InstallmentEditorProps) {
  const [rows, setRows] = useState<Row[]>([])
  const [error, setError] = useState('')
  const [saving, setSaving] = useState(false)

  useEffect(() => {
    if (!open) return
    setRows(installments.length ? installments.map((installment) => ({
      amount: toMoneyDecimal(installment.amount_cents).replace('.', ','),
      dueDate: installment.due_date, notes: installment.notes ?? '',
    })) : [{ amount: toMoneyDecimal(contract.total_value_cents).replace('.', ','), dueDate: contract.due_date ?? getSaoPauloToday(), notes: '' }])
    setError('')
  }, [open, contract.id, contract.due_date, contract.total_value_cents, installments])

  function update(index: number, patch: Partial<Row>) {
    setRows((current) => current.map((row, position) => position === index ? { ...row, ...patch } : row))
  }

  async function save() {
    if (saving) return
    const parsed = rows.map((row) => ({ ...row, cents: parseMoneyInput(row.amount) }))
    if (parsed.some((row) => row.cents === null || row.cents <= 0 || !row.dueDate)) {
      setError('Informe valor positivo e vencimento em cada parcela.')
      return
    }
    if (parsed.length > 0 && parsed.reduce((total, row) => total + (row.cents ?? 0), 0) !== contract.total_value_cents) {
      setError('A soma das parcelas deve ser igual ao valor do contrato.')
      return
    }
    setSaving(true)
    setError('')
    try {
      await replaceInstallments(contract.id, parsed.map((row) => ({ amountCents: row.cents ?? 0, dueDate: row.dueDate, notes: row.notes })))
      onSaved()
      onClose()
    } catch (cause) {
      setError(cause instanceof Error ? cause.message : 'Não foi possível salvar as parcelas.')
    } finally {
      setSaving(false)
    }
  }

  if (!open) return null
  return (
    <div className="fixed inset-0 z-50 flex items-center justify-center bg-bg/70 p-4">
      <form role="dialog" aria-modal="true" aria-label="Editar parcelas"
        aria-describedby={error ? 'installment-editor-description installment-editor-error' : 'installment-editor-description'}
        className="max-h-[90vh] w-full max-w-2xl overflow-y-auto rounded-xl border border-line bg-surface p-6"
        onSubmit={(event) => { event.preventDefault(); void save() }}>
        <h2 className="text-lg font-semibold text-ink">Parcelas de {contract.service}</h2>
        <p id="installment-editor-description" className="mt-1 text-sm text-muted">Total: R$ {(contract.total_value_cents / 100).toFixed(2).replace('.', ',')}</p>
        <div className="mt-4 space-y-3">
          {rows.map((row, index) => <div key={index} className="grid gap-2 rounded-lg border border-line p-3 md:grid-cols-[1fr_1fr_2fr_auto]">
            <label className="text-xs text-muted">Valor da parcela {index + 1} (R$) *
              <input className={fieldClass} inputMode="decimal" value={row.amount} onChange={(event) => update(index, { amount: event.target.value })} />
            </label>
            <label className="text-xs text-muted">Vencimento *
              <input type="date" className={fieldClass} value={row.dueDate} onChange={(event) => update(index, { dueDate: event.target.value })} />
            </label>
            <label className="text-xs text-muted">Notas
              <input className={fieldClass} value={row.notes} onChange={(event) => update(index, { notes: event.target.value })} />
            </label>
            <button type="button" className="self-end rounded-lg border border-danger/40 px-3 py-2 text-sm text-danger"
              onClick={() => setRows((current) => current.filter((_, position) => position !== index))}>Remover</button>
          </div>)}
        </div>
        <button type="button" className="mt-3 rounded-lg border border-line px-3 py-2 text-sm text-ink"
          onClick={() => setRows((current) => [...current, { amount: '', dueDate: contract.due_date ?? getSaoPauloToday(), notes: '' }])}>Adicionar parcela</button>
        {error && <p id="installment-editor-error" role="alert" className="mt-4 text-sm text-danger">{error}</p>}
        <div className="mt-6 flex justify-end gap-2">
          <button type="button" className="rounded-lg border border-line px-4 py-2 text-sm" onClick={onClose}>Fechar</button>
          <button type="submit" className="rounded-lg bg-primary px-4 py-2 text-sm font-semibold text-bg" disabled={saving}>{saving ? 'Salvando...' : 'Salvar parcelas'}</button>
        </div>
      </form>
    </div>
  )
}
