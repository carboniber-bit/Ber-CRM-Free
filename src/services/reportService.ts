import { MAX_MONEY_CENTS } from '../lib/money'
import { requireSupabase, throwDbError } from '../lib/db'
import {
  buildReportCsv, normalizeReportFilters, REPORT_CSV_COLUMNS, reportExportFileName, resolveReportPeriod,
} from '../lib/reports'
import type {
  ClientsReport, ConsolidatedReport, FinancialReport, OpportunitiesReport, ProspectingReport,
  ProjectsReport, ReportData, ReportExportCursor, ReportExportFile,
  ReportExportModule, ReportExportPage, ReportExportRow, ReportFilterOptions, ReportFilters,
  ReportGroup, ReportMeta, ReportRate, ReportSeriesPoint, ReportView, ResolvedReportPeriod,
} from '../types/report'

type Json = Record<string, unknown>

const NON_NULL_EXPORT_COLUMNS: Record<ReportExportModule, ReadonlySet<string>> = {
  leads: new Set([
    'id', 'name', 'status', 'created_at', 'updated_at', 'estimated_value', 'negotiated_value',
    'contracted_value', 'needs', 'priority', 'has_website', 'has_instagram', 'eligible',
  ]),
  opportunities: new Set([
    'id', 'name', 'status', 'created_at', 'estimated_value', 'negotiated_value', 'contracted_value',
    'needs', 'priority', 'has_website', 'has_instagram', 'eligible',
  ]),
  clients: new Set(['id', 'name', 'status', 'source', 'created_at']),
  projects: new Set(['id', 'client_id', 'contract_id', 'name', 'service', 'status', 'contracted_value', 'created_at']),
  receipts: new Set(['id', 'contract_id', 'client_id', 'type', 'amount', 'received_at', 'service']),
  expenses: new Set(['id', 'description', 'amount', 'expense_date', 'status']),
  consolidated: new Set(REPORT_CSV_COLUMNS.consolidated.map(([key]) => key)),
}

function object(value: unknown, path: string): Json {
  if (!value || typeof value !== 'object' || Array.isArray(value)) throw new Error(`Payload inválido em ${path}.`)
  return value as Json
}

function array(value: unknown, path: string): unknown[] {
  if (!Array.isArray(value)) throw new Error(`Payload inválido em ${path}.`)
  return value
}

function text(value: unknown, path: string): string {
  if (typeof value !== 'string') throw new Error(`Payload inválido em ${path}.`)
  return value
}

function localBucket(value: unknown, path: string): string {
  const result = text(value, path)
  const match = /^(\d{4})-(\d{2})-(\d{2})(?:[T ](\d{2}):(\d{2}):(\d{2})(?:\.\d+)?)?$/.exec(result)
  if (!match) throw new Error(`Bucket local inválido em ${path}.`)
  const year = Number(match[1])
  const month = Number(match[2])
  const day = Number(match[3])
  const hour = Number(match[4] ?? 0)
  const minute = Number(match[5] ?? 0)
  const second = Number(match[6] ?? 0)
  const probe = new Date(Date.UTC(year, month - 1, day, hour, minute, second))
  if (year < 1000 || probe.getUTCFullYear() !== year || probe.getUTCMonth() !== month - 1
    || probe.getUTCDate() !== day || probe.getUTCHours() !== hour
    || probe.getUTCMinutes() !== minute || probe.getUTCSeconds() !== second) {
    throw new Error(`Bucket local inválido em ${path}.`)
  }
  return result
}

function instant(value: unknown, path: string): string {
  const result = text(value, path)
  if (!/(?:Z|[+-]\d{2}:?\d{2})$/i.test(result) || Number.isNaN(Date.parse(result))) {
    throw new Error(`Timestamp inválido em ${path}.`)
  }
  return result
}

function nullableText(value: unknown, path: string): string | null {
  if (value === null) return null
  return text(value, path)
}

function integer(value: unknown, path: string): number {
  const parsed = typeof value === 'string' && /^-?\d+$/.test(value) ? Number(value) : value
  if (typeof parsed !== 'number' || !Number.isSafeInteger(parsed)) throw new Error(`Inteiro inválido em ${path}.`)
  return parsed
}

function nonNegative(value: unknown, path: string): number {
  const parsed = integer(value, path)
  if (parsed < 0) throw new Error(`Valor negativo inválido em ${path}.`)
  return parsed
}

