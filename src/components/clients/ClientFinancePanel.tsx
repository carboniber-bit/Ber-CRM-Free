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
import { useTeamContext } from '../../hooks/useTeamContext'
import type {
  ContractFinancials, ContractListItem, FinancialExpense, InstallmentFinancial,
} from '../../types/finance'

export interface ClientFinancePanelProps {
  clientId: string
  clientName: string
  refreshToken?: number
}

interface ClientFinanceSnapshot {
  contracts: ContractListItem[]
  financials: Record<string, ContractFinancials>
  expenses: FinancialExpense[]
}

async function fetchClientFinanceSnapshot(clientId: string): Promise<ClientFinanceSnapshot> {
  const contracts = await listContracts({ clientId })
  const entries = await Promise.all(contracts.map(async (contract) => [
    contract.id, await getContractFinancials(contract.id),
  ] as const))
  const expenses = await listExpensesForClient(clientId, {})
  return {
    contracts,
    expenses,
    financials: Object.fromEntries(entries.filter((entry): entry is readonly [string, ContractFinancials] => entry[1] !== null)),
  }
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

export function ClientFinancePanel({ clientId, clientName, refreshToken }: ClientFinancePanelProps) {
  return <ClientFinancePanelContent key={clientId} clientId={clientId} clientName={clientName} refreshToken={refreshToken} />
}

function ClientFinancePanelContent({ clientId, clientName, refreshToken = 0 }: ClientFinancePanelProps) {
  const { members } = useTeamContext()
  const [snapshot, setSnapshot] = useState<ClientFinanceSnapshot | null>(null)
  const [loading, setLoading] = useState(true)
  const [error, setError] = useState('')
  const [settledRefreshToken, setSettledRefreshToken] = useState<number | null>(null)
  const version = useRef(0)
  const activeRef = useRef(false)
  const snapshotRef = useRef<ClientFinanceSnapshot | null>(null)
  const panelLoading = loading || settledRefreshToken !== refreshToken
  const panelError = settledRefreshToken === refreshToken ? error : ''

  const load = useCallback(() => {
    const current = ++version.current
    return fetchClientFinanceSnapshot(clientId)
      .then((nextSnapshot) => {
        if (!activeRef.current || current !== version.current) return
        snapshotRef.current = nextSnapshot
        setSnapshot(nextSnapshot)
        setSettledRefreshToken(refreshToken)
        setError('')
        setLoading(false)
      })
      .catch((cause: unknown) => {
        if (!activeRef.current || current !== version.current) return
        const hasSnapshot = snapshotRef.current !== null
        setSettledRefreshToken(refreshToken)
        setError(`Não foi possível ${hasSnapshot ? 'atualizar' : 'carregar'} o financeiro do cliente.${hasSnapshot ? ' Últimos valores válidos preservados.' : ''}${cause instanceof Error ? ` ${cause.message}` : ''}`)
        setLoading(false)
      })
  }, [clientId, refreshToken])

  const refresh = useCallback(() => {
    setLoading(true)
    setError('')
    void load()
  }, [load])

  useEffect(() => {
    activeRef.current = true
    void load()
    return () => {
      activeRef.current = false
      version.current += 1
    }
  }, [load, refreshToken])

  if (!snapshot) {
    return <Card>
      {panelError ? (
        <div role="alert" className="text-sm text-danger">
          <p>{panelError}</p>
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
      <Button type="button" variant="outline" loading={panelLoading} onClick={refresh}>
        <RefreshCw className="h-4 w-4" aria-hidden="true" />Atualizar financeiro
      </Button>
    </div>
    {panelError && <div role="alert" className="flex flex-wrap items-center justify-between gap-3 rounded-xl border border-danger/40 p-4 text-sm text-danger">
      <span>{panelError}</span>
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
    {/* `members` entra por prop, não por contexto dentro do painel: `ExpensePanel` é montado
        isoladamente em 19 sites do próprio arquivo de teste e é reusado fora de qualquer provider.
        Quem é dono da equipe (esta página e a página financeira) decide o que exibir. */}
    <ExpensePanel clientId={clientId} onChanged={refresh} members={members} />
  </section>
}
