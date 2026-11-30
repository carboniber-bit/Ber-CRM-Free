import type { ReactNode } from 'react'
import {
  Area, AreaChart, Bar, BarChart, CartesianGrid, ComposedChart, Line, LineChart,
  ResponsiveContainer, Tooltip, XAxis, YAxis,
} from 'recharts'
import { formatReportDate, formatReportMoney } from '../../lib/reports'
import { reportGroupLabel, reportNicheLabel } from '../../types/report'
import type { ReportData, ReportSeriesPoint } from '../../types/report'
import { Card } from '../ui/Card'

const AXIS = { stroke: '#a3a3a3', fontSize: 11 }
const GRID = '#2a2a2a'
const TOOLTIP = { backgroundColor: '#1e1e1e', border: '1px solid #2a2a2a', borderRadius: 12, color: '#fff' }

function DataTable({ headers, rows }: { headers: string[]; rows: Array<Array<string | number | null>> }) {
  return (
    <details className="mt-3 text-sm">
      <summary className="cursor-pointer text-muted">Ver dados da tabela</summary>
      <div className="mt-2 overflow-x-auto">
        <table className="w-full border-collapse text-left">
          <thead><tr>{headers.map((header) => <th key={header} className="border-b border-line p-2">{header}</th>)}</tr></thead>
          <tbody>
            {rows.map((row, rowIndex) => (
              <tr key={rowIndex}>{row.map((cell, cellIndex) => (
                <td key={cellIndex} className="border-b border-line/60 p-2">{cell ?? ''}</td>
              ))}</tr>
            ))}
          </tbody>
        </table>
      </div>
    </details>
  )
}

function Chart({ title, children, headers, rows }: {
  title: string
  children: ReactNode
  headers: string[]
  rows: Array<Array<string | number | null>>
}) {
  return (
    <Card title={title}>
      <div className="h-64">{children}</div>
      <DataTable headers={headers} rows={rows} />
    </Card>
  )
}

function CountBars({ title, data }: { title: string; data: Array<{ label: string; count: number }> }) {
  return (
    <Chart title={title} headers={['Categoria', 'Quantidade']} rows={data.map((item) => [item.label, item.count])}>
      <ResponsiveContainer width="100%" height="100%">
        <BarChart data={data}>
          <CartesianGrid stroke={GRID} strokeDasharray="3 3" />
          <XAxis dataKey="label" {...AXIS} interval={0} angle={-20} textAnchor="end" height={55} />
          <YAxis allowDecimals={false} {...AXIS} />
          <Tooltip contentStyle={TOOLTIP} />
          <Bar dataKey="count" name="Quantidade" fill="#6db5ff" radius={[6, 6, 0, 0]} />
        </BarChart>
      </ResponsiveContainer>
    </Chart>
  )
}

function MoneyBars({ title, data }: { title: string; data: Array<{ label: string; amountCents: number }> }) {
  return (
    <Chart title={title} headers={['Categoria', 'Valor']} rows={data.map((item) => [item.label, formatReportMoney(item.amountCents)])}>
      <ResponsiveContainer width="100%" height="100%">
        <BarChart data={data}>
          <CartesianGrid stroke={GRID} strokeDasharray="3 3" />
          <XAxis dataKey="label" {...AXIS} interval={0} angle={-20} textAnchor="end" height={55} />
          <YAxis {...AXIS} tickFormatter={(value: number) => formatReportMoney(value)} />
          <Tooltip contentStyle={TOOLTIP} formatter={(value) => formatReportMoney(Number(value))} />
          <Bar dataKey="amountCents" name="Valor" fill="#ff5de7" radius={[6, 6, 0, 0]} />
        </BarChart>
      </ResponsiveContainer>
    </Chart>
  )
}

function SeriesArea({ title, data }: { title: string; data: ReportSeriesPoint[] }) {
  return (
    <Chart title={title} headers={['Período', 'Quantidade']} rows={data.map((item) => [item.label, item.count])}>
      <ResponsiveContainer width="100%" height="100%">
        <AreaChart data={data}>
          <CartesianGrid stroke={GRID} strokeDasharray="3 3" />
          <XAxis dataKey="label" {...AXIS} />
          <YAxis allowDecimals={false} {...AXIS} />
          <Tooltip contentStyle={TOOLTIP} />
          <Area type="monotone" dataKey="count" name="Quantidade" stroke="#22c55e" fill="#22c55e" fillOpacity={0.15} />
        </AreaChart>
      </ResponsiveContainer>
    </Chart>
  )
}