function cents(value: unknown, path: string): number {
  const parsed = typeof value === 'string' && /^-?\d+$/.test(value) ? Number(value) : value
  if (typeof parsed !== 'number' || !Number.isSafeInteger(parsed)) throw new Error(`Centavos inseguros em ${path}.`)
  return parsed
}

function rowCents(value: unknown, path: string): number {
  const parsed = cents(value, path)
  if (Math.abs(parsed) > MAX_MONEY_CENTS) throw new Error(`Centavos individuais acima do limite em ${path}.`)
  return parsed
}

function boolean(value: unknown, path: string): boolean {
  if (typeof value !== 'boolean') throw new Error(`Booleano inválido em ${path}.`)
  return value
}

function nullableNumber(value: unknown, path: string): number | null {
  if (value === null) return null
  return integer(value, path)
}

function nullableDecimal(value: unknown, path: string): number | null {
  if (value === null) return null
  const parsed = typeof value === 'string' && /^-?\d+(?:\.\d+)?$/.test(value) ? Number(value) : value
  if (typeof parsed !== 'number' || !Number.isFinite(parsed)) throw new Error(`Número inválido em ${path}.`)
  return parsed
}

function parseRate(value: unknown, path: string): ReportRate {
  const raw = object(value, path)
  const numerator = nonNegative(raw.numerator, `${path}.numerator`)
  const denominator = nonNegative(raw.denominator, `${path}.denominator`)
  const rate = nullableDecimal(raw.value, `${path}.value`)
  const sufficient = boolean(raw.sufficient, `${path}.sufficient`)
  if (sufficient !== (denominator >= 5)) throw new Error(`Amostra inválida em ${path}.sufficient.`)
  if (denominator === 0) {
    if (rate !== null) throw new Error(`Taxa sem denominador deve ser null em ${path}.value.`)
  } else if (rate === null || Math.abs(rate - numerator / denominator) > 1e-9) {
    throw new Error(`Taxa divergente do numerador/denominador em ${path}.value.`)
  }
  return { numerator, denominator, value: rate, sufficient }
}

function parseMeta(value: unknown, filters: ReportFilters, period: ResolvedReportPeriod): ReportMeta {
  const raw = object(value, 'meta')
  const startDate = localBucket(raw.start_date, 'meta.start_date')
  const endDate = localBucket(raw.end_date, 'meta.end_date')
  const startAt = instant(raw.start_at, 'meta.start_at')
  const endAt = instant(raw.end_at, 'meta.end_at')
  if (startDate !== period.startDate || endDate !== period.endDate
    || Date.parse(startAt) !== Date.parse(period.startAt) || Date.parse(endAt) !== Date.parse(period.endAt)) {
    throw new Error('Meta de período divergente do período solicitado.')
  }
  const serverFilters = object(raw.filters, 'meta.filters')
  if (serverFilters.period !== null) throw new Error('Meta de filtros divergente em period.')
  for (const key of ['niche', 'city', 'status', 'service'] as const) {
    const filter = serverFilters[key]
    if (filter !== null && typeof filter !== 'string') {
      throw new Error(`Payload inválido em meta.filters.${key}.`)
    }
    if (filter !== (filters[key] ?? null)) throw new Error(`Meta de filtros divergente em ${key}.`)
  }
  return {
    generatedAt: instant(raw.generated_at, 'meta.generated_at'),
    startDate: period.startDate, endDate: period.endDate, startAt: period.startAt, endAt: period.endAt,
    filters,
    warnings: array(raw.warnings, 'meta.warnings').map((item, index) => text(item, `meta.warnings.${index}`)),
  }
}

function parseGroup(value: unknown, path: string): ReportGroup {
  const raw = object(value, path)
  return {
    key: text(raw.key, `${path}.key`), label: text(raw.label, `${path}.label`),
    count: nonNegative(raw.count, `${path}.count`),
    ...(raw.amountCents === undefined ? {} : { amountCents: cents(raw.amountCents, `${path}.amountCents`) }),
    ...(raw.rate === undefined ? {} : { rate: parseRate(raw.rate, `${path}.rate`) }),
    ...(raw.rank === undefined ? {} : { rank: nullableNumber(raw.rank, `${path}.rank`) }),
  }
}

function parseGroups(value: unknown, path: string): ReportGroup[] {
  return array(value, path).map((item, index) => parseGroup(item, `${path}.${index}`))
}

