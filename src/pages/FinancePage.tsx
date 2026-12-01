import { useCallback, useEffect, useRef, useState } from 'react'
import { RefreshCw, WalletCards } from 'lucide-react'
import { Button } from '../components/ui/Button'
import { Card } from '../components/ui/Card'
import { EmptyState } from '../components/ui/EmptyState'
import { Skeleton } from '../components/ui/Skeleton'
import { ContractPanel } from '../components/finance/ContractPanel'
import { ExpensePanel } from '../components/finance/ExpensePanel'
import { FinancialCharts } from '../components/finance/FinancialCharts'
import { getCashFlow, getExpenseCategoryTotals, getFinancialSummary } from '../services/financialService'
import { listContracts } from '../services/contractService'
import { formatMoney } from '../lib/money'
import { getPeriodRange, getSaoPauloToday, type PeriodPreset } from '../lib/finance'
import { useTeamContext } from '../hooks/useTeamContext'
import type { CashFlowBucket, CashFlowGranularity, ContractListItem, ExpenseCategoryTotal, FinancialSummary } from '../types/finance'

export interface FinancialSnapshot {
  summary: FinancialSummary
  cashFlow: CashFlowBucket[]
  monthlyFlow: CashFlowBucket[]
  categoryTotals: ExpenseCategoryTotal[]
  contracts: ContractListItem[]
  start: string
  end: string
}

type Section = 'overview' | 'contracts' | 'expenses' | 'cashflow'
const selectClass = 'h-11 rounded-xl border border-line bg-elevated px-3 text-sm text-ink'

function formatMoneyText(value: number): string {
  return formatMoney(value).replace(/\u00a0/g, ' ')
}

