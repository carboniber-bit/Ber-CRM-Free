// @vitest-environment jsdom
import type { ReactNode } from 'react'
import { cleanup, render, screen, within } from '@testing-library/react'
import { afterEach, describe, expect, it, vi } from 'vitest'
import type { FinancialSummary } from '../../types/finance'

interface ChartProps {
  children?: ReactNode
  data?: unknown
}

function Chart({ children, data }: ChartProps) {
  return <svg data-testid="chart" data-rows={JSON.stringify(data ?? [])}>{children}</svg>
}

vi.mock('recharts', () => ({
  ResponsiveContainer: ({ children }: { children: ReactNode }) => <div>{children}</div>,
  AreaChart: Chart,
  LineChart: Chart,
  BarChart: Chart,
  PieChart: Chart,
  CartesianGrid: () => null, XAxis: () => null, YAxis: () => null, Tooltip: () => null,
  Legend: () => null, Area: () => null, Line: () => null, Bar: () => null, Pie: () => null, Cell: () => null,
}))
import { FinancialCharts } from './FinancialCharts'

const summary: FinancialSummary = {
  contractedCents: 0, receivedHistoricalCents: 0, pendingCents: 0,
  periodReceiptsCents: 0, periodExpensesCents: 0, periodProfitCents: 0,
  overdueCents: 0, overdue: [], upcoming: [],
}
afterEach(cleanup)

function card(title: string): HTMLElement {
  return screen.getByRole('heading', { name: title }).parentElement!.parentElement! as HTMLElement
}

function tableRows(title: string): string[][] {
  return within(screen.getByRole('table', { name: title })).getAllByRole('row').slice(1)
    .map((row) => within(row).getAllByRole('cell').map((cell) => cell.textContent ?? ''))
}

function chartRows(title: string): Array<Record<string, unknown>> {
  return JSON.parse(within(card(title)).getByTestId('chart').getAttribute('data-rows') ?? '[]') as Array<Record<string, unknown>>
}

describe('FinancialCharts', () => {
  it('exibe estado vazio específico para cada gráfico sem inventar dados', () => {
    render(<FinancialCharts summary={summary} cashFlow={[]} monthlyFlow={[]} categoryTotals={[]} />)
    expect(screen.getByText('Sem movimentos mensais no período.').textContent).toBe('Sem movimentos mensais no período.')
    expect(screen.getByText('Sem valores contratados ou recebidos.').textContent).toBe('Sem valores contratados ou recebidos.')
    expect(screen.getByText('Sem despesas pagas por categoria.').textContent).toBe('Sem despesas pagas por categoria.')
    expect(screen.getByText('Sem pagamentos pendentes.').textContent).toBe('Sem pagamentos pendentes.')
    expect(screen.getByText('Sem buckets no período selecionado.').textContent).toBe('Sem buckets no período selecionado.')
    expect(screen.queryByRole('table')).toBeNull()
  })

  it('usa dados reais quando existem movimentos e vencimentos', () => {
    render(<FinancialCharts
      summary={{ ...summary, contractedCents: 100000, receivedHistoricalCents: 30000,
        upcoming: [{ contract_id: 'c1', client_id: 'client-1', description: 'Parcela 1', due_date: '2026-12-01', amount_cents: 70000 }] }}
      cashFlow={[{ label: '2026-11-01', receiptsCents: 30000, expensesCents: 12000, netCents: 18000, balanceCents: 18000 }]}
      monthlyFlow={[{ label: '2026-11-01', receiptsCents: 30000, expensesCents: 12000, netCents: 18000, balanceCents: 18000 }]}
      categoryTotals={[{ categoryId: null, name: 'Sem categoria', amountCents: 12000 }]}
    />)
    expect(screen.queryByText('Sem movimentos mensais no período.')).toBeNull()
    expect(screen.queryByText('Sem pagamentos pendentes.')).toBeNull()
    expect(screen.getByRole('heading', { name: 'Pagamentos pendentes' })).not.toBeNull()
    expect(screen.getAllByRole('table')).toHaveLength(5)
  })

  it('oferece alternativa sr-only com os mesmos valores reais de todos os gráficos', () => {
    render(<FinancialCharts
      summary={{
        ...summary,
        contractedCents: 100000,
        receivedHistoricalCents: 30000,
        overdue: [{ contract_id: 'c1', client_id: 'client-1', description: '', due_date: '2026-11-20', amount_cents: 10000 }],
        upcoming: [{ contract_id: 'c2', client_id: 'client-2', description: 'Parcela 2', due_date: '2026-12-01', amount_cents: 70000 }],
      }}
      cashFlow={[{ label: '2026-11-01', receiptsCents: 100000, expensesCents: 20000, netCents: 65000, balanceCents: 80000 }]}
      monthlyFlow={[
        { label: '2026-11-01', receiptsCents: 100000, expensesCents: 20000, netCents: 65000, balanceCents: 80000 },
        { label: '2026-12-01', receiptsCents: 50000, expensesCents: 10000, netCents: 40000, balanceCents: 120000 },
      ]}
      categoryTotals={[
        { categoryId: null, name: 'Sem categoria', amountCents: 12000 },
        { categoryId: 'cat-1', name: 'Ferramentas', amountCents: 8000 },
      ]}
    />)

    expect(tableRows('Receitas, despesas e lucro por mês')).toEqual([
      ['2026-11', 'R$ 1.000,00', 'R$ 200,00', 'R$ 650,00'],
      ['2026-12', 'R$ 500,00', 'R$ 100,00', 'R$ 400,00'],
    ])
    expect(tableRows('Contratado versus recebido')).toEqual([
      ['Contratado ativo', 'R$ 1.000,00'],
      ['Recebido líquido histórico', 'R$ 300,00'],
    ])
    expect(tableRows('Despesas por categoria')).toEqual([
      ['Sem categoria', 'R$ 120,00'],
      ['Ferramentas', 'R$ 80,00'],
    ])
    expect(tableRows('Pagamentos pendentes')).toEqual([
      ['Vencimento 1', '2026-11-20', 'R$ 100,00'],
      ['Parcela 2', '2026-12-01', 'R$ 700,00'],
    ])
    expect(tableRows('Saldo acumulado do período')).toEqual([
      ['2026-11-01', 'R$ 800,00', 'R$ 650,00'],
    ])

    for (const title of [
      'Receitas, despesas e lucro por mês', 'Contratado versus recebido',
      'Despesas por categoria', 'Pagamentos pendentes', 'Saldo acumulado do período',
    ]) {
      expect(screen.getByRole('table', { name: title }).classList.contains('sr-only')).toBe(true)
    }
  })

  it('usa netCents como lucro mensal e mantém caixa e mensal como séries independentes', () => {
    render(<FinancialCharts
      summary={{ ...summary, contractedCents: 100000, receivedHistoricalCents: 30000 }}
      cashFlow={[{ label: '2026-11-25', receiptsCents: 100000, expensesCents: 20000, netCents: 65000, balanceCents: 80000 }]}
      monthlyFlow={[{ label: '2026-11-01', receiptsCents: 100000, expensesCents: 20000, netCents: 65000, balanceCents: 120000 }]}
      categoryTotals={[]}
    />)

    expect(chartRows('Receitas, despesas e lucro por mês')).toEqual([
      { label: '2026-11', receipts: 100000, expenses: 20000, profit: 65000 },
    ])
    expect(chartRows('Saldo acumulado do período')).toEqual([
      { label: '2026-11-25', balance: 80000, net: 65000 },
    ])
  })
})
