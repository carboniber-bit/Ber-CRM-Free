import { CLIENT_STATUSES, CLIENT_STATUS_LABELS } from './client'
import { LEAD_STATUSES, NEED_LABELS, NICHES, NICHE_LABELS, PRIORITY_LABELS, STATUS_LABELS } from './lead'
import { PROJECT_STATUSES } from './project'

const PROJECT_STATUS_LABELS: Readonly<Record<string, string>> = {
  not_started: 'Não iniciado', planning: 'Planejamento', in_development: 'Em desenvolvimento',
  awaiting_client_info: 'Aguardando informações do cliente', in_review: 'Em revisão',
  awaiting_approval: 'Aguardando aprovação', changes_requested: 'Alterações solicitadas',
  completed: 'Concluído', delivered: 'Entregue', cancelled: 'Cancelado',
}

export const REPORT_VIEWS = [
  'prospecting', 'opportunities', 'clients', 'projects', 'financial', 'consolidated',
] as const

export type ReportView = typeof REPORT_VIEWS[number]

export type ReportPeriod =
  | 'today' | 'last_7_days' | 'last_30_days' | 'this_month' | 'previous_month'
  | 'last_3_months' | 'last_6_months' | 'this_year' | 'previous_year' | 'custom'

export interface ReportFilters {
  period: ReportPeriod
  startDate?: string
  endDate?: string
  niche?: string
  city?: string
  status?: string
  service?: string
}

export interface ResolvedReportPeriod {
  startDate: string
  endDate: string
  startAt: string
  endAt: string
  bucket: 'day' | 'week' | 'month'
}

export interface ReportMeta {
  generatedAt: string
  startDate: string
  endDate: string
  startAt: string
  endAt: string
  filters: ReportFilters
  warnings: string[]
}

export interface ReportRate {
  numerator: number
  denominator: number
  value: number | null
  sufficient: boolean
}

export interface ReportGroup {
  key: string
  label: string
  count: number
  amountCents?: number
  rate?: ReportRate
  rank?: number | null
}

export interface ReportSeriesPoint {
  bucket: string
  label: string
  count: number
  numerator?: number
  denominator?: number
  rate?: ReportRate
  amountCents?: number
}

export interface ProspectingReport {
  meta: ReportMeta
  cohort: { total: number }
  events: {
    contacts: number
    contactedLeads: number
    responses: number
    respondedLeads: number
    conversions: number
  }
  rates: { response: ReportRate; conversion: ReportRate }
  series: ReportSeriesPoint[]
  byStatus: ReportGroup[]
  byNiche: ReportGroup[]
  byCity: ReportGroup[]
  byService: ReportGroup[]
  ranking: ReportGroup[]
}

export interface OpportunitiesReport {
  meta: ReportMeta
  totalLeads: number
  qualified: number
  notProspected: number
  instagramWithoutSiteConfirmed: number
  instagramWithoutSiteUnverified: number
  estimatedCents: number
  negotiatedCents: number
  contractedSnapshotCents: number
  receivedLedgerCents: number
  conversionRate: ReportRate
  byNiche: ReportGroup[]
  byNeed: ReportGroup[]
  byPriority: ReportGroup[]
  byCity: ReportGroup[]
  byState: ReportGroup[]
  byService: ReportGroup[]
  ranking: ReportGroup[]
}

export interface ReportHistoryEntry {
  id: string
  clientId: string
  clientName: string
  type: string
  description: string
  createdAt: string
  source: 'client' | 'lead' | 'contract'
}

export interface ClientsReport {
  meta: ReportMeta
  total: number
  active: number
  inactive: number
  inProject: number
  pendingPayment: number
  pendingCents: number
  newInPeriod: number
  conversionsInPeriod: number
  series: ReportSeriesPoint[]
  byStatus: ReportGroup[]
  byNiche: ReportGroup[]
  byCity: ReportGroup[]
  byService: ReportGroup[]
  history: ReportHistoryEntry[]
  historyTruncated: boolean
}

export interface ReportAttentionItem {
  projectId: string
  projectName: string
  clientName: string
  service: string
  status: string
  dueDate: string | null
  reasons: string[]
}

export interface ProjectsReport {
  meta: ReportMeta
  total: number
  delayed: number
  averageDurationDays: number | null
  completionRate: ReportRate
  byStatus: ReportGroup[]
  productivity: ReportSeriesPoint[]
  attention: {
    total: number
    delayed: number
    pendingReview: number
    pendingApproval: number
    overdueTasks: number
    items: ReportAttentionItem[]
    truncated: boolean
  }
}

