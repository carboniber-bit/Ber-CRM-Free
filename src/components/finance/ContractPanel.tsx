import { useCallback, useEffect, useRef, useState } from 'react'
import { requireSupabase, throwDbError } from '../../lib/db'
import { formatMoney, parseMoneyInput, toMoneyDecimal } from '../../lib/money'
import { getSaoPauloToday } from '../../lib/finance'
import {
  adjustContract, cancelContract, createContract, getContractFinancials, listContracts,
} from '../../services/contractService'
import type { ContractFinancials, ContractListItem, CreateContractInput, PaymentInput } from '../../types/finance'
import { InstallmentEditor } from './InstallmentEditor'
import { PaymentDialog } from './PaymentDialog'

export interface ContractPanelProps {
  clientId?: string
  clientName?: string
  contracts?: ContractListItem[]
  onChanged?: () => void | Promise<void>
}

const fieldClass = 'w-full rounded-lg border border-line bg-elevated px-3 py-2 text-sm text-ink'

function formatMoneyText(value: number): string {
  return formatMoney(value).replace(/\u00a0/g, ' ')
}

export function ContractPanel({ clientId, clientName, contracts, onChanged }: ContractPanelProps) {
  const [items, setItems] = useState<ContractListItem[]>(contracts ?? [])
  const [financials, setFinancials] = useState<Record<string, ContractFinancials>>({})
  const [loading, setLoading] = useState(true)
  const [error, setError] = useState('')
  const [newOpen, setNewOpen] = useState(false)
  const [editorId, setEditorId] = useState<string | null>(null)
  const [adjusting, setAdjusting] = useState<ContractFinancials | null>(null)
  const [cancelling, setCancelling] = useState<ContractFinancials | null>(null)
  const [payment, setPayment] = useState<{ financials: ContractFinancials; type: PaymentInput['type'] } | null>(null)
  const requestVersion = useRef(0)
  const activeRef = useRef(true)

  const load = useCallback(async () => {
    const version = ++requestVersion.current
    setEditorId(null)
    setAdjusting(null)
    setCancelling(null)
    setPayment(null)
    setLoading(true)
    setError('')
    try {
      const next = contracts ?? await listContracts(clientId ? { clientId } : {})
      const entries = await Promise.all(next.map(async (contract) => [contract.id, await getContractFinancials(contract.id)] as const))
      if (!activeRef.current || version !== requestVersion.current) return
      setItems(next)
      setFinancials(Object.fromEntries(entries.filter((entry): entry is readonly [string, ContractFinancials] => entry[1] !== null)))
    } catch (cause) {
      if (!activeRef.current || version !== requestVersion.current) return
      setError(cause instanceof Error ? cause.message : 'Não foi possível carregar os contratos.')
    } finally {
      if (activeRef.current && version === requestVersion.current) setLoading(false)
    }
  }, [clientId, contracts])

  useEffect(() => {
    activeRef.current = true
    void load()
    return () => {
      activeRef.current = false
      requestVersion.current += 1
    }
  }, [load])

  async function refresh() {
    await load()
    await onChanged?.()
  }

  if (loading && !items.length) return <p className="py-6 text-sm text-muted">Carregando contratos...</p>
  return (
    <section className="space-y-4" aria-busy={loading}>
      <div className="flex items-center justify-between gap-3">
        <h2 className="text-lg font-semibold text-ink">Contratos</h2>
        <button type="button" className="rounded-lg bg-primary px-4 py-2 text-sm font-semibold text-bg" onClick={() => setNewOpen(true)}>Novo contrato</button>
      </div>
      {loading && items.length > 0 && <p role="status" className="text-sm text-muted">Atualizando contratos...</p>}
      {error && <div role="alert" className="rounded-lg border border-danger/40 p-4 text-sm text-danger">{error}<button type="button" className="ml-3 underline" onClick={() => void load()}>Tentar novamente</button></div>}
      {!loading && !error && !items.length && <p className="rounded-lg border border-line p-6 text-sm text-muted">Nenhum contrato cadastrado.</p>}
      {items.map((contract) => {
        const detail = financials[contract.id]
        return <article key={contract.id} className="rounded-xl border border-line bg-surface p-4">
          <div className="flex flex-wrap items-start justify-between gap-3">
            <div><h3 className="font-semibold text-ink">{contract.service}</h3><p className="text-sm text-muted">{contract.client_name} · <span>{contract.status === 'active' ? 'Ativo' : 'Cancelado'}</span></p></div>
            <span className="text-sm text-muted">Vencimento: {contract.due_date ?? 'Sem vencimento geral'}</span>
          </div>
          <dl className="mt-4 grid gap-3 sm:grid-cols-3">
            <div><dt className="text-xs text-muted">Contratado</dt><dd className="text-ink">{formatMoneyText(contract.total_value_cents)}</dd></div>
            <div><dt className="text-xs text-muted">Recebido líquido</dt><dd className="text-ink">{formatMoneyText(detail?.receivedCents ?? 0)}</dd></div>
            <div><dt className="text-xs text-muted">Pendente</dt><dd className="text-ink">{formatMoneyText(contract.status === 'cancelled' ? 0 : detail?.pendingCents ?? 0)}</dd></div>
          </dl>
          {detail && detail.installments.length > 0 && <div className="mt-4 space-y-2">
            {detail.installments.map((installment) => <div key={installment.id} className="flex flex-wrap justify-between gap-2 rounded-lg bg-elevated/60 px-3 py-2 text-sm">
              <span>Parcela {installment.position + 1} · {installment.due_date}</span>
              <span className="text-muted">{formatMoneyText(installment.remaining_cents)} · {installment.status === 'paid' ? 'Paga' : installment.status === 'overdue' ? 'Atrasada' : installment.status === 'partial' ? 'Parcial' : 'Pendente'}</span>
            </div>)}
          </div>}
          {detail && detail.payments.length > 0 && <div className="mt-4 space-y-2">
            <h4 className="text-sm font-semibold text-muted">Pagamentos</h4>
            {detail.payments.map((item) => <div key={item.id} className="flex justify-between gap-3 text-sm text-muted">
              <span>{new Date(item.received_at).toLocaleDateString('pt-BR', { timeZone: 'America/Sao_Paulo' })} · {item.type === 'receipt' ? 'Recebimento' : 'Estorno'}</span>
              <span>{item.type === 'receipt' ? '+' : '−'}{formatMoneyText(item.amount_cents)}</span>
            </div>)}
          </div>}
          {contract.status === 'active' && detail && <div className="mt-4 space-y-2">
            <div className="flex flex-wrap gap-2">
              {detail.payments.length === 0 && <button type="button" className="rounded-lg border border-line px-3 py-2 text-sm" disabled={loading} onClick={() => setEditorId(contract.id)}>Parcelas</button>}
              <button type="button" className="rounded-lg border border-line px-3 py-2 text-sm" disabled={loading} onClick={() => setAdjusting(detail)}>Ajustar total</button>
              <button type="button" className="rounded-lg border border-line px-3 py-2 text-sm" disabled={loading} onClick={() => setPayment({ financials: detail, type: 'receipt' })}>Receber</button>
              <button type="button" className="rounded-lg border border-line px-3 py-2 text-sm" disabled={loading} onClick={() => setPayment({ financials: detail, type: 'refund' })}>Estornar</button>
              <button type="button" className="rounded-lg border border-danger/40 px-3 py-2 text-sm text-danger" disabled={loading} onClick={() => setCancelling(detail)}>Cancelar contrato</button>
            </div>
            {detail.payments.length > 0 && <p className="text-sm text-muted">As parcelas não podem ser reescritas após o primeiro pagamento.</p>}
          </div>}
        </article>
      })}
      <NewContractDialog open={newOpen} clientId={clientId} clientName={clientName} onClose={() => setNewOpen(false)} onSaved={() => void refresh()} />
      {editorId && financials[editorId] && <InstallmentEditor open contract={financials[editorId].contract} installments={financials[editorId].installments}
        onClose={() => setEditorId(null)} onSaved={() => void refresh()} />}
      {adjusting && <AdjustContractDialog financials={adjusting} onClose={() => setAdjusting(null)} onSaved={() => void refresh()} />}
      {cancelling && <ConfirmContractCancel financials={cancelling} onClose={() => setCancelling(null)} onSaved={() => void refresh()} />}
      {payment && <PaymentDialog open financials={payment.financials} initialType={payment.type} onClose={() => setPayment(null)} onSaved={() => void refresh()} />}
    </section>
  )
}

