import { beforeEach, describe, expect, it, vi } from 'vitest'
import { MAX_MONEY_CENTS } from '../lib/money'
import { REPORT_VIEWS, type ReportView } from '../types/report'
import { exportReport, getReportFilterOptions, loadReportData } from './reportService'

const { rpc } = vi.hoisted(() => ({
  rpc: vi.fn<(name: string, params: Record<string, unknown>) => Promise<{ data: unknown; error: { message: string } | null }>>(),
}))

vi.mock('../lib/db', async (importOriginal) => {
  const actual = await importOriginal<typeof import('../lib/db')>()
  return { ...actual, requireSupabase: () => ({ rpc }) }
})

const meta = {
  generated_at: '2026-11-26T12:00:00Z', start_date: '2026-11-25', end_date: '2026-11-25',
  start_at: '2026-11-25T03:00:00Z', end_at: '2026-11-26T03:00:00Z',
  filters: { period: null, niche: null, city: null, status: null, service: null }, warnings: [],
}

const periodFilters = {
  period: 'custom' as const, startDate: '2026-11-25', endDate: '2026-11-25',
}

function leadRow(id: string, name: string, createdAt: string) {
  return {
    id, name, niche: null, city: null, state: null, status: 'novo', offered_service: null,
    created_at: createdAt, updated_at: createdAt, estimated_value: 0, negotiated_value: 0,
    contracted_value: 0, needs: 'site', priority: 'baixa', has_website: 'unverified', has_instagram: 'unverified',
    linked_client_id: null, converted_at: null, eligible: 1,
  }
}

function consolidatedRow() {
  return {
    bucket: '2026-11-25T00:00:00', niche: 'Todos', city: 'Todas', service: 'Todos',
    leads: 0, clients: 0, projects: 0, movements: 0, receipts_cents: 0, refunds_cents: 0,
    paid_expenses_cents: 0, lead_estimated_cents: 0, lead_negotiated_cents: 0,
    lead_contracted_cents: 0, contract_contracted_cents: 0, project_contracted_cents: 0,
  }
}

function prospectingPayload() {
  return {
    meta,
    cohort: { total: 0 },
    events: { contacts: 0, contactedLeads: 0, responses: 0, respondedLeads: 0, conversions: 0 },
    rates: {
      response: { numerator: 0, denominator: 0, value: null, sufficient: false },
      conversion: { numerator: 0, denominator: 0, value: null, sufficient: false },
    },
    series: [], byStatus: [], byNiche: [], byCity: [], byService: [], ranking: [],
  }
}

const zeroRate = { numerator: 0, denominator: 0, value: null, sufficient: false }

function consolidatedPayload() {
  return {
    meta,
    totals: {
      leads: 0, clients: 0, projects: 0, movements: 0, receiptsCents: 0, refundsCents: 0,
      paidExpensesCents: 0, netCents: 0, leadEstimatedCents: 0, leadNegotiatedCents: 0,
      leadContractedSnapshotCents: 0, contractContractedCents: 0, projectContractedCents: 0,
    },
    byPeriod: [], byNiche: [], byCity: [], byService: [], crossBuckets: [],
    crossBucketsTruncated: false, groupsTruncated: false,
  }
}

function payloadFor(view: ReportView) {
  switch (view) {
    case 'prospecting': return prospectingPayload()
    case 'opportunities': return {
      meta, totalLeads: 0, qualified: 0, notProspected: 0,
      instagramWithoutSiteConfirmed: 0, instagramWithoutSiteUnverified: 0,
      estimatedCents: 0, negotiatedCents: 0, contractedSnapshotCents: 0, receivedLedgerCents: 0,
      conversionRate: zeroRate, byNiche: [], byNeed: [], byPriority: [], byCity: [], byState: [],
      byService: [], ranking: [],
    }
    case 'clients': return {
      meta, total: 0, active: 0, inactive: 0, inProject: 0, pendingPayment: 0, pendingCents: 0,
      newInPeriod: 0, conversionsInPeriod: 0, series: [], byStatus: [], byNiche: [], byCity: [],
      byService: [], history: [], historyTruncated: false,
    }
    case 'projects': return {
      meta, total: 0, delayed: 0, averageDurationDays: null, completionRate: zeroRate,
      byStatus: [], productivity: [],
      attention: { total: 0, delayed: 0, pendingReview: 0, pendingApproval: 0, overdueTasks: 0, items: [], truncated: false },
    }
    case 'financial': return {
      meta, contractedActiveCents: 0, receivedHistoricalCents: 0, pendingCents: 0,
      periodReceiptsCents: 0, periodRefundsCents: 0, periodNetReceiptsCents: 0,
      periodPaidExpensesCents: 0, pendingExpensesCents: 0, periodProfitCents: 0,
      overdueCents: 0, overdueExpensesCents: 0, cashFlow: [], categories: [], paymentMethods: [],
      overdue: [], upcoming: [], listsTruncated: false,
    }
    case 'consolidated': return consolidatedPayload()
  }
}