export interface ReportCashFlowPoint {
  label: string
  receiptsCents: number
  expensesCents: number
  netCents: number
  balanceCents: number
}

export interface ReportReceivable {
  contractId: string
  clientName: string
  service: string
  dueDate: string
  remainingCents: number
}

export interface FinancialReport {
  meta: ReportMeta
  contractedActiveCents: number
  receivedHistoricalCents: number
  pendingCents: number
  periodReceiptsCents: number
  periodRefundsCents: number
  periodNetReceiptsCents: number
  periodPaidExpensesCents: number
  pendingExpensesCents: number
  periodProfitCents: number
  overdueCents: number
  overdueExpensesCents: number
  cashFlow: ReportCashFlowPoint[]
  categories: Array<{ categoryId: string | null; name: string; amountCents: number }>
  paymentMethods: Array<{ method: string; receiptsCents: number; refundsCents: number }>
  overdue: ReportReceivable[]
  upcoming: ReportReceivable[]
  listsTruncated: boolean
}

export interface ReportCrossBucket {
  /** Data local AAAA-MM-DD ou timestamp local sem fuso; a UI converte para DD/MM/AAAA. */
  bucket: string
  niche: string
  city: string
  service: string
  leads: number
  clients: number
  projects: number
  movements: number
  receiptsCents: number
  refundsCents: number
  paidExpensesCents: number
  leadEstimatedCents: number
  leadNegotiatedCents: number
  leadContractedSnapshotCents: number
  contractContractedCents: number
  projectContractedCents: number
}

export interface ConsolidatedReport {
  meta: ReportMeta
  totals: {
    leads: number
    clients: number
    projects: number
    movements: number
    receiptsCents: number
    refundsCents: number
    paidExpensesCents: number
    netCents: number
    leadEstimatedCents: number
    leadNegotiatedCents: number
    leadContractedSnapshotCents: number
    contractContractedCents: number
    projectContractedCents: number
  }
  byPeriod: ReportCrossBucket[]
  byNiche: ReportCrossBucket[]
  byCity: ReportCrossBucket[]
  byService: ReportCrossBucket[]
  crossBuckets: ReportCrossBucket[]
  crossBucketsTruncated: boolean
  groupsTruncated: boolean
}

export type ReportData =
  | ProspectingReport
  | OpportunitiesReport
  | ClientsReport
  | ProjectsReport
  | FinancialReport
  | ConsolidatedReport

export interface ReportFilterOptions {
  cities: string[]
  services: string[]
  citiesTotal: number
  servicesTotal: number
  citiesTruncated: boolean
  servicesTruncated: boolean
}

export const REPORT_EXPORT_MODULES = [
  'leads', 'opportunities', 'clients', 'projects', 'receipts', 'expenses', 'consolidated',
] as const

export type ReportExportModule = typeof REPORT_EXPORT_MODULES[number]

export type ReportExportRow = Record<string, string | number | null>

export type ReportExportCursor =
  | { scope: string; occurredAt: string; id: string }
  | { scope: string; bucket: string; niche: string; city: string; service: string }

export interface ReportExportPage {
  rows: ReportExportRow[]
  nextCursor: ReportExportCursor | null
  total: number
  generatedAt: string
}

export interface ReportExportFile {
  csv: string
  fileName: string
  total: number
}

export function reportStatusOptions(view: ReportView): readonly string[] | null {
  if (view === 'prospecting' || view === 'opportunities') return LEAD_STATUSES
  if (view === 'clients') return CLIENT_STATUSES
  if (view === 'projects') return PROJECT_STATUSES
  return null
}

export function reportNiches(): readonly string[] {
  return NICHES
}

export function reportNicheLabel(niche: string): string {
  return NICHE_LABELS[niche as keyof typeof NICHE_LABELS] ?? niche
}

export function reportStatusLabel(view: ReportView, status: string): string {
  const labels: Readonly<Record<string, string>> | null = view === 'clients'
    ? CLIENT_STATUS_LABELS
    : view === 'projects'
      ? PROJECT_STATUS_LABELS
      : view === 'prospecting' || view === 'opportunities'
        ? STATUS_LABELS
        : null
  return labels?.[status] ?? status
}

export type ReportGroupDimension = 'status' | 'niche' | 'need' | 'priority'

export function reportGroupLabel(view: ReportView, dimension: ReportGroupDimension, key: string): string {
  if (dimension === 'status') return reportStatusLabel(view, key)
  if (dimension === 'niche') return reportNicheLabel(key)
  if (dimension === 'need') return NEED_LABELS[key as keyof typeof NEED_LABELS] ?? key
  return PRIORITY_LABELS[key as keyof typeof PRIORITY_LABELS] ?? key
}