function ProspectingCharts({ data }: { data: Extract<ReportData, { cohort: unknown }> }) {
  const conversion = data.series.map((point) => {
    const rate = point.rate
    const numerator = point.numerator ?? rate?.numerator ?? 0
    const denominator = point.denominator ?? rate?.denominator ?? point.count
    const value = rate?.sufficient === true && rate.value !== null && rate.value !== undefined
      ? rate.value * 100
      : null
    const display = denominator === 0
      ? 'Sem base de cálculo'
      : value === null
        ? `Dados insuficientes para conclusão: ${numerator} de ${denominator} registros`
        : `${value.toLocaleString('pt-BR', { maximumFractionDigits: 1 })}%`
    return { label: point.label, value, numerator, denominator, display }
  })
  return (
    <div className="grid gap-5 lg:grid-cols-2">
      <SeriesArea title="Cadastros da coorte por período" data={data.series} />
      <Chart title="Evolução da conversão da coorte" headers={['Período', 'Conversões', 'Base', 'Taxa']}
        rows={conversion.map((point) => [point.label, point.numerator, point.denominator, point.display])}>
        <ResponsiveContainer width="100%" height="100%">
          <LineChart data={conversion}>
            <CartesianGrid stroke={GRID} strokeDasharray="3 3" />
            <XAxis dataKey="label" {...AXIS} /><YAxis {...AXIS} unit="%" /><Tooltip contentStyle={TOOLTIP} />
            <Line type="monotone" dataKey="value" name="Conversão" stroke="#fefa3d" connectNulls={false} />
          </LineChart>
        </ResponsiveContainer>
      </Chart>
      <CountBars title="Status atual da coorte (snapshot)" data={data.byStatus.map((item) => ({ label: reportGroupLabel('prospecting', 'status', item.key), count: item.count }))} />
      <CountBars title="Coorte por nicho" data={data.byNiche.map((item) => ({ label: reportGroupLabel('prospecting', 'niche', item.key), count: item.count }))} />
      <CountBars title="Coorte por cidade" data={data.byCity.map((item) => ({ label: item.label, count: item.count }))} />
      <CountBars title="Coorte por serviço" data={data.byService.map((item) => ({ label: item.label, count: item.count }))} />
    </div>
  )
}

function OpportunityCharts({ data }: { data: Extract<ReportData, { totalLeads: number }> }) {
  const conversion = [
    { label: 'Leads convertidos no período', value: data.conversionRate.numerator },
    { label: 'Total de leads da coorte', value: data.conversionRate.denominator },
  ]
  return (
    <div className="grid gap-5 lg:grid-cols-2">
      <Chart title="Conversão da coorte" headers={['Categoria', 'Leads']}
        rows={conversion.map((item) => [item.label, item.value])}>
        <ResponsiveContainer width="100%" height="100%">
          <BarChart data={conversion}>
            <CartesianGrid stroke={GRID} strokeDasharray="3 3" />
            <XAxis dataKey="label" {...AXIS} interval={0} angle={-20} textAnchor="end" height={55} />
            <YAxis allowDecimals={false} {...AXIS} />
            <Tooltip contentStyle={TOOLTIP} />
            <Bar dataKey="value" name="Leads" fill="#fefa3d" radius={[6, 6, 0, 0]} />
          </BarChart>
        </ResponsiveContainer>
      </Chart>
      <CountBars title="Oportunidades por necessidade" data={data.byNeed.map((item) => ({ label: reportGroupLabel('opportunities', 'need', item.key), count: item.count }))} />
      <CountBars title="Oportunidades por prioridade" data={data.byPriority.map((item) => ({ label: reportGroupLabel('opportunities', 'priority', item.key), count: item.count }))} />
      <CountBars title="Distribuição por cidade" data={data.byCity.map((item) => ({ label: item.label, count: item.count }))} />
      <CountBars title="Distribuição por estado" data={data.byState.map((item) => ({ label: item.label, count: item.count }))} />
      <Chart title="Potencial estimado por serviço" headers={['Serviço', 'Valor estimado']}
        rows={data.byService.map((item) => [item.label, formatReportMoney(item.amountCents ?? 0)])}>
        <ResponsiveContainer width="100%" height="100%">
          <BarChart data={data.byService.map((item) => ({ label: item.label, amountCents: item.amountCents ?? 0 }))}>
            <CartesianGrid stroke={GRID} strokeDasharray="3 3" />
            <XAxis dataKey="label" {...AXIS} interval={0} angle={-20} textAnchor="end" height={55} />
            <YAxis {...AXIS} tickFormatter={(value: number) => formatReportMoney(value)} />
            <Tooltip contentStyle={TOOLTIP} formatter={(value) => formatReportMoney(Number(value))} />
            <Bar dataKey="amountCents" name="Valor estimado" fill="#22c55e" radius={[6, 6, 0, 0]} />
          </BarChart>
        </ResponsiveContainer>
      </Chart>
      <CountBars title="Oportunidades por nicho" data={data.byNiche.map((item) => ({ label: reportGroupLabel('opportunities', 'niche', item.key), count: item.count }))} />
    </div>
  )
}

