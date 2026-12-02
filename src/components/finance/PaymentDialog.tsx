import { useEffect, useMemo, useRef, useState } from 'react'
import { listRevenueCategories, recordPayment } from '../../services/contractService'
import { formatMoney, parseMoneyInput } from '../../lib/money'
import type { ContractFinancials, PaymentInput, PaymentResult, RevenueCategory } from '../../types/finance'
import { Button } from '../ui/Button'
import { Input } from '../ui/Input'
import { Modal } from '../ui/Modal'
import { Select } from '../ui/Select'
import { Textarea } from '../ui/Textarea'

export interface PaymentDialogProps {
  open: boolean
  financials: ContractFinancials
  initialType?: PaymentInput['type']
  onClose: () => void
  onSaved: (payment: PaymentResult) => void
}

const receiptDateFormatter = new Intl.DateTimeFormat('pt-BR', { timeZone: 'America/Sao_Paulo' })

const saoPauloDateTimeFormatter = new Intl.DateTimeFormat('en-CA', {
  timeZone: 'America/Sao_Paulo', year: 'numeric', month: '2-digit', day: '2-digit',
  hour: '2-digit', minute: '2-digit', hourCycle: 'h23',
})

function dateParts(date: Date): Record<string, string> {
  return Object.fromEntries(saoPauloDateTimeFormatter.formatToParts(date).map((part) => [part.type, part.value]))
}

function localDateTime(date: Date): string {
  const parts = dateParts(date)
  return `${parts.year}-${parts.month}-${parts.day}T${parts.hour}:${parts.minute}`
}

function saoPauloDateTimeToIso(value: string): string {
  const naive = Date.parse(`${value}:00Z`)
  if (Number.isNaN(naive)) throw new Error('Informe uma data e hora válidas.')
  const parts = dateParts(new Date(naive))
  const represented = Date.parse(`${parts.year}-${parts.month}-${parts.day}T${parts.hour}:${parts.minute}:00Z`)
  return new Date(naive - (represented - naive)).toISOString()
}

function sumCents(values: number[]): number {
  let total = 0
  for (const value of values) {
    if (!Number.isSafeInteger(value)) throw new Error('Total financeiro excede o limite de centavos.')
    total += value
    if (!Number.isSafeInteger(total)) throw new Error('Total financeiro excede o limite de centavos.')
  }
  return total
}