function AdjustContractDialog({ financials, onClose, onSaved }: { financials: ContractFinancials; onClose: () => void; onSaved: () => void }) {
  const [total, setTotal] = useState(toMoneyDecimal(financials.contract.total_value_cents).replace('.', ','))
  const [error, setError] = useState('')
  const [saving, setSaving] = useState(false)
  async function save() {
    const cents = parseMoneyInput(total)
    if (cents === null) { setError('Informe um valor válido.'); return }
    setSaving(true)
    setError('')
    try { await adjustContract(financials.contract.id, cents); onSaved(); onClose() }
    catch (cause) { setError(cause instanceof Error ? cause.message : 'Não foi possível ajustar o contrato.') }
    finally { setSaving(false) }
  }
  return <div className="fixed inset-0 z-50 flex items-center justify-center bg-bg/70 p-4">
    <form role="dialog" aria-modal="true" aria-label="Ajustar total do contrato"
      aria-describedby={error ? 'adjust-contract-description adjust-contract-error' : 'adjust-contract-description'}
      className="w-full max-w-md rounded-xl border border-line bg-surface p-6"
      onSubmit={(event) => { event.preventDefault(); void save() }}>
      <h2 className="text-lg font-semibold">Ajustar total do contrato</h2>
      <label className="mt-4 block text-sm text-muted">Novo total (R$) *
        <input className={fieldClass} inputMode="decimal" value={total} onChange={(event) => setTotal(event.target.value)} />
      </label>
      <p id="adjust-contract-description" className="mt-2 text-xs text-muted">Recebido líquido atual: {formatMoneyText(financials.receivedCents)}</p>
      {error && <p id="adjust-contract-error" role="alert" className="mt-3 text-sm text-danger">{error}</p>}
      <div className="mt-6 flex justify-end gap-2"><button type="button" className="rounded-lg border border-line px-4 py-2 text-sm" onClick={onClose}>Fechar</button>
        <button type="submit" className="rounded-lg bg-primary px-4 py-2 text-sm font-semibold text-bg" disabled={saving}>{saving ? 'Salvando...' : 'Salvar ajuste'}</button></div>
    </form>
  </div>
}