function unsafePayload(view: ReportView) {
  const unsafe = Number.MAX_SAFE_INTEGER + 1
  switch (view) {
    case 'prospecting': return {
      ...prospectingPayload(),
      series: [{ bucket: '2026-11-25T00:00:00', label: '25/11/2026', count: 1, amountCents: unsafe }],
    }
    case 'opportunities': return { ...payloadFor(view), estimatedCents: unsafe }
    case 'clients': return { ...payloadFor(view), pendingCents: unsafe }
    case 'projects': return {
      ...payloadFor(view), byStatus: [{ key: 'completed', label: 'Concluído', count: 1, amountCents: unsafe }],
    }
    case 'financial': return { ...payloadFor(view), contractedActiveCents: unsafe }
    case 'consolidated': return {
      ...consolidatedPayload(), totals: { ...consolidatedPayload().totals, receiptsCents: unsafe },
    }
  }
}

function malformedPayload(view: ReportView) {
  switch (view) {
    case 'prospecting': return { ...prospectingPayload(), cohort: {} }
    case 'opportunities': return { ...payloadFor(view), totalLeads: 'zero' }
    case 'clients': return { ...payloadFor(view), history: [{}] }
    case 'projects': return { ...payloadFor(view), attention: {} }
    case 'financial': return { ...payloadFor(view), cashFlow: [{}] }
    case 'consolidated': return { ...payloadFor(view), totals: {} }
  }
}

beforeEach(() => {
  rpc.mockReset()
})

