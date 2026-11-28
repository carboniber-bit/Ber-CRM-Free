import {
  Area, AreaChart, Bar, BarChart, CartesianGrid, Cell, Line, LineChart, Pie, PieChart,
  ResponsiveContainer, Tooltip, XAxis, YAxis,
} from 'recharts'
import { Card } from '../ui/Card'
import { ChartCard } from '../dashboard/ChartCard'
import { formatMoney } from '../../lib/money'
import type { CashFlowBucket, ExpenseCategoryTotal, FinancialSummary } from '../../types/finance'

export interface FinancialChartsProps {
  summary: FinancialSummary
  cashFlow: CashFlowBucket[]
  monthlyFlow: CashFlowBucket[]
  categoryTotals: ExpenseCategoryTotal[]
}

const axis = { stroke: '#a3a3a3', fontSize: 11 }
const tooltipStyle = { backgroundColor: '#1e1e1e', border: '1px solid #2a2a2a', borderRadius: 12, color: '#fff', fontSize: 12 }
const colors = ['#00e091', '#6db5ff', '#fefa3d', '#ff5de7', '#ff7a7a', '#a3a3a3']

function formatMoneyText(value: number): string {
  return formatMoney(value).replace(/\u00a0/g, ' ')
}

const moneyTick = (value: unknown) => formatMoneyText(Number(value ?? 0))
const moneyTooltip = (value: unknown) => formatMoneyText(Number(value ?? 0))

function EmptyChart({ children }: { children: string }) {
  return <div className="flex h-full items-center justify-center rounded-xl border border-dashed border-line px-4 text-center text-sm text-muted">{children}</div>
}