function parseSeries(value: unknown, path: string): ReportSeriesPoint[] {
  return array(value, path).map((item, index) => {
    const raw = object(item, `${path}.${index}`)
    return {
      bucket: localBucket(raw.bucket, `${path}.${index}.bucket`), label: text(raw.label, `${path}.${index}.label`),
      count: nonNegative(raw.count, `${path}.${index}.count`),
      ...(raw.numerator === undefined ? {} : { numerator: nonNegative(raw.numerator, `${path}.${index}.numerator`) }),
      ...(raw.denominator === undefined ? {} : { denominator: nonNegative(raw.denominator, `${path}.${index}.denominator`) }),
      ...(raw.rate === undefined ? {} : { rate: parseRate(raw.rate, `${path}.${index}.rate`) }),
      ...(raw.amountCents === undefined ? {} : { amountCents: cents(raw.amountCents, `${path}.${index}.amountCents`) }),
    }
  })
}

function parseProspecting(raw: Json, meta: ReportMeta): ProspectingReport {
  const cohort = object(raw.cohort, 'cohort')
  const events = object(raw.events, 'events')
  const rates = object(raw.rates, 'rates')
  return {
    meta, cohort: { total: nonNegative(cohort.total, 'cohort.total') },
    events: {
      contacts: nonNegative(events.contacts, 'events.contacts'),
      contactedLeads: nonNegative(events.contactedLeads, 'events.contactedLeads'),
      responses: nonNegative(events.responses, 'events.responses'),
      respondedLeads: nonNegative(events.respondedLeads, 'events.respondedLeads'),
      conversions: nonNegative(events.conversions, 'events.conversions'),
    },
    rates: { response: parseRate(rates.response, 'rates.response'), conversion: parseRate(rates.conversion, 'rates.conversion') },
    series: parseSeries(raw.series, 'series'), byStatus: parseGroups(raw.byStatus, 'byStatus'),
    byNiche: parseGroups(raw.byNiche, 'byNiche'), byCity: parseGroups(raw.byCity, 'byCity'),
    byService: parseGroups(raw.byService, 'byService'), ranking: parseGroups(raw.ranking, 'ranking'),
  }
}

function parseOpportunities(raw: Json, meta: ReportMeta): OpportunitiesReport {
  return {
    meta,
    totalLeads: nonNegative(raw.totalLeads, 'totalLeads'), qualified: nonNegative(raw.qualified, 'qualified'),
    notProspected: nonNegative(raw.notProspected, 'notProspected'),
    instagramWithoutSiteConfirmed: nonNegative(raw.instagramWithoutSiteConfirmed, 'instagramWithoutSiteConfirmed'),
    instagramWithoutSiteUnverified: nonNegative(raw.instagramWithoutSiteUnverified, 'instagramWithoutSiteUnverified'),
    estimatedCents: cents(raw.estimatedCents, 'estimatedCents'), negotiatedCents: cents(raw.negotiatedCents, 'negotiatedCents'),
    contractedSnapshotCents: cents(raw.contractedSnapshotCents, 'contractedSnapshotCents'),
    receivedLedgerCents: cents(raw.receivedLedgerCents, 'receivedLedgerCents'),
    conversionRate: parseRate(raw.conversionRate, 'conversionRate'),
    byNiche: parseGroups(raw.byNiche, 'byNiche'), byNeed: parseGroups(raw.byNeed, 'byNeed'),
    byPriority: parseGroups(raw.byPriority, 'byPriority'), byCity: parseGroups(raw.byCity, 'byCity'),
    byState: parseGroups(raw.byState, 'byState'), byService: parseGroups(raw.byService, 'byService'),
    ranking: parseGroups(raw.ranking, 'ranking'),
  }
}

