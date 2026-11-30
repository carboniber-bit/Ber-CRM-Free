// @vitest-environment jsdom
import type { User } from '@supabase/supabase-js'
import { cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react'
import type { ReactNode } from 'react'
import { MemoryRouter } from 'react-router-dom'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { AuthContext } from '../components/auth/authContext'
import { REPORT_VIEWS, type ReportData, type ReportMeta, type ReportRate, type ReportView } from '../types/report'
import { ReportsPage } from './ReportsPage'

const { loadReportData, getReportFilterOptions, exportReport } = vi.hoisted(() => ({
  loadReportData: vi.fn(), getReportFilterOptions: vi.fn(), exportReport: vi.fn(),
}))
vi.mock('../services/reportService', () => ({ loadReportData, getReportFilterOptions, exportReport }))

vi.mock('recharts', () => {
  function Container({ children }: { children?: ReactNode }) { return <div>{children}</div> }
  function Chart({ data, children }: { data?: unknown; children?: ReactNode }) {
    return <div data-testid="chart" data-rows={JSON.stringify(data ?? [])}>{children}</div>
  }
  function Series({ children }: { children?: ReactNode }) { return <span data-testid="series">{children}</span> }
  function Empty() { return <span /> }
  return {
    ResponsiveContainer: Container, AreaChart: Chart, BarChart: Chart, ComposedChart: Chart, LineChart: Chart,
    Area: Series, Bar: Series, Line: Series, CartesianGrid: Empty, Tooltip: Empty, XAxis: Empty, YAxis: Empty,
  }
})

const USER_A = { id: 'usuario-a-sintetico', email: 'a@exemplo.invalid' } as User
const USER_B = { id: 'usuario-b-sintetico', email: 'b@exemplo.invalid' } as User
const signOut = vi.fn()
const createUrlDescriptor = Object.getOwnPropertyDescriptor(URL, 'createObjectURL')
const revokeUrlDescriptor = Object.getOwnPropertyDescriptor(URL, 'revokeObjectURL')
let anchorClick: ReturnType<typeof vi.spyOn>

function meta(): ReportMeta {
  return {
    generatedAt: '2026-11-26T12:00:00Z', startDate: '2026-11-01', endDate: '2026-11-26',
    startAt: '2026-11-01T03:00:00Z', endAt: '2026-11-27T03:00:00Z',
    filters: { period: 'last_30_days' }, warnings: [],
  }
}
function rate(numerator: number, denominator: number): ReportRate {
  return { numerator, denominator, value: denominator === 0 ? null : numerator / denominator, sufficient: denominator >= 5 }
}
function reports(): Record<ReportView, ReportData> {
  return {
    prospecting: {
      meta: meta(), cohort: { total: 7 },
      events: { contacts: 6, contactedLeads: 5, responses: 2, respondedLeads: 2, conversions: 1 },
      rates: { response: rate(2, 5), conversion: rate(1, 7) },
      series: [
        { bucket: '2026-11-01', label: '01/11', count: 5, numerator: 1, denominator: 5, rate: rate(1, 5) },
        { bucket: '2026-11-02', label: '02/11', count: 2, numerator: 0, denominator: 2, rate: rate(0, 2) },
      ],
      byStatus: [{ key: 'novo', label: 'novo', count: 7 }],
      byNiche: [{ key: 'barbearia', label: 'barbearia', count: 7 }], byCity: [], byService: [],
      ranking: [
        { key: 'barbearia', label: 'barbearia', count: 3, rank: 1 },
        { key: 'pizzaria', label: 'pizzaria', count: 2, rank: 2 },
        { key: 'manicure', label: 'manicure', count: 1, rank: 3 },
        { key: 'cafeteria', label: 'cafeteria', count: 1, rank: 4 },
      ],
    },
    opportunities: {
      meta: meta(), totalLeads: 7, qualified: 4, notProspected: 2,
      instagramWithoutSiteConfirmed: 1, instagramWithoutSiteUnverified: 1,
      estimatedCents: 70000, negotiatedCents: 40000, contractedSnapshotCents: 20000, receivedLedgerCents: 10000,
      conversionRate: rate(1, 7),
      byNiche: [{ key: 'pizzaria', label: 'pizzaria', count: 4 }],
      byNeed: [{ key: 'site', label: 'site', count: 4 }],
      byPriority: [{ key: 'media', label: 'media', count: 4 }],
      byCity: [], byState: [], byService: [], ranking: [],
    },
    clients: {
      meta: meta(), total: 3, active: 2, inactive: 1, inProject: 1, pendingPayment: 1, pendingCents: 10000,
      newInPeriod: 2, conversionsInPeriod: 1, series: [],
      byStatus: [{ key: 'active', label: 'active', count: 2 }],
      byNiche: [{ key: 'manicure', label: 'manicure', count: 2 }], byCity: [], byService: [],
      history: [], historyTruncated: false,
    },
    projects: {
      meta: meta(), total: 2, delayed: 1, averageDurationDays: null, completionRate: rate(1, 2),
      byStatus: [{ key: 'in_development', label: 'in_development', count: 2 }],
      productivity: [], attention: {
        total: 1, delayed: 1, pendingReview: 0, pendingApproval: 0, overdueTasks: 0,
        items: [{ projectId: 'p1', projectName: 'Site da pizzaria', clientName: 'Pizzaria', service: 'Site', status: 'in_development', dueDate: '2026-11-20', reasons: ['Prazo vencido'] }],
        truncated: false,
      },
    },
    financial: {
      meta: meta(), contractedActiveCents: 100000, receivedHistoricalCents: 30000, pendingCents: 70000,
      periodReceiptsCents: 20000, periodRefundsCents: 5000, periodNetReceiptsCents: 15000,
      periodPaidExpensesCents: 4000, pendingExpensesCents: 2000, periodProfitCents: 11000,
      overdueCents: 7000, overdueExpensesCents: 2000,
      cashFlow: [{ label: '01/11', receiptsCents: 20000, expensesCents: 4000, netCents: 16000, balanceCents: 11000 }],
      categories: [], paymentMethods: [], overdue: [], upcoming: [], listsTruncated: false,
    },
    consolidated: {
      meta: meta(), totals: {
        leads: 7, clients: 3, projects: 2, movements: 2, receiptsCents: 20000, refundsCents: 5000,
        paidExpensesCents: 4000, netCents: 11000, leadEstimatedCents: 70000, leadNegotiatedCents: 40000,
        leadContractedSnapshotCents: 20000, contractContractedCents: 100000, projectContractedCents: 50000,
      },
      byPeriod: [], byNiche: [], byCity: [], byService: [], crossBuckets: [],
      crossBucketsTruncated: false, groupsTruncated: false,
    },
  }
}

function pageFor(user: User) {
  return (
    <MemoryRouter>
      <AuthContext.Provider value={{ session: null, user, loading: false, signOut }}>
        <ReportsPage />
      </AuthContext.Provider>
    </MemoryRouter>
  )
}
function deferred<T>() {
  let resolve!: (value: T) => void
  const promise = new Promise<T>((resolvePromise) => { resolve = resolvePromise })
  return { promise, resolve }
}

let consoleError: ReturnType<typeof vi.spyOn>
let consoleWarn: ReturnType<typeof vi.spyOn>
beforeEach(() => {
  loadReportData.mockReset()
  getReportFilterOptions.mockReset()
  exportReport.mockReset()
  getReportFilterOptions.mockResolvedValue({
    cities: ['Santos'], services: ['Site'], citiesTotal: 1, servicesTotal: 1,
    citiesTruncated: false, servicesTruncated: false,
  })
  loadReportData.mockImplementation(async (view: ReportView) => reports()[view])
  Object.defineProperty(URL, 'createObjectURL', { configurable: true, value: vi.fn(() => 'blob:relatorio') })
  Object.defineProperty(URL, 'revokeObjectURL', { configurable: true, value: vi.fn() })
  anchorClick = vi.spyOn(HTMLAnchorElement.prototype, 'click').mockImplementation(() => {})
  consoleError = vi.spyOn(console, 'error')
  consoleWarn = vi.spyOn(console, 'warn')
})
afterEach(() => {
  cleanup()
  expect(consoleError).not.toHaveBeenCalled()
  expect(consoleWarn).not.toHaveBeenCalled()
  consoleError.mockRestore()
  consoleWarn.mockRestore()
  anchorClick.mockRestore()
  if (createUrlDescriptor) Object.defineProperty(URL, 'createObjectURL', createUrlDescriptor)
  else Reflect.deleteProperty(URL, 'createObjectURL')
  if (revokeUrlDescriptor) Object.defineProperty(URL, 'revokeObjectURL', revokeUrlDescriptor)
  else Reflect.deleteProperty(URL, 'revokeObjectURL')
})

describe('ReportsPage', () => {
  it('expõe as seis abas e carrega Prospecção com dados reais mockados', async () => {
    render(pageFor(USER_A))
    expect(screen.getByRole('heading', { name: 'Relatórios' })).toBeTruthy()
    const tabs = screen.getByRole('navigation', { name: 'Visões de relatórios' })
    expect(tabs.querySelectorAll('button')).toHaveLength(6)
    expect(await screen.findByRole('group', { name: 'Coorte de cadastro' })).toBeTruthy()
    expect(loadReportData).toHaveBeenCalledWith('prospecting', { period: 'last_30_days' })
  })

  it('renderiza o indicador principal e os gráficos de cada visão', async () => {
    render(pageFor(USER_A))
    const signatures: Array<[ReportView, string, string]> = [
      ['prospecting', 'Prospecção', 'Coorte de cadastro'],
      ['opportunities', 'Oportunidades', 'Leads no período'],
      ['clients', 'Clientes', 'Total de clientes'],
      ['projects', 'Projetos', 'Total de projetos'],
      ['financial', 'Financeiro', 'Contratado ativo'],
      ['consolidated', 'Consolidado', 'Leads'],
    ]
    for (const [view, tab, metric] of signatures) {
      fireEvent.click(screen.getByRole('button', { name: tab }))
      expect(await screen.findByRole('group', { name: metric })).toBeTruthy()
      expect((await screen.findAllByTestId('chart')).length).toBeGreaterThan(0)
      if (view === 'opportunities') expect(screen.getByText('Conversão da coorte')).toBeTruthy()
      if (view === 'financial') {
        expect(screen.getByText('Contratado ativo versus recebido líquido histórico')).toBeTruthy()
      }
      expect(loadReportData).toHaveBeenLastCalledWith(view, { period: 'last_30_days' })
    }
    expect(REPORT_VIEWS).toHaveLength(6)
  })

  it('apresenta nichos, status, necessidades e prioridades com rótulos pt-BR', async () => {
    render(pageFor(USER_A))
    await screen.findByRole('group', { name: 'Coorte de cadastro' })
    expect(screen.getAllByText('Barbearia').length).toBeGreaterThan(0)
    expect(screen.queryByText('barbearia')).toBeNull()
    expect(screen.getByRole('list')).toBeTruthy()
    expect(screen.getByText('1. Barbearia')).toBeTruthy()

    fireEvent.click(screen.getByRole('button', { name: 'Oportunidades' }))
    await screen.findByRole('group', { name: 'Leads no período' })
    expect(screen.getAllByText('Precisa de site').length).toBeGreaterThan(0)
    expect(screen.getAllByText('Média').length).toBeGreaterThan(0)
    expect(screen.queryByText('site')).toBeNull()

    fireEvent.click(screen.getByRole('button', { name: 'Clientes' }))
    await screen.findByRole('group', { name: 'Total de clientes' })
    expect(screen.getAllByText('Ativo').length).toBeGreaterThan(0)
    expect(screen.queryByText('active')).toBeNull()

    fireEvent.click(screen.getByRole('button', { name: 'Projetos' }))
    await screen.findByRole('group', { name: 'Total de projetos' })
    expect(screen.getAllByText('Em desenvolvimento').length).toBeGreaterThan(0)
    expect(screen.queryByText('in_development')).toBeNull()
  })

  it('suprime percentuais de séries sem amostra suficiente e conserva a base', async () => {
    render(pageFor(USER_A))
    await screen.findByRole('group', { name: 'Coorte de cadastro' })
    expect(screen.getByText('20%')).toBeTruthy()
    expect(screen.queryByText(/^0(?:[.,]0)?%$/)).toBeNull()
    expect(screen.getByText('Dados insuficientes para conclusão: 0 de 2 registros')).toBeTruthy()
  })

  it('renderiza ranking com um grupo quando há pelo menos três registros', async () => {
    const prospecting = reports().prospecting as Extract<ReportData, { cohort: unknown }>
    prospecting.ranking = [{ key: 'barbearia', label: 'barbearia', count: 3, rank: 1 }]
    loadReportData.mockResolvedValueOnce(prospecting)
    render(pageFor(USER_A))
    await screen.findByRole('group', { name: 'Coorte de cadastro' })
    expect(screen.getByRole('list')).toBeTruthy()
    expect(screen.getByText('1. Barbearia')).toBeTruthy()
    expect(screen.queryByText(/ranking exige ao menos 3 registros/)).toBeNull()
  })

  it('informa a quantidade de registros, não de grupos, no ranking insuficiente', async () => {
    const prospecting = reports().prospecting as Extract<ReportData, { cohort: unknown }>
    prospecting.ranking = [{ key: 'barbearia', label: 'barbearia', count: 2, rank: 1 }]
    loadReportData.mockResolvedValueOnce(prospecting)
    render(pageFor(USER_A))
    await screen.findByRole('group', { name: 'Coorte de cadastro' })
    expect(screen.getByText(/ranking exige ao menos 3 registros; há 2/)).toBeTruthy()
    expect(screen.queryByRole('list')).toBeNull()
  })

  it.each([
    ['prospecting', 'Prospecção', 'novo', 'Coorte de cadastro', 'Clientes', 'Total de clientes'],
    ['prospecting', 'Prospecção', 'novo', 'Coorte de cadastro', 'Projetos', 'Total de projetos'],
    ['opportunities', 'Oportunidades', 'negociando', 'Leads no período', 'Clientes', 'Total de clientes'],
    ['opportunities', 'Oportunidades', 'negociando', 'Leads no período', 'Projetos', 'Total de projetos'],
  ] as const)('limpa status de %s ao trocar de visão e não o restaura no retorno', async (
    source, sourceTab, status, sourceMetric, targetTab, targetMetric,
  ) => {
    render(pageFor(USER_A))
    fireEvent.click(screen.getByRole('button', { name: sourceTab }))
    await screen.findByRole('group', { name: sourceMetric })
    fireEvent.change(screen.getByLabelText('Status'), { target: { value: status } })
    await waitFor(() => expect(loadReportData).toHaveBeenLastCalledWith(
      source, { period: 'last_30_days', status },
    ))

    fireEvent.click(screen.getByRole('button', { name: targetTab }))
    await screen.findByRole('group', { name: targetMetric })
    const incompatibleStatus = screen.getByLabelText('Status') as HTMLSelectElement
    expect(incompatibleStatus.value).toBe('')
    expect(incompatibleStatus.disabled).toBe(false)
    expect(loadReportData).toHaveBeenLastCalledWith(targetTab === 'Clientes' ? 'clients' : 'projects', {
      period: 'last_30_days',
    })

    fireEvent.click(screen.getByRole('button', { name: sourceTab }))
    await screen.findByRole('group', { name: sourceMetric })
    expect((screen.getByLabelText('Status') as HTMLSelectElement).value).toBe('')
    expect(loadReportData).toHaveBeenLastCalledWith(source, { period: 'last_30_days' })
  })

  it('aplica o mesmo filtro à visão e à exportação e remove status inaplicável', async () => {
    exportReport.mockResolvedValue({
      csv: '\uFEFFNome;Valor\r\nLead;1,00\r\n',
      fileName: 'ber-relatorio-receipts-2026-11-20-a-2026-11-26.csv', total: 1,
    })
    render(pageFor(USER_A))
    await screen.findByRole('group', { name: 'Coorte de cadastro' })
    fireEvent.change(screen.getByLabelText('Cidade'), { target: { value: 'Santos' } })
    await waitFor(() => expect(loadReportData).toHaveBeenLastCalledWith(
      'prospecting', { period: 'last_30_days', city: 'Santos' },
    ))

    fireEvent.click(screen.getByRole('button', { name: 'Financeiro' }))
    await screen.findByRole('group', { name: 'Contratado ativo' })
    expect((screen.getByLabelText('Status') as HTMLSelectElement).disabled).toBe(true)
    expect(loadReportData).toHaveBeenLastCalledWith('financial', { period: 'last_30_days', city: 'Santos' })
    fireEvent.click(screen.getByRole('button', { name: 'Exportar CSV' }))
    expect(exportReport).toHaveBeenCalledWith(
      'receipts', { period: 'last_30_days', city: 'Santos' }, expect.any(Function),
    )
    await waitFor(() => expect(anchorClick).toHaveBeenCalledTimes(1))
  })

  it('mostra loading antes do módulo lazy e só publica o snapshot após a resposta', async () => {
    const request = deferred<ReportData>()
    loadReportData.mockReturnValue(request.promise)
    render(pageFor(USER_A))
    expect(screen.getAllByRole('status').some((node) => node.textContent?.includes('Carregando relatório'))).toBe(true)
    expect(screen.queryAllByTestId('chart')).toHaveLength(0)

    request.resolve(reports().prospecting)
    expect(await screen.findByRole('group', { name: 'Coorte de cadastro' })).toBeTruthy()
    expect((await screen.findAllByTestId('chart')).length).toBeGreaterThan(0)
  })

  it('distingue relatório vazio de erro e permite retry', async () => {
    const empty = reports().prospecting as Extract<ReportData, { cohort: unknown }>
    loadReportData.mockResolvedValueOnce({
      ...empty, cohort: { total: 0 },
      events: { contacts: 0, contactedLeads: 0, responses: 0, respondedLeads: 0, conversions: 0 },
    })
    render(pageFor(USER_A))
    expect(await screen.findByRole('heading', { name: 'Nenhum dado no recorte' })).toBeTruthy()
    expect(screen.queryByRole('alert')).toBeNull()

    loadReportData.mockRejectedValueOnce(new Error('Falha ao consultar.'))
    fireEvent.click(screen.getByRole('button', { name: 'Atualizar' }))
    expect((await screen.findByRole('alert')).textContent).toContain('Falha ao consultar')
    fireEvent.click(screen.getByRole('button', { name: 'Tentar novamente' }))
    expect(await screen.findByRole('group', { name: 'Coorte de cadastro' })).toBeTruthy()
    expect(screen.queryByRole('alert')).toBeNull()
  })

  it('falha das opções não bloqueia o relatório e oferece retry próprio', async () => {
    getReportFilterOptions.mockRejectedValueOnce(new Error('Opções indisponíveis.'))
    render(pageFor(USER_A))
    expect(await screen.findByRole('group', { name: 'Coorte de cadastro' })).toBeTruthy()
    const alert = screen.getByRole('alert')
    expect(alert.textContent).toContain('Opções indisponíveis')
    fireEvent.click(screen.getByRole('button', { name: 'Recarregar opções' }))
    await waitFor(() => expect(getReportFilterOptions).toHaveBeenCalledTimes(2))
    expect(screen.queryByRole('alert')).toBeNull()
    expect(screen.getByRole('option', { name: 'Santos' })).toBeTruthy()
  })

  it('remove o snapshot do owner anterior quando a autenticação muda', async () => {
    const second = deferred<ReportData>()
    loadReportData.mockResolvedValueOnce(reports().prospecting).mockReturnValueOnce(second.promise)
    const utils = render(pageFor(USER_A))
    await screen.findByRole('group', { name: 'Coorte de cadastro' })

    utils.rerender(pageFor(USER_B))
    expect(screen.queryByRole('group', { name: 'Coorte de cadastro' })).toBeNull()
    expect(screen.getAllByRole('status').some((node) => node.textContent?.includes('Carregando relatório'))).toBe(true)
    const next = reports().prospecting as Extract<ReportData, { cohort: unknown }>
    second.resolve({ ...next, cohort: { total: 1 } })
    await waitFor(() => expect(screen.getByRole('group', { name: 'Coorte de cadastro' }).textContent).toContain('1'))
  })
})