export function FinancePage() {
  const { members } = useTeamContext()
  const [today] = useState(getSaoPauloToday)
  const [preset, setPreset] = useState<PeriodPreset>('month')
  const [granularity, setGranularity] = useState<CashFlowGranularity>('month')
  const [customStart, setCustomStart] = useState('')
  const [customEnd, setCustomEnd] = useState('')
  const [section, setSection] = useState<Section>('overview')
  const [snapshot, setSnapshot] = useState<FinancialSnapshot | null>(null)
  const snapshotRef = useRef<FinancialSnapshot | null>(null)
  const [loading, setLoading] = useState(true)
  const [error, setError] = useState('')
  const [reloadToken, setReloadToken] = useState(0)
  const requestVersion = useRef(0)

  const prepareLoad = useCallback(() => {
    setLoading(true)
    setError('')
  }, [])
  const refresh = useCallback(() => {
    prepareLoad()
    setReloadToken((value) => value + 1)
  }, [prepareLoad])

  useEffect(() => {
    const version = ++requestVersion.current
    let active = true
    async function load() {
      try {
        const range = getPeriodRange(preset, today, customStart, customEnd)
        const cashFlowPromise = getCashFlow(range.start, range.end, granularity)
        const monthlyFlowPromise = granularity === 'month' ? cashFlowPromise : getCashFlow(range.start, range.end, 'month')
        const [summary, cashFlow, monthlyFlow, categoryTotals, contracts] = await Promise.all([
          getFinancialSummary(range.start, range.end), cashFlowPromise, monthlyFlowPromise,
          getExpenseCategoryTotals(range.start, range.end), listContracts(),
        ])
        if (!active || version !== requestVersion.current) return
        const nextSnapshot = { summary, cashFlow, monthlyFlow, categoryTotals, contracts, ...range }
        snapshotRef.current = nextSnapshot
        setSnapshot(nextSnapshot)
        setLoading(false)
      } catch (cause: unknown) {
        if (!active || version !== requestVersion.current) return
        const detail = cause instanceof Error && cause.message ? ` ${cause.message}` : ''
        setError(snapshotRef.current
          ? `Não foi possível atualizar os dados financeiros. Último snapshot válido preservado.${detail}`
          : `Não foi possível carregar os dados financeiros.${detail}`)
        setLoading(false)
      }
    }
    void load()
    return () => { active = false }
  }, [preset, granularity, customStart, customEnd, today, reloadToken])

  function changePreset(value: PeriodPreset) {
    prepareLoad()
    if (value === 'custom' && !customStart && !customEnd) {
      setCustomStart(`${today.slice(0, 8)}01`)
      setCustomEnd(today)
    }
    setPreset(value)
  }

  function changeGranularity(value: CashFlowGranularity) {
    prepareLoad()
    setGranularity(value)
  }

  function changeCustomStart(value: string) {
    prepareLoad()
    setCustomStart(value)
  }

  function changeCustomEnd(value: string) {
    prepareLoad()
    setCustomEnd(value)
  }

  if (loading && !snapshot) return <main className="space-y-4">
    <span role="status" className="sr-only">Carregando dados financeiros…</span>
    <Skeleton className="h-10 w-64" />
    <div className="grid gap-4 sm:grid-cols-2 xl:grid-cols-4">{Array.from({ length: 8 }, (_, index) => <Skeleton key={index} className="h-28" />)}</div>
  </main>
  if (!snapshot) return <main><div role="alert"><EmptyState icon={WalletCards} title="Financeiro indisponível" description={error || 'Não foi possível carregar os dados financeiros.'} action={<Button onClick={refresh}>Tentar novamente</Button>} /></div></main>

  const summary = snapshot.summary
  const period = `${snapshot.start} ≤ data < ${snapshot.end}`
  const indicators: Array<{ label: string; value: number; tone?: 'primary' | 'danger' | 'lime' | 'accent' }> = [
    { label: 'Contratado ativo', value: summary.contractedCents, tone: 'primary' },
    { label: 'Recebido líquido histórico', value: summary.receivedHistoricalCents, tone: 'lime' },
    { label: 'Pendente', value: summary.pendingCents, tone: 'accent' },
    { label: 'Recebimentos do período', value: summary.periodReceiptsCents, tone: 'primary' },
    { label: 'Despesas pagas do período', value: summary.periodExpensesCents, tone: 'danger' },
    { label: 'Lucro do período', value: summary.periodProfitCents, tone: summary.periodProfitCents < 0 ? 'danger' : 'lime' },
    { label: 'Vencido', value: summary.overdueCents, tone: 'danger' },
  ]

  return <main className="space-y-5" aria-busy={loading}>
    <header className="flex flex-wrap items-end justify-between gap-4">
      <div><p className="text-xs font-medium uppercase tracking-wider text-muted">Financeiro</p><h1 className="font-display text-2xl font-bold text-ink">Visão financeira</h1><p className="mt-1 text-sm text-muted">Período exibido: {period} (fim exclusivo)</p></div>
      <Button variant="outline" onClick={refresh} loading={loading}><RefreshCw className="h-4 w-4" />Atualizar</Button>
    </header>
    {error && <div role="alert" className="flex flex-wrap items-center justify-between gap-3 rounded-xl border border-danger/40 bg-surface p-4 text-sm text-danger"><span>{error}</span><Button variant="outline" onClick={refresh}>Tentar novamente</Button></div>}
    <section aria-label="Filtros financeiros" className="flex flex-wrap items-end gap-3 rounded-2xl border border-line bg-surface p-4">
      <label className="flex flex-col gap-1.5 text-sm font-medium text-muted">Período<select className={selectClass} value={preset} onChange={(event) => changePreset(event.target.value as PeriodPreset)}><option value="day">Diário</option><option value="week">Semanal</option><option value="month">Mensal</option><option value="year">Anual</option><option value="custom">Personalizado</option></select></label>
      <label className="flex flex-col gap-1.5 text-sm font-medium text-muted">Agrupamento do caixa<select className={selectClass} value={granularity} onChange={(event) => changeGranularity(event.target.value as CashFlowGranularity)}><option value="day">Dia</option><option value="week">Semana</option><option value="month">Mês</option><option value="year">Ano</option></select></label>
      {preset === 'custom' && <><label className="flex flex-col gap-1.5 text-sm font-medium text-muted">Início inclusivo<input type="date" className={selectClass} value={customStart} onChange={(event) => changeCustomStart(event.target.value)} /></label>
        <label className="flex flex-col gap-1.5 text-sm font-medium text-muted">Fim inclusivo<input type="date" className={selectClass} value={customEnd} onChange={(event) => changeCustomEnd(event.target.value)} /></label></>}
      <span className="pb-3 text-xs text-muted">Datas de caixa e vencimentos em America/Sao_Paulo.</span>
    </section>
    <nav aria-label="Seções financeiras" className="flex flex-wrap gap-2">
      {([['overview', 'Visão geral'], ['contracts', 'Receitas'], ['expenses', 'Despesas'], ['cashflow', 'Fluxo de caixa']] as const).map(([value, label]) => <Button key={value} variant={section === value ? 'primary' : 'outline'} aria-pressed={section === value} onClick={() => setSection(value)}>{label}</Button>)}
    </nav>
    {section === 'overview' && <>
      <section aria-label="Indicadores financeiros" className="grid gap-3 sm:grid-cols-2 xl:grid-cols-4">
        {indicators.map((indicator) => <Card key={indicator.label} role="group" aria-label={indicator.label}><p className="text-xs text-muted">{indicator.label}</p><p className={`mt-2 font-display text-2xl font-bold ${indicator.tone === 'danger' ? 'text-danger' : indicator.tone === 'primary' ? 'text-primary' : indicator.tone === 'lime' ? 'text-lime' : indicator.tone === 'accent' ? 'text-accent' : 'text-ink'}`}>{formatMoneyText(indicator.value)}</p></Card>)}
      </section>
      <div className="grid gap-4 lg:grid-cols-2">
        <Card title="Vencidos"><DueList items={summary.overdue} empty="Nenhum recebimento vencido." /></Card>
        <Card title="Próximos vencimentos"><DueList items={summary.upcoming} empty="Nenhum vencimento próximo." /></Card>
      </div>
      <FinancialCharts summary={summary} cashFlow={snapshot.cashFlow} monthlyFlow={snapshot.monthlyFlow} categoryTotals={snapshot.categoryTotals} />
    </>}
    {section === 'contracts' && <ContractPanel contracts={snapshot.contracts} onChanged={refresh} />}
    {section === 'expenses' && <ExpensePanel onChanged={refresh} members={members} />}
    {section === 'cashflow' && <><Card title="Fluxo do período"><div className="overflow-x-auto"><table aria-label="Fluxo de caixa do período" className="w-full text-sm"><thead><tr className="text-left text-muted"><th scope="col" className="py-2">Período</th><th scope="col" className="py-2">Recebimentos</th><th scope="col" className="py-2">Despesas</th><th scope="col" className="py-2">Saldo do período</th><th scope="col" className="py-2">Acumulado</th></tr></thead><tbody>
      {snapshot.cashFlow.map((bucket) => <tr key={bucket.label} className="border-t border-line"><td className="py-2">{bucket.label}</td><td>{formatMoneyText(bucket.receiptsCents)}</td><td>{formatMoneyText(bucket.expensesCents)}</td><td>{formatMoneyText(bucket.netCents)}</td><td>{formatMoneyText(bucket.balanceCents)}</td></tr>)}
    </tbody></table>{!snapshot.cashFlow.length && <p className="py-6 text-sm text-muted">Nenhum movimento no período.</p>}</div></Card>
      <FinancialCharts summary={summary} cashFlow={snapshot.cashFlow} monthlyFlow={snapshot.monthlyFlow} categoryTotals={snapshot.categoryTotals} /></>}
  </main>
}

function DueList({ items, empty }: { items: FinancialSummary['upcoming']; empty: string }) {
  if (!items.length) return <p className="py-6 text-sm text-muted">{empty}</p>
  return <ul className="space-y-2">{items.map((item, index) => <li key={`${item.contract_id}-${item.due_date}-${index}`} className="flex items-center justify-between gap-3 rounded-xl bg-elevated px-3 py-2 text-sm"><span>{item.description}<span className="ml-2 text-xs text-muted"><time dateTime={item.due_date}>{item.due_date}</time></span></span><span>{formatMoneyText(item.amount_cents)}</span></li>)}</ul>
}
