import type { ReportFilterOptions, ReportFilters, ReportPeriod, ReportView } from '../../types/report'
import { reportNicheLabel, reportNiches, reportStatusLabel, reportStatusOptions } from '../../types/report'
import { Card } from '../ui/Card'

const PERIODS: Array<[ReportPeriod, string]> = [
  ['today', 'Hoje'], ['last_7_days', 'Últimos 7 dias'], ['last_30_days', 'Últimos 30 dias'],
  ['this_month', 'Este mês'], ['previous_month', 'Mês anterior'], ['last_3_months', 'Últimos 3 meses'],
  ['last_6_months', 'Últimos 6 meses'], ['this_year', 'Este ano'], ['previous_year', 'Ano anterior'],
  ['custom', 'Personalizado'],
]

interface ReportFiltersBarProps {
  view: ReportView
  filters: ReportFilters
  options: ReportFilterOptions
  onChange: (filters: ReportFilters) => void
}

export function ReportFiltersBar({ view, filters, options, onChange }: ReportFiltersBarProps) {
  const statuses = reportStatusOptions(view)
  const change = (patch: Partial<ReportFilters>) => onChange({ ...filters, ...patch })
  return (
    <Card title="Filtros do relatório">
      <div className="grid gap-4 sm:grid-cols-2 lg:grid-cols-5">
        <label className="text-sm text-muted">
          Período
          <select className="mt-1 w-full rounded-xl border border-line bg-bg px-3 py-2 text-ink"
            value={filters.period} onChange={(event) => change({ period: event.target.value as ReportPeriod })}>
            {PERIODS.map(([value, label]) => <option key={value} value={value}>{label}</option>)}
          </select>
        </label>
        <label className="text-sm text-muted">
          Nicho
          <select className="mt-1 w-full rounded-xl border border-line bg-bg px-3 py-2 text-ink"
            value={filters.niche ?? ''} onChange={(event) => change({ niche: event.target.value || undefined })}>
            <option value="">Todos</option>
            {reportNiches().map((niche) => <option key={niche} value={niche}>{reportNicheLabel(niche)}</option>)}
          </select>
        </label>
        <label className="text-sm text-muted">
          Cidade
          <select className="mt-1 w-full rounded-xl border border-line bg-bg px-3 py-2 text-ink"
            value={filters.city ?? ''} onChange={(event) => change({ city: event.target.value || undefined })}>
            <option value="">Todas</option>
            {options.cities.map((city) => <option key={city} value={city}>{city}</option>)}
          </select>
        </label>
        <label className="text-sm text-muted">
          Status
          <select className="mt-1 w-full rounded-xl border border-line bg-bg px-3 py-2 text-ink disabled:opacity-50"
            value={statuses ? filters.status ?? '' : ''} disabled={!statuses}
            onChange={(event) => change({ status: event.target.value || undefined })}>
            <option value="">{statuses ? 'Todos' : 'Não se aplica'}</option>
            {statuses?.map((status) => <option key={status} value={status}>{reportStatusLabel(view, status)}</option>)}
          </select>
        </label>
        <label className="text-sm text-muted">
          Serviço
          <select className="mt-1 w-full rounded-xl border border-line bg-bg px-3 py-2 text-ink"
            value={filters.service ?? ''} onChange={(event) => change({ service: event.target.value || undefined })}>
            <option value="">Todos</option>
            {options.services.map((service) => <option key={service} value={service}>{service}</option>)}
          </select>
        </label>
        {filters.period === 'custom' && (
          <>
            <label className="text-sm text-muted">
              Data inicial
              <input type="date" className="mt-1 w-full rounded-xl border border-line bg-bg px-3 py-2 text-ink"
                value={filters.startDate ?? ''} onChange={(event) => change({ startDate: event.target.value || undefined })} />
            </label>
            <label className="text-sm text-muted">
              Data final
              <input type="date" className="mt-1 w-full rounded-xl border border-line bg-bg px-3 py-2 text-ink"
                value={filters.endDate ?? ''} onChange={(event) => change({ endDate: event.target.value || undefined })} />
            </label>
          </>
        )}
      </div>
      <p className="mt-3 text-xs text-muted">Datas inclusivas em America/Sao_Paulo; o fim é exclusivo no servidor.</p>
      <p className="mt-1 text-xs text-muted">
        Cidades: {options.cities.length} de {options.citiesTotal}; serviços: {options.services.length} de {options.servicesTotal}.
      </p>
      {(options.citiesTruncated || options.servicesTruncated) && (
        <p role="status" className="mt-1 text-xs text-warning">
          A lista de opções foi limitada a 200 valores por campo; cidades ou serviços fora da lista não aparecem no seletor.
        </p>
      )}
    </Card>
  )
}
