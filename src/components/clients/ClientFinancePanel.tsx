import { useCallback, useEffect, useRef, useState } from 'react'
import { Link } from 'react-router-dom'
import { RefreshCw } from 'lucide-react'
import { Button } from '../ui/Button'
import { Card } from '../ui/Card'
import { ContractPanel } from '../finance/ContractPanel'
import { ExpensePanel } from '../finance/ExpensePanel'
import { getContractFinancials, listContracts } from '../../services/contractService'
import { listExpensesForClient } from '../../services/expenseService'
import { formatMoney } from '../../lib/money'
import type {
  ContractFinancials, ContractListItem, FinancialExpense, InstallmentFinancial,
} from '../../types/finance'

export interface ClientFinancePanelProps {
  clientId: string
  clientName: string
}

interface ClientFinanceSnapshot {
  contracts: ContractListItem[]
  financials: Record<string, ContractFinancials>
  expenses: FinancialExpense[]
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

function formatMoneyText(value: number): string {
  return formatMoney(value).replace(/\u00a0/g, ' ')
}

export function ClientFinancePanel({ clientId, clientName }: ClientFinancePanelProps) {
  return <ClientFinancePanelContent key={clientId} clientId={clientId} clientName={clientName} />
}

function ClientFinancePanelContent({ clientId, clientName }: ClientFinancePanelProps) {
  const [snapshot, setSnapshot] = useState<ClientFinanceSnapshot | null>(null)
  const [loading, setLoading] = useState(true)
  const [error, setError] = useState('')
  const [reloadToken, setReloadToken] = useState(0)
  const version = useRef(0)
  const snapshotRef = useRef<ClientFinanceSnapshot | null>(null)
  const prepareLoad = useCallback(() => {
    setLoading(true)
    setError('')
  }, [])
  const refresh = useCallback(() => {
    prepareLoad()
    setReloadToken((value) => value + 1)
  }, [prepareLoad])

  useEffect(() => {
    const current = ++version.current
    let active = true

    async function load() {
      const contracts = await listContracts({ clientId })
      const entries = await Promise.all(contracts.map(async (contract) => [
        contract.id, await getContractFinancials(contract.id),
      ] as const))
      const expenses = await listExpensesForClient(clientId, {})
      if (!active || current !== version.current) return
      const nextSnapshot = {
        contracts,
        expenses,
        financials: Object.fromEntries(entries.filter((entry): entry is readonly [string, ContractFinancials] => entry[1] !== null)),
      }
      snapshotRef.current = nextSnapshot
      setSnapshot(nextSnapshot)
      setLoading(false)
    }

    void load().catch((cause: unknown) => {
      if (!active || current !== version.current) return
      const hasSnapshot = snapshotRef.current !== null
      setError(`Não foi possível ${hasSnapshot ? 'atualizar' : 'carregar'} o financeiro do cliente.${hasSnapshot ? ' Últimos valores válidos preservados.' : ''}${cause instanceof Error ? ` ${cause.message}` : ''}`)
      setLoading(false)
    })

    return () => { active = false }
  }, [clientId, reloadToken])

  if (!snapshot) {
    return <Card>
      {error ? (
        <div role="alert" className="text-sm text-danger">
          <p>{error}</p>
          <Button type="button" className="mt-3" variant="outline" onClick={refresh}>Tentar novamente</Button>
        </div>
      ) : <p role="status" className="text-sm text-muted">Carregando financeiro do cliente...</p>}
    </Card>
  }

  const activeContracts = snapshot.contracts.filter((contract) => contract.status === 'active')
  const details = Object.values(snapshot.financials)
  const overdue: Array<{ installment: InstallmentFinancial; contract: ContractListItem }> = []
  for (const detail of details) {
    if (detail.contract.status !== 'active') continue
    for (const installment of detail.installments) {
      if (installment.status === 'overdue') overdue.push({ installment, contract: detail.contract })
    }
  }
  const paidExpenses = snapshot.expenses.filter((expense) => expense.status === 'paid')
  const indicators: Array<[string, number]> = [
    ['Contratado ativo', sumCents(activeContracts.map((contract) => contract.total_value_cents))],
    ['Recebido líquido histórico', sumCents(details.map((detail) => detail.receivedCents))],
    ['Pendente ativo', sumCents(activeContracts.map((contract) => snapshot.financials[contract.id]?.pendingCents ?? 0))],
    ['Despesas pagas', sumCents(paidExpenses.map((expense) => expense.amount_cents))],
    ['Parcelas vencidas', sumCents(overdue.map(({ installment }) => installment.remaining_cents))],
  ]

  return <section className="space-y-4">
    <div className="flex flex-wrap items-center justify-between gap-3">
      <div>
        <h2 className="font-semibold text-ink">Financeiro de {clientName}</h2>
        <Link className="text-sm text-primary underline" to="/financeiro">Abrir módulo financeiro</Link>
      </div>
      <Button type="button" variant="outline" loading={loading} onClick={refresh}>
        <RefreshCw className="h-4 w-4" aria-hidden="true" />Atualizar financeiro
      </Button>
    </div>
    {error && <div role="alert" className="flex flex-wrap items-center justify-between gap-3 rounded-xl border border-danger/40 p-4 text-sm text-danger">
      <span>{error}</span>
      <Button type="button" variant="outline" onClick={refresh}>Tentar novamente</Button>
    </div>}
    <div className="grid gap-3 sm:grid-cols-2 xl:grid-cols-4">
      {indicators.map(([label, value]) => <Card key={label} role="group" aria-label={label}>
        <p className="text-xs text-muted">{label}</p>
        <p className="mt-2 font-display text-2xl font-bold text-ink">{formatMoneyText(value)}</p>
      </Card>)}
    </div>
    <Card title="Parcelas vencidas">
      {!overdue.length ? <p className="py-4 text-sm text-muted">Nenhuma parcela vencida.</p> : <ul className="space-y-2">
        {overdue.map(({ installment, contract }) => <li key={installment.id} className="flex justify-between gap-3 rounded-xl bg-elevated px-3 py-2 text-sm">
          <span>{contract.service} · parcela {installment.position + 1} · {installment.due_date}</span>
          <span>{formatMoneyText(installment.remaining_cents)}</span>
        </li>)}
      </ul>}
    </Card>
    <ContractPanel clientId={clientId} clientName={clientName} contracts={snapshot.contracts} onChanged={refresh} />
    <ExpensePanel clientId={clientId} onChanged={refresh} />
  </section>
}
