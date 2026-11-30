import type { ReportRate } from '../../types/report'
import { formatReportMoney } from '../../lib/reports'
import { Card } from '../ui/Card'

interface ReportMetricProps {
  label: string
  value: string | number
  hint?: string
  tone?: 'default' | 'accent' | 'danger'
}

export function ReportMetric({ label, value, hint, tone = 'default' }: ReportMetricProps) {
  return (
    <Card className={tone === 'danger' ? 'border-danger/40' : tone === 'accent' ? 'border-accent/40' : ''}>
      <div role="group" aria-label={label}>
        <p className="text-xs text-muted">{label}</p>
        <p className="mt-1 font-display text-xl font-bold text-ink">{typeof value === 'number' ? formatReportMoney(value) : value}</p>
        {hint && <p className="mt-1 text-xs text-muted">{hint}</p>}
      </div>
    </Card>
  )
}

export function ReportRateMetric({ label, rate }: { label: string; rate: ReportRate }) {
  const rateValue = rate.value
  const conclusive = rate.sufficient && rateValue !== null
  const value = conclusive
    ? `${(rateValue * 100).toLocaleString('pt-BR', { maximumFractionDigits: 1 })}%`
    : rate.denominator === 0 ? 'Sem base de cálculo' : 'Dados insuficientes para conclusão'
  return (
    <ReportMetric
      label={label}
      value={value}
      hint={`${rate.numerator} de ${rate.denominator} registros`}
      tone={conclusive ? 'accent' : 'default'}
    />
  )
}
