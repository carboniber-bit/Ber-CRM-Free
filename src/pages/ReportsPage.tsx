import { useEffect, useState } from 'react'
import { RefreshCw } from 'lucide-react'
import { ReportExportButton } from '../components/reports/ReportExportButton'
import { ReportFiltersBar } from '../components/reports/ReportFiltersBar'
import { ReportEmpty, ReportError, ReportLoading } from '../components/reports/ReportsPageStates'
import { ReportViewContent } from '../components/reports/ReportViewContent'
import { useAuth } from '../hooks/useAuth'
import { useReportData } from '../hooks/useReportData'
import { formatReportDate, formatReportDateTime, normalizeReportFilters } from '../lib/reports'
import { getReportFilterOptions } from '../services/reportService'
import {
  REPORT_VIEWS, type ReportData, type ReportFilterOptions,
  type ReportFilters, type ReportView,
} from '../types/report'
import { Button } from '../components/ui/Button'
import { Card } from '../components/ui/Card'

const VIEW_LABELS: Record<ReportView, string> = {
  prospecting: 'Prospecção', opportunities: 'Oportunidades', clients: 'Clientes',
  projects: 'Projetos', financial: 'Financeiro', consolidated: 'Consolidado',
}

interface OptionsState {
  data: ReportFilterOptions
  loading: boolean
  error: string | null
}

function isEmpty(data: ReportData): boolean {
  if ('cohort' in data) return data.cohort.total === 0 && Object.values(data.events).every((value) => value === 0)
  if ('totalLeads' in data) return data.totalLeads === 0
  if ('historyTruncated' in data) return data.total === 0
  if ('productivity' in data) return data.total === 0
  if ('cashFlow' in data) {
    return data.contractedActiveCents === 0 && data.receivedHistoricalCents === 0 && data.pendingCents === 0
      && data.periodReceiptsCents === 0 && data.periodRefundsCents === 0 && data.periodPaidExpensesCents === 0
      && data.pendingExpensesCents === 0 && data.overdue.length === 0 && data.upcoming.length === 0
  }
  const values = Object.values(data.totals)
  return values.every((value) => value === 0)
}

function ReportsContent() {
  const [view, setView] = useState<ReportView>('prospecting')
  const [filters, setFilters] = useState<ReportFilters>({ period: 'last_30_days' })
  const { data, loading, error, reload } = useReportData(view, filters)
  const [optionsReload, setOptionsReload] = useState(0)
  const [options, setOptions] = useState<OptionsState>({
    data: {
      cities: [], services: [], citiesTotal: 0, servicesTotal: 0,
      citiesTruncated: false, servicesTruncated: false,
    }, loading: true, error: null,
  })

  useEffect(() => {
    let active = true
    setOptions((current) => ({ ...current, loading: true, error: null }))
    void getReportFilterOptions().then(
      (result) => { if (active) setOptions({ data: result, loading: false, error: null }) },
      (cause: unknown) => {
        if (active) setOptions({
          data: {
            cities: [], services: [], citiesTotal: 0, servicesTotal: 0,
            citiesTruncated: false, servicesTruncated: false,
          }, loading: false,
          error: cause instanceof Error ? cause.message : 'Erro ao carregar opções de filtro.',
        })
      },
    )
    return () => { active = false }
  }, [optionsReload])

  const changeView = (next: ReportView) => {
    setFilters((current) => normalizeReportFilters(next, current))
    setView(next)
  }

  return (
    <div className="flex flex-col gap-5">
      <div className="flex flex-wrap items-center justify-between gap-3">
        <div>
          <h1 className="font-display text-xl font-bold text-ink">Relatórios</h1>
          <p className="text-sm text-muted">Indicadores e análises com dados reais do Supabase</p>
        </div>
        <Button variant="outline" onClick={reload}><RefreshCw className="h-4 w-4" /> Atualizar</Button>
      </div>

      <nav aria-label="Visões de relatórios" className="flex flex-wrap gap-2">
        {REPORT_VIEWS.map((item) => (
          <Button key={item} variant={view === item ? 'primary' : 'outline'} aria-pressed={view === item} onClick={() => changeView(item)}>
            {VIEW_LABELS[item]}
          </Button>
        ))}
      </nav>

      <ReportFiltersBar view={view} filters={filters} options={options.data} onChange={setFilters} />
      {options.loading && <p role="status" className="text-xs text-muted">Carregando cidades e serviços reais…</p>}
      {options.error && (
        <Card className="border-danger/40" role="alert">
          <p className="text-sm text-danger">Não foi possível carregar as opções de filtro: {options.error}</p>
          <Button variant="outline" className="mt-3" onClick={() => setOptionsReload((token) => token + 1)}>Recarregar opções</Button>
        </Card>
      )}

      <ReportExportButton key={view} view={view} filters={filters} />

      {loading && !data && <ReportLoading />}
      {error && !data && <ReportError message={error} onRetry={reload} />}
      {loading && data && <p role="status" className="text-sm text-muted">Atualizando o último snapshot do mesmo recorte…</p>}
      {error && data && <ReportError message={`Não foi possível atualizar. Exibindo o último snapshot válido: ${error}`} onRetry={reload} />}

      {data && (
        <>
          <Card>
            <div className="flex flex-wrap justify-between gap-2 text-xs text-muted">
              <span>Período: {formatReportDate(data.meta.startDate)} a {formatReportDate(data.meta.endDate)} (inclusive)</span>
              <span>Gerado em {formatReportDateTime(data.meta.generatedAt)} · America/Sao_Paulo</span>
            </div>
          </Card>
          {data.meta.warnings.length > 0 && (
            <Card role="status" title="Avisos do recorte">
              <ul className="list-disc pl-5 text-sm text-muted">{data.meta.warnings.map((warning) => <li key={warning}>{warning}</li>)}</ul>
            </Card>
          )}
          {isEmpty(data) ? (
            <ReportEmpty
              title="Nenhum dado no recorte"
              description="Ajuste o período ou os filtros. Nenhum número fictício é usado para preencher esta visão."
            />
          ) : <ReportViewContent data={data} />}
        </>
      )}
    </div>
  )
}

export function ReportsPage() {
  const { user } = useAuth()
  if (!user) return null
  return <ReportsContent key={user.id} />
}