function ClientCharts({ data }: { data: Extract<ReportData, { historyTruncated: boolean }> }) {
  return (
    <div className="grid gap-5 lg:grid-cols-2">
      <SeriesArea title="Novos clientes por período" data={data.series} />
      <CountBars title="Clientes por status" data={data.byStatus.map((item) => ({ label: reportGroupLabel('clients', 'status', item.key), count: item.count }))} />
      <CountBars title="Clientes por nicho" data={data.byNiche.map((item) => ({ label: reportGroupLabel('clients', 'niche', item.key), count: item.count }))} />
      <CountBars title="Clientes por serviço" data={data.byService.map((item) => ({ label: item.label, count: item.count }))} />
    </div>
  )
}

function ProjectCharts({ data }: { data: Extract<ReportData, { productivity: ReportSeriesPoint[] }> }) {
  return (
    <div className="grid gap-5 lg:grid-cols-2">
      <SeriesArea title="Conclusões e entregas por período" data={data.productivity} />
      <CountBars title="Projetos por status" data={data.byStatus.map((item) => ({ label: reportGroupLabel('projects', 'status', item.key), count: item.count }))} />
    </div>
  )
}

function FinancialCharts({ data }: { data: Extract<ReportData, { cashFlow: unknown[] }> }) {
  return (
    <div className="grid gap-5 lg:grid-cols-2">
      <MoneyBars title="Contratado ativo versus recebido líquido histórico" data={[
        { label: 'Contratado ativo', amountCents: data.contractedActiveCents },
        { label: 'Recebido líquido histórico', amountCents: data.receivedHistoricalCents },
      ]} />
      <Chart title="Recebimentos, despesas e lucro por período"
        headers={['Período', 'Recebimentos', 'Despesas', 'Líquido', 'Saldo']}
        rows={data.cashFlow.map((item) => [item.label, formatReportMoney(item.receiptsCents), formatReportMoney(item.expensesCents), formatReportMoney(item.netCents), formatReportMoney(item.balanceCents)])}>
        <ResponsiveContainer width="100%" height="100%">
          <ComposedChart data={data.cashFlow}>
            <CartesianGrid stroke={GRID} strokeDasharray="3 3" />
            <XAxis dataKey="label" {...AXIS} /><YAxis {...AXIS} tickFormatter={(value: number) => formatReportMoney(value)} />
            <Tooltip contentStyle={TOOLTIP} formatter={(value) => formatReportMoney(Number(value))} />
            <Bar dataKey="receiptsCents" name="Recebimentos" fill="#22c55e" />
            <Bar dataKey="expensesCents" name="Despesas" fill="#ff5de7" />
            <Line type="monotone" dataKey="netCents" name="Líquido" stroke="#fefa3d" />
          </ComposedChart>
        </ResponsiveContainer>
      </Chart>
      <MoneyBars title="Despesas pagas por categoria"
        data={data.categories.map((item) => ({ label: item.name, amountCents: item.amountCents }))} />
      <Chart title="Saldo acumulado" headers={['Período', 'Saldo']}
        rows={data.cashFlow.map((item) => [item.label, formatReportMoney(item.balanceCents)])}>
        <ResponsiveContainer width="100%" height="100%">
          <AreaChart data={data.cashFlow}>
            <CartesianGrid stroke={GRID} strokeDasharray="3 3" />
            <XAxis dataKey="label" {...AXIS} /><YAxis {...AXIS} tickFormatter={(value: number) => formatReportMoney(value)} />
            <Tooltip contentStyle={TOOLTIP} formatter={(value) => formatReportMoney(Number(value))} />
            <Area type="monotone" dataKey="balanceCents" name="Saldo" stroke="#6db5ff" fill="#6db5ff" fillOpacity={0.15} />
          </AreaChart>
        </ResponsiveContainer>
      </Chart>
      <Chart title="Recebimentos e estornos por forma de pagamento"
        headers={['Forma', 'Recebimentos', 'Estornos']}
        rows={data.paymentMethods.map((item) => [item.method, formatReportMoney(item.receiptsCents), formatReportMoney(item.refundsCents)])}>
        <ResponsiveContainer width="100%" height="100%">
          <BarChart data={data.paymentMethods.map((item) => ({ ...item, label: item.method }))}>
            <CartesianGrid stroke={GRID} strokeDasharray="3 3" />
            <XAxis dataKey="label" {...AXIS} /><YAxis {...AXIS} tickFormatter={(value: number) => formatReportMoney(value)} />
            <Tooltip contentStyle={TOOLTIP} formatter={(value) => formatReportMoney(Number(value))} />
            <Bar dataKey="receiptsCents" name="Recebimentos" fill="#22c55e" />
            <Bar dataKey="refundsCents" name="Estornos" fill="#ff5de7" />
          </BarChart>
        </ResponsiveContainer>
      </Chart>
    </div>
  )
}