describe('reportService', () => {
  it('resolve São Paulo e chama a RPC com fim exclusivo e filtros normalizados', async () => {
    rpc.mockResolvedValue({
      data: {
        ...prospectingPayload(),
        meta: { ...meta, filters: { ...meta.filters, city: 'São Paulo' } },
      },
      error: null,
    })
    const result = await loadReportData('prospecting', {
      period: 'custom', startDate: '2026-11-25', endDate: '2026-11-25', city: ' São Paulo ',
    }, new Date('2026-11-26T12:00:00Z'))

    expect(rpc).toHaveBeenCalledWith('get_report_prospecting', {
      p_start: '2026-11-25T03:00:00.000Z', p_end: '2026-11-26T03:00:00.000Z',
      p_niche: null, p_city: 'São Paulo', p_status: null, p_service: null,
    })
    expect(result.meta).toMatchObject({
      startDate: '2026-11-25', endDate: '2026-11-25',
      filters: { period: 'custom', startDate: '2026-11-25', endDate: '2026-11-25', city: 'São Paulo' },
    })
  })

  it.each(REPORT_VIEWS)('valida o payload mínimo da visão %s', async (view) => {
    rpc.mockResolvedValue({ data: payloadFor(view), error: null })
    await expect(loadReportData(view, periodFilters)).resolves.toMatchObject({ meta: { startDate: expect.any(String) } })
  })

  it.each(REPORT_VIEWS)('rejeita payload malformado na visão %s', async (view) => {
    rpc.mockResolvedValue({ data: malformedPayload(view), error: null })
    await expect(loadReportData(view, periodFilters)).rejects.toThrow(/Payload inválido|Inteiro inválido/)
  })

  it.each(REPORT_VIEWS)('rejeita centavos inseguros na visão %s', async (view) => {
    rpc.mockResolvedValue({ data: unsafePayload(view), error: null })
    await expect(loadReportData(view, periodFilters)).rejects.toThrow(/Centavos inseguros/)
  })

  it('aceita agregação bigint como string no limite seguro', async () => {
    rpc.mockResolvedValue({
      data: {
        ...consolidatedPayload(),
        totals: { ...consolidatedPayload().totals, receiptsCents: String(Number.MAX_SAFE_INTEGER) },
      },
      error: null,
    })
    await expect(loadReportData('consolidated', periodFilters)).resolves.toMatchObject({
      totals: { receiptsCents: Number.MAX_SAFE_INTEGER },
    })
  })

  it('rejeita meta sem os campos de período e filtros do servidor', async () => {
    const brokenMeta: Record<string, unknown> = { ...meta }
    delete brokenMeta.start_date
    rpc.mockResolvedValue({ data: { ...prospectingPayload(), meta: brokenMeta }, error: null })
    await expect(loadReportData('prospecting', periodFilters)).rejects.toThrow(/meta\.start_date/)

    const brokenFilters: Record<string, unknown> = { ...meta, filters: null }
    rpc.mockResolvedValue({ data: { ...prospectingPayload(), meta: brokenFilters }, error: null })
    await expect(loadReportData('prospecting', periodFilters)).rejects.toThrow(/meta\.filters/)
  })

  it('rejeita meta de período ou filtros divergente do pedido', async () => {
    rpc.mockResolvedValue({
      data: { ...prospectingPayload(), meta: { ...meta, end_at: '2026-11-26T04:00:00Z' } },
      error: null,
    })
    await expect(loadReportData('prospecting', periodFilters)).rejects.toThrow(/Meta de período divergente/)

    rpc.mockResolvedValue({
      data: {
        ...prospectingPayload(),
        meta: { ...meta, filters: { ...meta.filters, city: 'São Paulo' } },
      },
      error: null,
    })
    await expect(loadReportData('prospecting', periodFilters)).rejects.toThrow(/Meta de filtros divergente/)
  })

  it.each([
    ['financial', 'active'],
    ['clients', 'novo'],
    ['opportunities', 'active'],
    ['prospecting', 'desconhecido'],
  ] as const)('rejeita status inválido ou inaplicável em %s antes da RPC', async (view, status) => {
    await expect(loadReportData(view, { ...periodFilters, status })).rejects.toThrow(/Status inválido/)
    expect(rpc).not.toHaveBeenCalled()
  })

  it('rejeita status inaplicável também na exportação', async () => {
    await expect(exportReport('receipts', { ...periodFilters, status: 'active' })).rejects.toThrow(/Status inválido/)
    expect(rpc).not.toHaveBeenCalled()
  })

  it('rejeita campo nullable ausente em item de atenção', async () => {
    rpc.mockResolvedValue({
      data: {
        ...payloadFor('projects'),
        attention: {
          total: 1, delayed: 0, pendingReview: 0, pendingApproval: 0, overdueTasks: 0, truncated: false,
          items: [{ projectId: 'p1', projectName: 'Projeto', clientName: 'Cliente', service: 'Site', status: 'planning', reasons: [] }],
        },
      },
      error: null,
    })
    await expect(loadReportData('projects', periodFilters)).rejects.toThrow(/dueDate/)
  })

  it('aceita buckets locais em todos os grupos consolidados e rejeita sentinela, fuso ou data impossível', async () => {
    const bucket = {
      bucket: '2026-11-25T00:00:00', niche: 'Todos', city: 'Todas', service: 'Todos',
      leads: 0, clients: 0, projects: 0, movements: 0, receiptsCents: 0, refundsCents: 0,
      paidExpensesCents: 0, leadEstimatedCents: 0, leadNegotiatedCents: 0,
      leadContractedSnapshotCents: 0, contractContractedCents: 0, projectContractedCents: 0,
    }
    const payload = {
      ...consolidatedPayload(),
      byPeriod: [{ ...bucket }],
      byNiche: [{ ...bucket, niche: 'barbearia' }],
      byCity: [{ ...bucket, city: 'São Paulo' }],
      byService: [{ ...bucket, service: 'Site' }],
      crossBuckets: [{ ...bucket, niche: 'barbearia', city: 'São Paulo', service: 'Site' }],
    }
    const filters = periodFilters
    rpc.mockResolvedValue({ data: payload, error: null })
    const result = await loadReportData('consolidated', filters)
    expect(result).toMatchObject({
      byPeriod: [{ bucket: '2026-11-25T00:00:00' }],
      byNiche: [{ bucket: '2026-11-25T00:00:00', niche: 'barbearia' }],
      byCity: [{ bucket: '2026-11-25T00:00:00', city: 'São Paulo' }],
      byService: [{ bucket: '2026-11-25T00:00:00', service: 'Site' }],
      crossBuckets: [{ bucket: '2026-11-25T00:00:00', niche: 'barbearia', city: 'São Paulo', service: 'Site' }],
    })

    for (const field of ['byNiche', 'byCity', 'byService'] as const) {
      rpc.mockResolvedValue({ data: { ...payload, [field]: [{ ...bucket, bucket: 'Todos' }] }, error: null })
      await expect(loadReportData('consolidated', filters)).rejects.toThrow(/Bucket local inválido/)
    }
    rpc.mockResolvedValue({ data: {
      ...payload, crossBuckets: [{ ...bucket, bucket: '2026-11-20T00:00:00Z' }],
    }, error: null })
    await expect(loadReportData('consolidated', filters)).rejects.toThrow(/Bucket local inválido/)

    rpc.mockResolvedValue({ data: {
      ...payload, byPeriod: [{ ...bucket, bucket: '2026-02-30T00:00:00' }],
    }, error: null })
    await expect(loadReportData('consolidated', filters)).rejects.toThrow(/Bucket local inválido/)
  })

  it('rejeita taxa com valor diferente da contagem e amostra insuficiente incoerente', async () => {
    const malformed = {
      ...prospectingPayload(),
      rates: { ...prospectingPayload().rates, response: { numerator: 1, denominator: 4, value: 0.9, sufficient: false } },
    }
    rpc.mockResolvedValue({ data: malformed, error: null })
    await expect(loadReportData('prospecting', periodFilters)).rejects.toThrow(/Taxa divergente/)

    const badSample = {
      ...prospectingPayload(),
      rates: { ...prospectingPayload().rates, response: { numerator: 1, denominator: 5, value: 0.2, sufficient: false } },
    }
    rpc.mockResolvedValue({ data: badSample, error: null })
    await expect(loadReportData('prospecting', periodFilters)).rejects.toThrow(/Amostra inválida/)
  })

  it('carrega cidades e serviços reais com totais e truncagem', async () => {
    rpc.mockResolvedValue({ data: {
      cities: ['Santos', 'São Paulo'], services: ['Site'], citiesTotal: 2, servicesTotal: 1,
      citiesTruncated: false, servicesTruncated: false,
    }, error: null })
    await expect(getReportFilterOptions()).resolves.toEqual({
      cities: ['Santos', 'São Paulo'], services: ['Site'], citiesTotal: 2, servicesTotal: 1,
      citiesTruncated: false, servicesTruncated: false,
    })
    rpc.mockResolvedValue({ data: { cities: [], services: [], citiesTotal: 0 }, error: null })
    await expect(getReportFilterOptions()).rejects.toThrow(/servicesTotal/)

    rpc.mockResolvedValue({ data: {
      cities: ['Santos'], services: [], citiesTotal: 0, servicesTotal: 0,
      citiesTruncated: false, servicesTruncated: false,
    }, error: null })
    await expect(getReportFilterOptions()).rejects.toThrow(/citiesTotal/)

    rpc.mockResolvedValue({ data: {
      cities: ['A'], services: [], citiesTotal: 1, servicesTotal: 0,
      citiesTruncated: true, servicesTruncated: false,
    }, error: null })
    await expect(getReportFilterOptions()).rejects.toThrow(/citiesTruncated/)
  })

  it('rejeita linha de export sem coluna obrigatória', async () => {
    const row: Record<string, unknown> = { ...leadRow('a', 'Lead A', '2026-11-25T12:00:00Z') }
    delete row.name
    rpc.mockResolvedValue({
      data: { rows: [row], next_cursor: null, total: 1, generated_at: meta.generated_at }, error: null,
    })
    await expect(exportReport('leads', periodFilters)).rejects.toThrow(/Coluna ausente/)
  })

  it('rejeita null em coluna obrigatória detalhada', async () => {
    rpc.mockResolvedValue({
      data: {
        rows: [{ ...leadRow('a', 'Lead A', '2026-11-25T12:00:00Z'), eligible: null }],
        next_cursor: null, total: 1, generated_at: meta.generated_at,
      },
      error: null,
    })
    await expect(exportReport('leads', periodFilters)).rejects.toThrow(/Coluna obrigatória nula.*eligible/)
  })

  it.each(Object.keys(consolidatedRow()))('rejeita null na coluna consolidada %s', async (key) => {
    rpc.mockResolvedValue({
      data: {
        rows: [{ ...consolidatedRow(), [key]: null }],
        next_cursor: null, total: 1, generated_at: meta.generated_at,
      },
      error: null,
    })
    await expect(exportReport('consolidated', periodFilters)).rejects.toThrow(new RegExp(`Coluna obrigatória nula.*${key}`))
  })

  it('rejeita valor monetário individual acima do limite do banco', async () => {
    rpc.mockResolvedValue({
      data: {
        rows: [{ ...leadRow('a', 'Lead A', '2026-11-25T12:00:00Z'), estimated_value: MAX_MONEY_CENTS + 1 }],
        next_cursor: null, total: 1, generated_at: meta.generated_at,
      },
      error: null,
    })
    await expect(exportReport('leads', periodFilters)).rejects.toThrow(/Centavos individuais/)
  })

  it('aceita agregação consolidada acima do limite individual e rejeita acima do limite seguro', async () => {
    const page = {
      rows: [{ ...consolidatedRow(), receipts_cents: MAX_MONEY_CENTS + 1 }],
      next_cursor: null, total: 1, generated_at: meta.generated_at,
    }
    rpc.mockResolvedValue({ data: page, error: null })
    await expect(exportReport('consolidated', periodFilters)).resolves.toMatchObject({ total: 1 })

    rpc.mockResolvedValue({
      data: { ...page, rows: [{ ...consolidatedRow(), receipts_cents: Number.MAX_SAFE_INTEGER + 1 }] },
      error: null,
    })
    await expect(exportReport('consolidated', periodFilters)).rejects.toThrow(/Centavos inseguros/)
  })

  it('pagina o export até o fim e só então monta o CSV', async () => {
    rpc
      .mockResolvedValueOnce({
        data: {
          rows: [leadRow('a', 'Lead A', '2026-11-25T12:00:00Z')],
          next_cursor: { scope: 's', occurredAt: '2026-11-25T12:00:00.000Z', id: 'a' },
          total: 2, generated_at: meta.generated_at,
        }, error: null,
      })
      .mockResolvedValueOnce({
        data: {
          rows: [leadRow('b', '=1+1', '2026-11-26T12:00:00Z')],
          next_cursor: null, total: 2, generated_at: meta.generated_at,
        }, error: null,
      })

    const result = await exportReport('leads', { period: 'custom', startDate: '2026-11-25', endDate: '2026-11-26' })
    expect(rpc).toHaveBeenCalledTimes(2)
    expect(rpc.mock.calls[1][1].p_cursor).toEqual({ scope: 's', occurredAt: '2026-11-25T12:00:00.000Z', id: 'a' })
    expect(result.total).toBe(2)
    expect(result.csv).toContain('Lead A')
    expect(result.csv).toContain("'=1+1")
  })

  it('rejeita término incompleto quando next_cursor é null mas o total não fecha', async () => {
    rpc.mockResolvedValue({
      data: { rows: [leadRow('a', 'Lead A', '2026-11-25T12:00:00Z')], next_cursor: null, total: 2, generated_at: meta.generated_at },
      error: null,
    })
    await expect(exportReport('leads', periodFilters)).rejects.toThrow(/Exportação incompleta/)
    expect(rpc).toHaveBeenCalledTimes(1)
  })

  it('não retorna arquivo quando a segunda página falha', async () => {
    rpc
      .mockResolvedValueOnce({
        data: {
          rows: [leadRow('a', 'Lead A', '2026-11-25T12:00:00Z')], next_cursor: { scope: 's', occurredAt: '2026-11-25T12:00:00.000Z', id: 'a' },
          total: 2, generated_at: meta.generated_at,
        }, error: null,
      })
      .mockResolvedValueOnce({ data: null, error: { message: 'Failed to fetch' } })
    await expect(exportReport('leads', periodFilters)).rejects.toThrow(/Falha de conexão/)
  })

  it('rejeita cursor repetido e acima do limite de segurança', async () => {
    const cursor = { scope: 's', occurredAt: '2026-11-25T12:00:00.000Z', id: 'a' }
    rpc.mockResolvedValue({
      data: { rows: [leadRow('a', 'Lead A', '2026-11-25T12:00:00Z')], next_cursor: cursor, total: 2, generated_at: meta.generated_at },
      error: null,
    })
    await expect(exportReport('leads', periodFilters)).rejects.toThrow(/cursor repetido/i)

    rpc.mockResolvedValue({
      data: { rows: [], next_cursor: null, total: 10001, generated_at: meta.generated_at }, error: null,
    })
    await expect(exportReport('leads', periodFilters)).rejects.toThrow(/10\.000/)
  })
})
