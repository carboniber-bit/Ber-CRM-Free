import {
  Area, AreaChart, Bar, BarChart, CartesianGrid, Cell, ResponsiveContainer, Tooltip, XAxis, YAxis,
} from 'recharts'
import { PRIORITY_LABELS } from '../../types/lead'
import { ChartCard } from './ChartCard'

const AXIS = { stroke: '#a3a3a3', fontSize: 11 }
const GRID = '#2a2a2a'
const TOOLTIP_STYLE = {
  backgroundColor: '#1e1e1e', border: '1px solid #2a2a2a', borderRadius: 12, color: '#fff', fontSize: 12,
}
const PRIORITY_COLORS: Record<string, string> = {
  [PRIORITY_LABELS.muito_alta]: '#ff5de7',
  [PRIORITY_LABELS.alta]: '#fefa3d',
  [PRIORITY_LABELS.media]: '#6db5ff',
  [PRIORITY_LABELS.baixa]: '#a3a3a3',
}

interface NamedCount { label: string; total: number }
interface DashboardChartsProps {
  byMonth: Array<{ month: string; total: number }>
  byNiche: NamedCount[]
  byStatus: NamedCount[]
  byPriority: NamedCount[]
  funnel: NamedCount[]
}

export function DashboardCharts({ byMonth, byNiche, byStatus, byPriority, funnel }: DashboardChartsProps) {
  return (
    <>
      <ChartCard title="Leads cadastrados ao longo do tempo">
        <ResponsiveContainer width="100%" height="100%">
          <AreaChart data={byMonth}>
            <CartesianGrid stroke={GRID} strokeDasharray="3 3" />
            <XAxis dataKey="month" {...AXIS} />
            <YAxis allowDecimals={false} {...AXIS} />
            <Tooltip contentStyle={TOOLTIP_STYLE} />
            <Area type="monotone" dataKey="total" name="Leads" stroke="#22c55e" fill="#22c55e" fillOpacity={0.15} />
          </AreaChart>
        </ResponsiveContainer>
      </ChartCard>
      <ChartCard title="Leads por nicho">
        <ResponsiveContainer width="100%" height="100%">
          <BarChart data={byNiche}>
            <CartesianGrid stroke={GRID} strokeDasharray="3 3" />
            <XAxis dataKey="label" {...AXIS} interval={0} angle={-20} textAnchor="end" height={50} />
            <YAxis allowDecimals={false} {...AXIS} />
            <Tooltip contentStyle={TOOLTIP_STYLE} />
            <Bar dataKey="total" name="Leads" fill="#6db5ff" radius={[6, 6, 0, 0]} />
          </BarChart>
        </ResponsiveContainer>
      </ChartCard>
      <ChartCard title="Leads por status">
        <ResponsiveContainer width="100%" height="100%">
          <BarChart data={byStatus}>
            <CartesianGrid stroke={GRID} strokeDasharray="3 3" />
            <XAxis dataKey="label" {...AXIS} interval={0} angle={-20} textAnchor="end" height={50} />
            <YAxis allowDecimals={false} {...AXIS} />
            <Tooltip contentStyle={TOOLTIP_STYLE} />
            <Bar dataKey="total" name="Leads" fill="#22c55e" radius={[6, 6, 0, 0]} />
          </BarChart>
        </ResponsiveContainer>
      </ChartCard>
      <ChartCard title="Oportunidades por prioridade">
        <ResponsiveContainer width="100%" height="100%">
          <BarChart data={byPriority}>
            <CartesianGrid stroke={GRID} strokeDasharray="3 3" />
            <XAxis dataKey="label" {...AXIS} />
            <YAxis allowDecimals={false} {...AXIS} />
            <Tooltip contentStyle={TOOLTIP_STYLE} />
            <Bar dataKey="total" name="Oportunidades" radius={[6, 6, 0, 0]}>
              {byPriority.map((entry) => <Cell key={entry.label} fill={PRIORITY_COLORS[entry.label] ?? '#a3a3a3'} />)}
            </Bar>
          </BarChart>
        </ResponsiveContainer>
      </ChartCard>
      <ChartCard title="Conversão de leads">
        <ResponsiveContainer width="100%" height="100%">
          <BarChart data={funnel} layout="vertical">
            <CartesianGrid stroke={GRID} strokeDasharray="3 3" />
            <XAxis type="number" allowDecimals={false} {...AXIS} />
            <YAxis type="category" dataKey="label" width={90} {...AXIS} />
            <Tooltip contentStyle={TOOLTIP_STYLE} />
            <Bar dataKey="total" name="Leads" fill="#fefa3d" radius={[0, 6, 6, 0]} />
          </BarChart>
        </ResponsiveContainer>
      </ChartCard>
    </>
  )
}