export function PaymentDialog({ open, financials, initialType = 'receipt', onClose, onSaved }: PaymentDialogProps) {
  const [type, setType] = useState<PaymentInput['type']>(initialType)
  const [amount, setAmount] = useState('')
  const [receivedAt, setReceivedAt] = useState(() => localDateTime(new Date()))
  const [paymentMethod, setPaymentMethod] = useState('pix')
  const [notes, setNotes] = useState('')
  const [relatedPaymentId, setRelatedPaymentId] = useState('')
  const [revenueCategoryId, setRevenueCategoryId] = useState('')
  const [revenueCategories, setRevenueCategories] = useState<RevenueCategory[]>([])
  const [allocationValues, setAllocationValues] = useState<Record<string, string>>({})
  const [error, setError] = useState('')
  const [saving, setSaving] = useState(false)
  const [attempted, setAttempted] = useState(false)
  const idempotencyKeyRef = useRef('')
  const attemptRef = useRef<PaymentInput | null>(null)
  const actionContractRef = useRef('')
  const savingRef = useRef(false)
  const paymentsRef = useRef(financials.payments)
  paymentsRef.current = financials.payments

  useEffect(() => {
    if (!open) {
      attemptRef.current = null
      idempotencyKeyRef.current = ''
      actionContractRef.current = ''
      return
    }
    if (attemptRef.current && actionContractRef.current === financials.contract.id) return
    const receipts = paymentsRef.current.filter((payment) => payment.type === 'receipt')
    actionContractRef.current = financials.contract.id
    idempotencyKeyRef.current = crypto.randomUUID()
    attemptRef.current = null
    savingRef.current = false
    setType(initialType)
    setAmount('')
    setReceivedAt(localDateTime(new Date()))
    setPaymentMethod('pix')
    setNotes('')
    setRelatedPaymentId(initialType === 'refund' ? receipts[0]?.id ?? '' : '')
    setRevenueCategoryId('')
    void listRevenueCategories().then(setRevenueCategories).catch(() => setRevenueCategories([]))
    setAllocationValues({})
    setError('')
    setSaving(false)
    setAttempted(false)
  }, [open, initialType, financials.contract.id])

  const receipts = useMemo(() => financials.payments.filter((payment) => payment.type === 'receipt'), [financials.payments])
  const paymentById = useMemo(() => new Map(financials.payments.map((payment) => [payment.id, payment])), [financials.payments])
  const selectedReceipt = receipts.find((payment) => payment.id === relatedPaymentId)
  const refundedTotal = selectedReceipt
    ? sumCents(financials.payments.filter((payment) => payment.type === 'refund' && payment.related_payment_id === selectedReceipt.id).map((payment) => payment.amount_cents))
    : 0
  const refundableByInstallment = useMemo(() => {
    const result = new Map<string, number>()
    if (!selectedReceipt) return result
    for (const allocation of financials.allocations) {
      if (allocation.payment_id !== selectedReceipt.id) continue
      result.set(allocation.installment_id, sumCents([result.get(allocation.installment_id) ?? 0, allocation.amount_cents]))
    }
    for (const allocation of financials.allocations) {
      const payment = paymentById.get(allocation.payment_id)
      if (payment?.type === 'refund' && payment.related_payment_id === selectedReceipt.id) {
        result.set(allocation.installment_id, sumCents([result.get(allocation.installment_id) ?? 0, -allocation.amount_cents]))
      }
    }
    return result
  }, [financials.allocations, paymentById, selectedReceipt])
  const availableInstallments = type === 'receipt'
    ? financials.installments.filter((installment) => installment.remaining_cents > 0)
    : financials.installments.filter((installment) => (refundableByInstallment.get(installment.id) ?? 0) > 0)

  function changeType(nextType: PaymentInput['type']) {
    if (attempted || saving) return
    idempotencyKeyRef.current = crypto.randomUUID()
    attemptRef.current = null
    setType(nextType)
    setAmount('')
    setRelatedPaymentId(nextType === 'refund' ? receipts[0]?.id ?? '' : '')
    setAllocationValues({})
    setError('')
  }

  function buildPayload(): PaymentInput {
    const amountCents = parseMoneyInput(amount)
    if (amountCents === null || amountCents <= 0) throw new Error('Informe um valor válido.')
    const receivedAtIso = saoPauloDateTimeToIso(receivedAt)
    if (type === 'receipt' && amountCents > financials.pendingCents) throw new Error('O recebimento excede o saldo contratado.')
    if (type === 'refund') {
      if (!selectedReceipt) throw new Error('Selecione o recebimento original.')
      if (amountCents > selectedReceipt.amount_cents - refundedTotal) {
        throw new Error('O estorno não pode exceder o recebimento original.')
      }
    }
    const allocations: PaymentInput['allocations'] = []
    if (financials.installments.length > 0) {
      const allocationAmounts: number[] = []
      for (const installment of availableInstallments) {
        const raw = allocationValues[installment.id] ?? ''
        const allocated = raw.trim() ? parseMoneyInput(raw) : 0
        if (allocated === null || allocated < 0) throw new Error('Alocação inválida.')
        const limit = type === 'receipt' ? installment.remaining_cents : refundableByInstallment.get(installment.id) ?? 0
        if (allocated > limit) {
          throw new Error(type === 'receipt' ? 'A alocação excede o saldo da parcela.' : 'O estorno excede o valor alocado à parcela.')
        }
        allocationAmounts.push(allocated)
        if (allocated > 0) allocations.push({ installmentId: installment.id, amountCents: allocated })
      }
      if (sumCents(allocationAmounts) !== amountCents) throw new Error('A soma das alocações deve ser igual ao valor do pagamento.')
    }
    return {
      idempotencyKey: idempotencyKeyRef.current, type, amountCents,
      receivedAt: receivedAtIso, paymentMethod, notes,
      relatedPaymentId: type === 'refund' ? relatedPaymentId : null,
      revenueCategoryId: revenueCategoryId || null, allocations,
    }
  }

  async function execute(payload: PaymentInput) {
    if (savingRef.current) return
    savingRef.current = true
    setSaving(true)
    setError('')
    try {
      const result = await recordPayment(financials.contract.id, payload)
      onSaved(result)
      onClose()
    } catch (cause) {
      setError(cause instanceof Error ? cause.message : 'Não foi possível registrar o pagamento.')
    } finally {
      savingRef.current = false
      setSaving(false)
    }
  }

  async function submit() {
    if (savingRef.current) return
    if (attemptRef.current) {
      await execute(attemptRef.current)
      return
    }
    try {
      const payload = buildPayload()
      attemptRef.current = payload
      setAttempted(true)
      await execute(payload)
    } catch (cause) {
      setError(cause instanceof Error ? cause.message : 'Não foi possível registrar o pagamento.')
    }
  }

  if (!open) return null
  const disabled = saving || attempted
  const title = type === 'receipt' ? 'Registrar recebimento' : 'Registrar estorno'
  return (
    <Modal open onClose={onClose} title={title} wide dismissible={!saving}>
      <form className="space-y-4" onSubmit={(event) => { event.preventDefault(); void submit() }}>
        <Select
          label="Tipo"
          value={type}
          disabled={disabled}
          onChange={(event) => changeType(event.target.value as PaymentInput['type'])}
          options={[
            { value: 'receipt', label: 'Recebimento' },
            { value: 'refund', label: 'Estorno' },
          ]}
        />
        {type === 'refund' && <Select
          label="Recebimento original"
          placeholder="Selecione"
          value={relatedPaymentId}
          disabled={disabled}
          onChange={(event) => { setRelatedPaymentId(event.target.value); setAllocationValues({}); setError('') }}
          options={receipts.map((payment) => ({
            value: payment.id,
            label: `${receiptDateFormatter.format(new Date(payment.received_at))} — ${formatMoney(payment.amount_cents)}`,
          }))}
        />}
        <Input label="Valor (R$) *" inputMode="decimal" value={amount} disabled={disabled} onChange={(event) => setAmount(event.target.value)} />
        <Input label="Data e hora *" type="datetime-local" value={receivedAt} disabled={disabled} onChange={(event) => setReceivedAt(event.target.value)} />
        <Select
          label="Forma de pagamento"
          value={paymentMethod}
          disabled={disabled}
          onChange={(event) => setPaymentMethod(event.target.value)}
          options={[
            { value: 'pix', label: 'Pix' },
            { value: 'cartao', label: 'Cartão' },
            { value: 'dinheiro', label: 'Dinheiro' },
            { value: 'transferencia', label: 'Transferência' },
          ]}
        />
        <Select
          label="Categoria de receita (opcional)"
          value={revenueCategoryId}
          disabled={disabled}
          onChange={(event) => setRevenueCategoryId(event.target.value)}
          options={[
            { value: '', label: 'Sem categoria' },
            ...revenueCategories.map((category) => ({ value: category.id, label: category.name })),
          ]}
        />
        {availableInstallments.map((installment) => {
          const helpId = `payment-allocation-${installment.id}-help`
          const limit = type === 'receipt' ? installment.remaining_cents : refundableByInstallment.get(installment.id) ?? 0
          return <div key={installment.id}>
            <Input
              label={`Alocação parcela ${installment.position + 1}`}
              inputMode="decimal"
              value={allocationValues[installment.id] ?? ''}
              disabled={disabled}
              aria-describedby={helpId}
              onChange={(event) => setAllocationValues((current) => ({ ...current, [installment.id]: event.target.value }))}
            />
            <p id={helpId} className="mt-1 text-xs text-muted">
              {type === 'receipt' ? 'Saldo disponível' : 'Estornável'}: {formatMoney(limit)}
            </p>
          </div>
        })}
        <Textarea label="Notas" value={notes} disabled={disabled} onChange={(event) => setNotes(event.target.value)} />
        {error && <p role="alert" className="text-sm text-danger">{error}</p>}
        <div className="flex justify-end">
          <Button type="submit" loading={saving}>
            {saving ? 'Salvando...' : attempted ? 'Tentar novamente' : title}
          </Button>
        </div>
      </form>
    </Modal>
  )
}