function parseClients(raw: Json, meta: ReportMeta): ClientsReport {
  return {
    meta,
    total: nonNegative(raw.total, 'total'), active: nonNegative(raw.active, 'active'),
    inactive: nonNegative(raw.inactive, 'inactive'), inProject: nonNegative(raw.inProject, 'inProject'),
    pendingPayment: nonNegative(raw.pendingPayment, 'pendingPayment'), pendingCents: cents(raw.pendingCents, 'pendingCents'),
    newInPeriod: nonNegative(raw.newInPeriod, 'newInPeriod'),
    conversionsInPeriod: nonNegative(raw.conversionsInPeriod, 'conversionsInPeriod'),
    series: parseSeries(raw.series, 'series'), byStatus: parseGroups(raw.byStatus, 'byStatus'),
    byNiche: parseGroups(raw.byNiche, 'byNiche'), byCity: parseGroups(raw.byCity, 'byCity'),
    byService: parseGroups(raw.byService, 'byService'),
    history: array(raw.history, 'history').map((item, index) => {
      const entry = object(item, `history.${index}`)
      const source = text(entry.source, `history.${index}.source`)
      if (source !== 'client' && source !== 'lead' && source !== 'contract') throw new Error(`Fonte inválida em history.${index}.`)
      return {
        id: text(entry.id, `history.${index}.id`), clientId: text(entry.client_id, `history.${index}.client_id`),
        clientName: text(entry.client_name, `history.${index}.client_name`), type: text(entry.type, `history.${index}.type`),
        description: text(entry.description, `history.${index}.description`),
        createdAt: text(entry.created_at, `history.${index}.created_at`), source,
      }
    }),
    historyTruncated: boolean(raw.historyTruncated, 'historyTruncated'),
  }
}

function parseProjects(raw: Json, meta: ReportMeta): ProjectsReport {
  const attention = object(raw.attention, 'attention')
  return {
    meta, total: nonNegative(raw.total, 'total'), delayed: nonNegative(raw.delayed, 'delayed'),
    averageDurationDays: nullableDecimal(raw.averageDurationDays, 'averageDurationDays'),
    completionRate: parseRate(raw.completionRate, 'completionRate'), byStatus: parseGroups(raw.byStatus, 'byStatus'),
    productivity: parseSeries(raw.productivity, 'productivity'),
    attention: {
      total: nonNegative(attention.total, 'attention.total'), delayed: nonNegative(attention.delayed, 'attention.delayed'),
      pendingReview: nonNegative(attention.pendingReview, 'attention.pendingReview'),
      pendingApproval: nonNegative(attention.pendingApproval, 'attention.pendingApproval'),
      overdueTasks: nonNegative(attention.overdueTasks, 'attention.overdueTasks'),
      items: array(attention.items, 'attention.items').map((item, index) => {
        const entry = object(item, `attention.items.${index}`)
        return {
          projectId: text(entry.projectId, `attention.items.${index}.projectId`),
          projectName: text(entry.projectName, `attention.items.${index}.projectName`),
          clientName: text(entry.clientName, `attention.items.${index}.clientName`),
          service: text(entry.service, `attention.items.${index}.service`), status: text(entry.status, `attention.items.${index}.status`),
          dueDate: nullableText(entry.dueDate, `attention.items.${index}.dueDate`),
          reasons: array(entry.reasons, `attention.items.${index}.reasons`).map((reason) => text(reason, 'attention.reason')),
        }
      }),
      truncated: boolean(attention.truncated, 'attention.truncated'),
    },
  }
}