function ConsolidatedCharts({ data }: { data: Extract<ReportData, { crossBuckets: unknown[] }> }) {
  return (
    <div className="grid gap-5 lg:grid-cols-2">
      <Chart title="Leads, clientes e projetos por período" headers={['Período', 'Leads', 'Clientes', 'Projetos']}
        rows={data.byPeriod.map((item) => [formatReportDate(item.bucket), item.leads, item.clients, item.projects])}>
        <ResponsiveContainer width="100%" height="100%">
          <BarChart data={data.byPeriod}>
            <CartesianGrid stroke={GRID} strokeDasharray="3 3" />
            <XAxis dataKey="bucket" tickFormatter={(value) => formatReportDate(String(value))} {...AXIS} />
            <YAxis allowDecimals={false} {...AXIS} /><Tooltip contentStyle={TOOLTIP} />
            <Bar dataKey="leads" name="Leads" fill="#6db5ff" />
            <Bar dataKey="clients" name="Clientes" fill="#22c55e" />
            <Bar dataKey="projects" name="Projetos" fill="#fefa3d" />
          </BarChart>
        </ResponsiveContainer>
      </Chart>
      <CountBars title="Movimentos por nicho" data={data.byNiche.map((item) => ({ label: reportNicheLabel(item.niche), count: item.movements }))} />
      <CountBars title="Movimentos por cidade" data={data.byCity.map((item) => ({ label: item.city, count: item.movements }))} />
      <CountBars title="Movimentos por serviço" data={data.byService.map((item) => ({ label: item.service, count: item.movements }))} />
    </div>
  )
}

export function ReportCharts({ data }: { data: ReportData }) {
  if ('cohort' in data) return <ProspectingCharts data={data} />
  if ('totalLeads' in data) return <OpportunityCharts data={data} />
  if ('historyTruncated' in data) return <ClientCharts data={data} />
  if ('productivity' in data) return <ProjectCharts data={data} />
  if ('cashFlow' in data) return <FinancialCharts data={data} />
  return <ConsolidatedCharts data={data} />
}