export function FinancialCharts({ summary, cashFlow, monthlyFlow, categoryTotals }: FinancialChartsProps) {
  const monthlyData = monthlyFlow.map((bucket) => ({
    label: bucket.label.slice(0, 7), receipts: bucket.receiptsCents,
    expenses: bucket.expensesCents, profit: bucket.netCents,
  }))
  const contractedData = [
    { name: 'Contratado ativo', value: summary.contractedCents },
    { name: 'Recebido líquido histórico', value: summary.receivedHistoricalCents },
  ]
  const categoryData = categoryTotals.map((category) => ({ name: category.name, value: category.amountCents }))
  const pendingData = [...summary.overdue, ...summary.upcoming].map((item, index) => ({
    name: item.description || `Vencimento ${index + 1}`, dueDate: item.due_date, value: item.amount_cents,
  }))
  const flowData = cashFlow.map((bucket) => ({
    label: bucket.label, balance: bucket.balanceCents, net: bucket.netCents,
  }))
  const hasContractedData = contractedData.some((item) => item.value !== 0)

  return <div className="grid gap-4 xl:grid-cols-2">
    <Card title="Receitas, despesas e lucro por mês">
      {!monthlyData.length ? <EmptyChart>Sem movimentos mensais no período.</EmptyChart> : <>
        <div className="h-56" aria-hidden="true"><ResponsiveContainer width="100%" height="100%">
          <LineChart data={monthlyData}><CartesianGrid stroke="#2a2a2a" vertical={false} /><XAxis dataKey="label" tick={axis} /><YAxis tick={axis} tickFormatter={moneyTick} /><Tooltip contentStyle={tooltipStyle} formatter={moneyTooltip} />
            <Line type="monotone" dataKey="receipts" name="Receitas" stroke="#00e091" strokeWidth={2} />
            <Line type="monotone" dataKey="expenses" name="Despesas" stroke="#ff7a7a" strokeWidth={2} />
            <Line type="monotone" dataKey="profit" name="Lucro" stroke="#fefa3d" strokeWidth={2} />
          </LineChart>
        </ResponsiveContainer></div>
        <table aria-label="Receitas, despesas e lucro por mês" className="sr-only">
          <thead><tr><th scope="col">Mês</th><th scope="col">Recebimentos</th><th scope="col">Despesas</th><th scope="col">Lucro</th></tr></thead>
          <tbody>{monthlyData.map((item) => <tr key={item.label}><td>{item.label}</td><td>{formatMoneyText(item.receipts)}</td><td>{formatMoneyText(item.expenses)}</td><td>{formatMoneyText(item.profit)}</td></tr>)}</tbody>
        </table>
      </>}
    </Card>
    <Card title="Contratado versus recebido">
      {!hasContractedData ? <EmptyChart>Sem valores contratados ou recebidos.</EmptyChart> : <>
        <div className="h-56" aria-hidden="true"><ResponsiveContainer width="100%" height="100%">
          <BarChart data={contractedData}><CartesianGrid stroke="#2a2a2a" vertical={false} /><XAxis dataKey="name" tick={axis} /><YAxis tick={axis} tickFormatter={moneyTick} /><Tooltip contentStyle={tooltipStyle} formatter={moneyTooltip} />
            <Bar dataKey="value" name="Valor" fill="#00e091" radius={[8, 8, 0, 0]} />
          </BarChart>
        </ResponsiveContainer></div>
        <table aria-label="Contratado versus recebido" className="sr-only">
          <thead><tr><th scope="col">Indicador</th><th scope="col">Valor</th></tr></thead>
          <tbody>{contractedData.map((item) => <tr key={item.name}><td>{item.name}</td><td>{formatMoneyText(item.value)}</td></tr>)}</tbody>
        </table>
      </>}
    </Card>
    <Card title="Despesas por categoria">
      {!categoryData.length ? <EmptyChart>Sem despesas pagas por categoria.</EmptyChart> : <>
        <div className="h-56" aria-hidden="true"><ResponsiveContainer width="100%" height="100%">
          <PieChart><Pie data={categoryData} dataKey="value" nameKey="name" cx="50%" cy="50%" outerRadius={80} label={({ value }) => moneyTooltip(value)}>
            {categoryData.map((entry, index) => <Cell key={`${entry.name}-${index}`} fill={colors[index % colors.length]} />)}
          </Pie><Tooltip contentStyle={tooltipStyle} formatter={moneyTooltip} /></PieChart>
        </ResponsiveContainer></div>
        <table aria-label="Despesas por categoria" className="sr-only">
          <thead><tr><th scope="col">Categoria</th><th scope="col">Valor</th></tr></thead>
          <tbody>{categoryData.map((item, index) => <tr key={`${item.name}-${index}`}><td>{item.name}</td><td>{formatMoneyText(item.value)}</td></tr>)}</tbody>
        </table>
      </>}
    </Card>
    <Card title="Pagamentos pendentes">
      {!pendingData.length ? <EmptyChart>Sem pagamentos pendentes.</EmptyChart> : <>
        <div className="h-56" aria-hidden="true"><ResponsiveContainer width="100%" height="100%">
          <BarChart data={pendingData} layout="vertical" margin={{ left: 24 }}><CartesianGrid stroke="#2a2a2a" horizontal={false} /><XAxis type="number" tick={axis} tickFormatter={moneyTick} /><YAxis type="category" dataKey="name" tick={axis} width={110} /><Tooltip contentStyle={tooltipStyle} formatter={moneyTooltip} />
            <Bar dataKey="value" name="Pendente" fill="#6db5ff" radius={[0, 8, 8, 0]} />
          </BarChart>
        </ResponsiveContainer></div>
        <table aria-label="Pagamentos pendentes" className="sr-only">
          <thead><tr><th scope="col">Vencimento</th><th scope="col">Data</th><th scope="col">Valor</th></tr></thead>
          <tbody>{pendingData.map((item, index) => <tr key={`${item.name}-${item.dueDate}-${index}`}><td>{item.name}</td><td>{item.dueDate}</td><td>{formatMoneyText(item.value)}</td></tr>)}</tbody>
        </table>
      </>}
    </Card>
    <div className="xl:col-span-2"><ChartCard title="Saldo acumulado do período">
      {!flowData.length ? <EmptyChart>Sem buckets no período selecionado.</EmptyChart> : <>
        <div className="h-full" aria-hidden="true"><ResponsiveContainer width="100%" height="100%">
          <AreaChart data={flowData}><defs><linearGradient id="finance-balance" x1="0" y1="0" x2="0" y2="1"><stop offset="5%" stopColor="#00e091" stopOpacity={0.35} /><stop offset="95%" stopColor="#00e091" stopOpacity={0} /></linearGradient></defs>
            <CartesianGrid stroke="#2a2a2a" vertical={false} /><XAxis dataKey="label" tick={axis} /><YAxis tick={axis} tickFormatter={moneyTick} /><Tooltip contentStyle={tooltipStyle} formatter={moneyTooltip} />
            <Area type="monotone" dataKey="balance" name="Saldo acumulado" stroke="#00e091" fill="url(#finance-balance)" />
          </AreaChart>
        </ResponsiveContainer></div>
        <table aria-label="Saldo acumulado do período" className="sr-only">
          <thead><tr><th scope="col">Período</th><th scope="col">Saldo acumulado</th><th scope="col">Resultado do período</th></tr></thead>
          <tbody>{flowData.map((item) => <tr key={item.label}><td>{item.label}</td><td>{formatMoneyText(item.balance)}</td><td>{formatMoneyText(item.net)}</td></tr>)}</tbody>
        </table>
      </>}
    </ChartCard></div>
  </div>
}