function parseFinancial(raw: Json, meta: ReportMeta): FinancialReport {
  const receivable = (value: unknown, path: string) => {
    const entry = object(value, path)
    return {
      contractId: text(entry.contractId, `${path}.contractId`), clientName: text(entry.clientName, `${path}.clientName`),
      service: text(entry.service, `${path}.service`), dueDate: text(entry.dueDate, `${path}.dueDate`),
      remainingCents: cents(entry.remainingCents, `${path}.remainingCents`),
    }
  }
  return {
    meta,
    contractedActiveCents: cents(raw.contractedActiveCents, 'contractedActiveCents'),
    receivedHistoricalCents: cents(raw.receivedHistoricalCents, 'receivedHistoricalCents'),
    pendingCents: cents(raw.pendingCents, 'pendingCents'), periodReceiptsCents: cents(raw.periodReceiptsCents, 'periodReceiptsCents'),
    periodRefundsCents: cents(raw.periodRefundsCents, 'periodRefundsCents'),
    periodNetReceiptsCents: cents(raw.periodNetReceiptsCents, 'periodNetReceiptsCents'),
    periodPaidExpensesCents: cents(raw.periodPaidExpensesCents, 'periodPaidExpensesCents'),
    pendingExpensesCents: cents(raw.pendingExpensesCents, 'pendingExpensesCents'),
    periodProfitCents: cents(raw.periodProfitCents, 'periodProfitCents'), overdueCents: cents(raw.overdueCents, 'overdueCents'),
    overdueExpensesCents: cents(raw.overdueExpensesCents, 'overdueExpensesCents'),
    cashFlow: array(raw.cashFlow, 'cashFlow').map((item, index) => {
      const entry = object(item, `cashFlow.${index}`)
      return {
        label: text(entry.label, `cashFlow.${index}.label`), receiptsCents: cents(entry.receiptsCents, `cashFlow.${index}.receiptsCents`),
        expensesCents: cents(entry.expensesCents, `cashFlow.${index}.expensesCents`), netCents: cents(entry.netCents, `cashFlow.${index}.netCents`),
        balanceCents: cents(entry.balanceCents, `cashFlow.${index}.balanceCents`),
      }
    }),
    categories: array(raw.categories, 'categories').map((item, index) => {
      const entry = object(item, `categories.${index}`)
      return { categoryId: nullableText(entry.categoryId, `categories.${index}.categoryId`), name: text(entry.name, `categories.${index}.name`), amountCents: cents(entry.amountCents, `categories.${index}.amountCents`) }
    }),
    paymentMethods: array(raw.paymentMethods, 'paymentMethods').map((item, index) => {
      const entry = object(item, `paymentMethods.${index}`)
      return { method: text(entry.method, `paymentMethods.${index}.method`), receiptsCents: cents(entry.receiptsCents, `paymentMethods.${index}.receiptsCents`), refundsCents: cents(entry.refundsCents, `paymentMethods.${index}.refundsCents`) }
    }),
    overdue: array(raw.overdue, 'overdue').map((item, index) => receivable(item, `overdue.${index}`)),
    upcoming: array(raw.upcoming, 'upcoming').map((item, index) => receivable(item, `upcoming.${index}`)),
    listsTruncated: boolean(raw.listsTruncated, 'listsTruncated'),
  }
}

function parseCross(value: unknown, path: string) {
  const raw = object(value, path)
  return {
    bucket: localBucket(raw.bucket, `${path}.bucket`), niche: text(raw.niche, `${path}.niche`),
    city: text(raw.city, `${path}.city`), service: text(raw.service, `${path}.service`),
    leads: nonNegative(raw.leads, `${path}.leads`), clients: nonNegative(raw.clients, `${path}.clients`),
    projects: nonNegative(raw.projects, `${path}.projects`), movements: nonNegative(raw.movements, `${path}.movements`),
    receiptsCents: cents(raw.receiptsCents, `${path}.receiptsCents`), refundsCents: cents(raw.refundsCents, `${path}.refundsCents`),
    paidExpensesCents: cents(raw.paidExpensesCents, `${path}.paidExpensesCents`),
    leadEstimatedCents: cents(raw.leadEstimatedCents, `${path}.leadEstimatedCents`),
    leadNegotiatedCents: cents(raw.leadNegotiatedCents, `${path}.leadNegotiatedCents`),
    leadContractedSnapshotCents: cents(raw.leadContractedSnapshotCents, `${path}.leadContractedSnapshotCents`),
    contractContractedCents: cents(raw.contractContractedCents, `${path}.contractContractedCents`),
    projectContractedCents: cents(raw.projectContractedCents, `${path}.projectContractedCents`),
  }
}

function parseConsolidated(raw: Json, meta: ReportMeta): ConsolidatedReport {
  const totals = object(raw.totals, 'totals')
  return {
    meta,
    totals: {
      leads: nonNegative(totals.leads, 'totals.leads'), clients: nonNegative(totals.clients, 'totals.clients'),
      projects: nonNegative(totals.projects, 'totals.projects'), movements: nonNegative(totals.movements, 'totals.movements'),
      receiptsCents: cents(totals.receiptsCents, 'totals.receiptsCents'), refundsCents: cents(totals.refundsCents, 'totals.refundsCents'),
      paidExpensesCents: cents(totals.paidExpensesCents, 'totals.paidExpensesCents'), netCents: cents(totals.netCents, 'totals.netCents'),
      leadEstimatedCents: cents(totals.leadEstimatedCents, 'totals.leadEstimatedCents'),
      leadNegotiatedCents: cents(totals.leadNegotiatedCents, 'totals.leadNegotiatedCents'),
      leadContractedSnapshotCents: cents(totals.leadContractedSnapshotCents, 'totals.leadContractedSnapshotCents'),
      contractContractedCents: cents(totals.contractContractedCents, 'totals.contractContractedCents'),
      projectContractedCents: cents(totals.projectContractedCents, 'totals.projectContractedCents'),
    },
    byPeriod: array(raw.byPeriod, 'byPeriod').map((item, index) => parseCross(item, `byPeriod.${index}`)),
    byNiche: array(raw.byNiche, 'byNiche').map((item, index) => parseCross(item, `byNiche.${index}`)),
    byCity: array(raw.byCity, 'byCity').map((item, index) => parseCross(item, `byCity.${index}`)),
    byService: array(raw.byService, 'byService').map((item, index) => parseCross(item, `byService.${index}`)),
    crossBuckets: array(raw.crossBuckets, 'crossBuckets').map((item, index) => parseCross(item, `crossBuckets.${index}`)),
    crossBucketsTruncated: boolean(raw.crossBucketsTruncated, 'crossBucketsTruncated'),
    groupsTruncated: boolean(raw.groupsTruncated, 'groupsTruncated'),
  }
}