function ConfirmContractCancel({ financials, onClose, onSaved }: { financials: ContractFinancials; onClose: () => void; onSaved: () => void }) {
  const [error, setError] = useState('')
  const [saving, setSaving] = useState(false)
  async function confirm() {
    setSaving(true)
    setError('')
    try { await cancelContract(financials.contract.id); onSaved(); onClose() }
    catch (cause) { setError(cause instanceof Error ? cause.message : 'Não foi possível cancelar o contrato.') }
    finally { setSaving(false) }
  }
  return <div role="dialog" aria-modal="true" aria-label="Cancelar contrato"
    aria-describedby={error ? 'cancel-contract-description cancel-contract-error' : 'cancel-contract-description'}
    className="fixed inset-0 z-50 flex items-center justify-center bg-bg/70 p-4">
    <div className="w-full max-w-md rounded-xl border border-line bg-surface p-6">
      <h2 className="text-lg font-semibold">Cancelar contrato</h2>
      <p id="cancel-contract-description" className="mt-2 text-sm text-muted">O contrato sai dos totais ativos. Recebimentos e estornos históricos permanecem.</p>
      {error && <p id="cancel-contract-error" role="alert" className="mt-3 text-sm text-danger">{error}</p>}
      <div className="mt-6 flex justify-end gap-2"><button type="button" className="rounded-lg border border-line px-4 py-2 text-sm" onClick={onClose}>Voltar</button>
        <button type="button" className="rounded-lg bg-danger px-4 py-2 text-sm font-semibold text-bg" disabled={saving} onClick={() => void confirm()}>{saving ? 'Cancelando...' : 'Confirmar cancelamento'}</button></div>
    </div>
  </div>
}