export function parseReportData(view: ReportView, payload: unknown, filters: ReportFilters, period: ResolvedReportPeriod): ReportData {
  const raw = object(payload, 'report')
  const meta = parseMeta(raw.meta, filters, period)
  switch (view) {
    case 'prospecting': return parseProspecting(raw, meta)
    case 'opportunities': return parseOpportunities(raw, meta)
    case 'clients': return parseClients(raw, meta)
    case 'projects': return parseProjects(raw, meta)
    case 'financial': return parseFinancial(raw, meta)
    case 'consolidated': return parseConsolidated(raw, meta)
  }
}

const REPORT_RPC: Record<ReportView, string> = {
  prospecting: 'get_report_prospecting', opportunities: 'get_report_opportunities', clients: 'get_report_clients',
  projects: 'get_report_projects', financial: 'get_report_financial', consolidated: 'get_report_consolidated',
}

async function callRpc(name: string, params: Record<string, unknown>): Promise<unknown> {
  const { data, error } = await requireSupabase().rpc(name, params)
  if (error) {
    if (/10\.000|cursor|limite da página/i.test(error.message)) throw new Error(error.message)
    throwDbError(error)
  }
  return data
}

function normalizeRequestedFilters(view: ReportView, input: ReportFilters): ReportFilters {
  const filters = normalizeReportFilters(view, input)
  if (input.status?.trim() && filters.status === undefined) {
    throw new Error('Status inválido ou inaplicável para este relatório.')
  }
  return filters
}

export async function loadReportData(view: ReportView, input: ReportFilters, now = new Date()): Promise<ReportData> {
  const filters = normalizeRequestedFilters(view, input)
  const period = resolveReportPeriod(filters, now)
  const payload = await callRpc(REPORT_RPC[view], {
    p_start: period.startAt, p_end: period.endAt, p_niche: filters.niche ?? null,
    p_city: filters.city ?? null, p_status: filters.status ?? null, p_service: filters.service ?? null,
  })
  return parseReportData(view, payload, filters, period)
}

export async function getReportFilterOptions(): Promise<ReportFilterOptions> {
  const payload = object(await callRpc('get_report_filter_options', {}), 'filter_options')
  const cities = array(payload.cities, 'cities').map((item) => text(item, 'city'))
  const services = array(payload.services, 'services').map((item) => text(item, 'service'))
  const citiesTotal = nonNegative(payload.citiesTotal, 'citiesTotal')
  const servicesTotal = nonNegative(payload.servicesTotal, 'servicesTotal')
  const citiesTruncated = boolean(payload.citiesTruncated, 'citiesTruncated')
  const servicesTruncated = boolean(payload.servicesTruncated, 'servicesTruncated')
  if (cities.length > 200 || new Set(cities).size !== cities.length
    || (citiesTruncated ? citiesTotal <= 200 || cities.length !== 200 : cities.length !== citiesTotal)) {
    throw new Error('Opções de filtro inválidas em citiesTotal/citiesTruncated.')
  }
  if (services.length > 200 || new Set(services).size !== services.length
    || (servicesTruncated ? servicesTotal <= 200 || services.length !== 200 : services.length !== servicesTotal)) {
    throw new Error('Opções de filtro inválidas em servicesTotal/servicesTruncated.')
  }
  return { cities, services, citiesTotal, servicesTotal, citiesTruncated, servicesTruncated }
}

function parseCursor(value: unknown, module: ReportExportModule): ReportExportCursor {
  const raw = object(value, 'cursor')
  const scope = text(raw.scope, 'cursor.scope')
  if (module === 'consolidated') {
    return { scope, bucket: localBucket(raw.bucket, 'cursor.bucket'), niche: text(raw.niche, 'cursor.niche'), city: text(raw.city, 'cursor.city'), service: text(raw.service, 'cursor.service') }
  }
  return { scope, occurredAt: instant(raw.occurredAt, 'cursor.occurredAt'), id: text(raw.id, 'cursor.id') }
}

function exportCell(
  value: unknown,
  format: 'text' | 'date' | 'datetime' | 'money' | 'integer',
  path: string,
  module: ReportExportModule,
): string | number | null {
  if (value === null) return null
  if (format === 'text') return text(value, path)
  if (format === 'date') return localBucket(value, path)
  if (format === 'datetime') return instant(value, path)
  if (format === 'money') return module === 'consolidated' ? cents(value, path) : rowCents(value, path)
  return nonNegative(value, path)
}

function extraExportCell(value: unknown, path: string): string | number | null {
  if (value === null || typeof value === 'string') return value
  if (typeof value === 'number' && Number.isSafeInteger(value)) return value
  throw new Error(`Célula inválida em ${path}.`)
}

function parseExportPage(value: unknown, module: ReportExportModule): ReportExportPage {
  const raw = object(value, 'export')
  const columns = REPORT_CSV_COLUMNS[module]
  const rows = array(raw.rows, 'export.rows').map((item, index): ReportExportRow => {
    const row = object(item, `export.rows.${index}`)
    for (const [key] of columns) {
      if (!Object.prototype.hasOwnProperty.call(row, key)) {
        throw new Error(`Coluna ausente em export.rows.${index}.${key}.`)
      }
    }
    for (const key of NON_NULL_EXPORT_COLUMNS[module]) {
      if (row[key] === null) throw new Error(`Coluna obrigatória nula em export.rows.${index}.${key}.`)
    }
    const result: ReportExportRow = {}
    for (const [key, cell] of Object.entries(row)) {
      const path = `export.rows.${index}.${key}`
      const column = columns.find(([candidate]) => candidate === key)
      result[key] = column ? exportCell(cell, column[2], path, module) : extraExportCell(cell, path)
    }
    return result
  })
  if (rows.length > 1000) throw new Error('Página de exportação acima do limite de 1.000 registros.')
  return {
    rows, total: nonNegative(raw.total, 'export.total'), generatedAt: instant(raw.generated_at, 'export.generated_at'),
    nextCursor: raw.next_cursor === null ? null : parseCursor(raw.next_cursor, module),
  }
}

export async function exportReport(
  module: ReportExportModule,
  input: ReportFilters,
  onProgress?: (loaded: number, total: number) => void,
  now = new Date(),
): Promise<ReportExportFile> {
  const view: ReportView = module === 'leads' ? 'prospecting'
    : module === 'receipts' || module === 'expenses' ? 'financial'
      : module
  const filters = normalizeRequestedFilters(view, input)
  const period = resolveReportPeriod(filters, now)
  const rows: ReportExportRow[] = []
  const seenCursors = new Set<string>()
  let cursor: ReportExportCursor | null = null
  let total = 0

  for (let pageIndex = 0; pageIndex < 10; pageIndex += 1) {
    const payload = await callRpc('get_report_export', {
      p_module: module, p_start: period.startAt, p_end: period.endAt,
      p_niche: filters.niche ?? null, p_city: filters.city ?? null, p_status: filters.status ?? null,
      p_service: filters.service ?? null, p_cursor: cursor, p_limit: 1000,
    })
    const page = parseExportPage(payload, module)
    if (page.total > 10_000) throw new Error('A exportação excede o limite de 10.000 registros.')
    total = page.total
    rows.push(...page.rows)
    if (rows.length > 10_000) throw new Error('A exportação excede o limite de 10.000 registros.')
    onProgress?.(rows.length, total)
    if (page.nextCursor === null) {
      if (rows.length !== total) {
        throw new Error('Exportação incompleta: o total não corresponde às linhas recebidas.')
      }
      return {
        csv: buildReportCsv(module, rows),
        fileName: reportExportFileName(module, period.startDate, period.endDate),
        total,
      }
    }
    const key = JSON.stringify(page.nextCursor)
    if (seenCursors.has(key)) throw new Error('Cursor repetido durante a exportação.')
    seenCursors.add(key)
    cursor = page.nextCursor
  }
  throw new Error('A exportação excedeu 10 páginas sem concluir.')
}