function NewContractDialog({ open, clientId, clientName, onClose, onSaved }: { open: boolean; clientId?: string; clientName?: string; onClose: () => void; onSaved: () => void }) {
  const [clients, setClients] = useState<Array<{ id: string; name: string }>>([])
  const [selectedClient, setSelectedClient] = useState(clientId ?? '')
  const [service, setService] = useState('')
  const [total, setTotal] = useState('')
  const [contractedAt, setContractedAt] = useState(getSaoPauloToday())
  const [dueDate, setDueDate] = useState('')
  const [paymentMethod, setPaymentMethod] = useState('pix')
  const [paymentTerms, setPaymentTerms] = useState('')
  const [notes, setNotes] = useState('')
  const [error, setError] = useState('')
  const [saving, setSaving] = useState(false)
  const [attempted, setAttempted] = useState(false)
  const creationKeyRef = useRef('')
  const attemptRef = useRef<CreateContractInput | null>(null)
  const savingRef = useRef(false)
  const openRef = useRef(false)

  useEffect(() => {
    if (!open) {
      openRef.current = false
      return
    }
    if (!openRef.current) {
      openRef.current = true
      creationKeyRef.current = crypto.randomUUID()
      attemptRef.current = null
      savingRef.current = false
      setSelectedClient(clientId ?? '')
      setService(''); setTotal(''); setContractedAt(getSaoPauloToday()); setDueDate('')
      setPaymentMethod('pix'); setPaymentTerms(''); setNotes(''); setError('')
      setAttempted(false); setSaving(false)
      setClients([])
    }
    if (clientId && clientName) { setClients([{ id: clientId, name: clientName }]); return }
    let active = true
    void (async () => {
      try {
        const { data, error: cause } = await requireSupabase().from('clients').select('id,name').eq('status', 'active').order('name')
        throwDbError(cause)
        if (!Array.isArray(data)) throw new Error('Não foi possível carregar os clientes.')
        if (!active) return
        setClients(data as Array<{ id: string; name: string }>)
      } catch (cause) {
        if (active) setError(cause instanceof Error ? cause.message : 'Não foi possível carregar os clientes.')
      }
    })()
    return () => { active = false }
  }, [open, clientId, clientName])

  async function save() {
    if (savingRef.current) return
    let input = attemptRef.current
    if (!input) {
      const cents = parseMoneyInput(total)
      if (!selectedClient || !service.trim() || cents === null || !contractedAt) { setError('Informe cliente, serviço, valor e data da contratação.'); return }
      if (dueDate && dueDate < contractedAt) { setError('O vencimento não pode anteceder a contratação.'); return }
      input = {
        creationKey: creationKeyRef.current, clientId: selectedClient, service, totalValueCents: cents,
        contractedAt, dueDate: dueDate || null, paymentMethod, paymentTerms, notes,
      }
      attemptRef.current = input
      setAttempted(true)
    }
    savingRef.current = true
    setSaving(true); setError('')
    try { await createContract(input); onSaved(); onClose() }
    catch (cause) { setError(cause instanceof Error ? cause.message : 'Não foi possível salvar o contrato.') }
    finally { savingRef.current = false; setSaving(false) }
  }

  if (!open) return null
  const disabled = saving || attempted
  return <div className="fixed inset-0 z-50 flex items-center justify-center bg-bg/70 p-4">
    <form role="dialog" aria-modal="true" aria-label="Novo contrato" aria-describedby={error ? 'new-contract-error' : undefined}
      className="max-h-[90vh] w-full max-w-xl overflow-y-auto rounded-xl border border-line bg-surface p-6"
      onSubmit={(event) => { event.preventDefault(); void save() }}>
      <h2 className="text-lg font-semibold">Novo contrato</h2>
      <div className="mt-4 grid gap-3 md:grid-cols-2">
        <label className="text-sm text-muted">Cliente *
          <select className={fieldClass} value={selectedClient} disabled={Boolean(clientId) || disabled} onChange={(event) => setSelectedClient(event.target.value)}>
            <option value="">Selecione</option>{clients.map((client) => <option key={client.id} value={client.id}>{client.name}</option>)}
          </select>
        </label>
        <label className="text-sm text-muted">Serviço *<input className={fieldClass} value={service} disabled={disabled} onChange={(event) => setService(event.target.value)} /></label>
        <label className="text-sm text-muted">Valor total (R$) *<input className={fieldClass} inputMode="decimal" value={total} disabled={disabled} onChange={(event) => setTotal(event.target.value)} /></label>
        <label className="text-sm text-muted">Data da contratação *<input type="date" className={fieldClass} value={contractedAt} disabled={disabled} onChange={(event) => setContractedAt(event.target.value)} /></label>
        <label className="text-sm text-muted">Vencimento geral<input type="date" className={fieldClass} value={dueDate} disabled={disabled} onChange={(event) => setDueDate(event.target.value)} /></label>
        <label className="text-sm text-muted">Forma de pagamento<select className={fieldClass} value={paymentMethod} disabled={disabled} onChange={(event) => setPaymentMethod(event.target.value)}><option value="pix">Pix</option><option value="cartao">Cartão</option><option value="transferencia">Transferência</option></select></label>
        <label className="text-sm text-muted">Condições de pagamento<input className={fieldClass} value={paymentTerms} disabled={disabled} onChange={(event) => setPaymentTerms(event.target.value)} /></label>
        <label className="text-sm text-muted md:col-span-2">Notas<textarea className={fieldClass} value={notes} disabled={disabled} onChange={(event) => setNotes(event.target.value)} /></label>
      </div>
      {error && <p id="new-contract-error" role="alert" className="mt-3 text-sm text-danger">{error}</p>}
      <div className="mt-6 flex justify-end gap-2"><button type="button" className="rounded-lg border border-line px-4 py-2 text-sm" onClick={onClose}>Fechar</button>
        <button type="submit" className="rounded-lg bg-primary px-4 py-2 text-sm font-semibold text-bg" disabled={saving}>{saving ? 'Salvando...' : attempted ? 'Tentar novamente' : 'Salvar contrato'}</button></div>
    </form>
  </div>
}
