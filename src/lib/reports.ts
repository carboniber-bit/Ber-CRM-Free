import Papa from 'papaparse'
import { protectCsvCell } from './csv'
import { getSaoPauloToday } from './finance'
import { reportNiches, reportStatusOptions } from '../types/report'
import type {
  ReportExportModule, ReportExportRow, ReportFilters, ReportRate, ReportView, ResolvedReportPeriod,
} from '../types/report'

export const REPORT_MAX_DAYS = 1095
const DATE_PATTERN = /^(\d{4})-(\d{2})-(\d{2})$/
const LOCAL_TIMESTAMP_PATTERN = /^(\d{4})-(\d{2})-(\d{2})[T ]\d{2}:\d{2}:\d{2}(?:\.\d+)?$/
const ZONED_TIMESTAMP_PATTERN = /(?:Z|[+-]\d{2}:?\d{2})$/i

function parseLocalDate(value: string): { year: number; month: number; day: number } {
  const match = DATE_PATTERN.exec(value)
  if (!match) throw new Error('Data inválida. Use AAAA-MM-DD.')
  const year = Number(match[1])
  const month = Number(match[2])
  const day = Number(match[3])
  const probe = new Date(Date.UTC(year, month - 1, day))
  if (probe.getUTCFullYear() !== year || probe.getUTCMonth() !== month - 1 || probe.getUTCDate() !== day) {
    throw new Error('Data inválida. Use uma data existente.')
  }
  return { year, month, day }
}

function localDateString(year: number, month: number, day: number): string {
  return `${String(year).padStart(4, '0')}-${String(month).padStart(2, '0')}-${String(day).padStart(2, '0')}`
}

function addDays(value: string, amount: number): string {
  const { year, month, day } = parseLocalDate(value)
  const date = new Date(Date.UTC(year, month - 1, day + amount))
  return localDateString(date.getUTCFullYear(), date.getUTCMonth() + 1, date.getUTCDate())
}

function monthStart(value: string, offset = 0): string {
  const { year, month } = parseLocalDate(value)
  const date = new Date(Date.UTC(year, month - 1 + offset, 1))
  return localDateString(date.getUTCFullYear(), date.getUTCMonth() + 1, 1)
}

function daysBetween(start: string, end: string): number {
  const a = parseLocalDate(start)
  const b = parseLocalDate(end)
  return Math.round((Date.UTC(b.year, b.month - 1, b.day) - Date.UTC(a.year, a.month - 1, a.day)) / 86_400_000)
}

const saoPauloFormatter = new Intl.DateTimeFormat('en-CA', {
  timeZone: 'America/Sao_Paulo', year: 'numeric', month: '2-digit', day: '2-digit',
  hour: '2-digit', minute: '2-digit', second: '2-digit', hourCycle: 'h23',
})

function saoPauloParts(instant: Date): Record<string, number> {
  const result: Record<string, number> = {}
  for (const part of saoPauloFormatter.formatToParts(instant)) {
    if (part.type !== 'literal') result[part.type] = Number(part.value)
  }
  return result
}

export function saoPauloLocalToUtc(value: string): string {
  const target = parseLocalDate(value)
  const targetAsUtc = Date.UTC(target.year, target.month - 1, target.day)
  let guess = targetAsUtc
  for (let index = 0; index < 4; index += 1) {
    const parts = saoPauloParts(new Date(guess))
    const representedAsUtc = Date.UTC(parts.year, parts.month - 1, parts.day, parts.hour, parts.minute, parts.second)
    const next = targetAsUtc - (representedAsUtc - guess)
    if (next === guess) break
    guess = next
  }
  const actual = saoPauloParts(new Date(guess))
  if (actual.year !== target.year || actual.month !== target.month || actual.day !== target.day
    || actual.hour !== 0 || actual.minute !== 0 || actual.second !== 0) {
    throw new Error('Horário local inexistente nesta data em America/Sao_Paulo.')
  }
  return new Date(guess).toISOString()
}

export function resolveReportPeriod(filters: ReportFilters, now = new Date()): ResolvedReportPeriod {
  const today = getSaoPauloToday(now)
  let startDate = today
  let endDate = today
  switch (filters.period) {
    case 'today': break
    case 'last_7_days': startDate = addDays(today, -6); break
    case 'last_30_days': startDate = addDays(today, -29); break
    case 'this_month': startDate = monthStart(today); break
    case 'previous_month': {
      const currentMonth = monthStart(today)
      endDate = addDays(currentMonth, -1)
      startDate = monthStart(endDate)
      break
    }
    case 'last_3_months': startDate = monthStart(today, -2); break
    case 'last_6_months': startDate = monthStart(today, -5); break
    case 'this_year': startDate = `${today.slice(0, 4)}-01-01`; break
    case 'previous_year': {
      const year = Number(today.slice(0, 4)) - 1
      startDate = `${year}-01-01`
      endDate = `${year}-12-31`
      break
    }
    case 'custom': {
      if (!filters.startDate || !filters.endDate) throw new Error('Informe as datas inicial e final.')
      startDate = filters.startDate
      endDate = filters.endDate
      break
    }
  }
  const inclusiveDays = daysBetween(startDate, endDate)
  if (inclusiveDays < 0) throw new Error('A data inicial deve ser menor ou igual à data final.')
  if (inclusiveDays + 1 > REPORT_MAX_DAYS) throw new Error('O período não pode exceder 1095 dias.')
  const span = inclusiveDays + 1
  return {
    startDate, endDate,
    startAt: saoPauloLocalToUtc(startDate),
    endAt: saoPauloLocalToUtc(addDays(endDate, 1)),
    bucket: span <= 31 ? 'day' : span <= 180 ? 'week' : 'month',
  }
}

export function reportFilterAvailability(view: ReportView) {
  return {
    period: true, niche: true, city: true, service: true,
    status: reportStatusOptions(view) !== null,
  }
}

export function normalizeReportFilters(view: ReportView, filters: ReportFilters): ReportFilters {
  const allowedStatuses = reportStatusOptions(view)
  const status = filters.status?.trim()
  const normalized: ReportFilters = { period: filters.period }
  if (filters.period === 'custom') {
    normalized.startDate = filters.startDate
    normalized.endDate = filters.endDate
  }
  if (filters.niche?.trim()) {
    const niche = filters.niche.trim()
    if (!reportNiches().includes(niche)) throw new Error('Nicho inválido para o relatório.')
    normalized.niche = niche
  }
  if (filters.city?.trim()) normalized.city = filters.city.trim()
  if (filters.service?.trim()) normalized.service = filters.service.trim()
  if (allowedStatuses && status && allowedStatuses.includes(status)) normalized.status = status
  return normalized
}

export function calculateRate(numerator: number, denominator: number): ReportRate {
  if (!Number.isSafeInteger(numerator) || !Number.isSafeInteger(denominator) || numerator < 0 || denominator < 0) {
    throw new Error('Numerador e denominador devem ser inteiros não negativos.')
  }
  return {
    numerator, denominator,
    value: denominator === 0 ? null : numerator / denominator,
    sufficient: denominator >= 5,
  }
}

export function formatReportDate(value: string | null): string {
  if (!value) return ''
  if (DATE_PATTERN.test(value) || LOCAL_TIMESTAMP_PATTERN.test(value)) {
    const { year, month, day } = parseLocalDate(value.slice(0, 10))
    return `${String(day).padStart(2, '0')}/${String(month).padStart(2, '0')}/${year}`
  }
  return formatReportDateTime(value).slice(0, 10)
}

export function formatReportDateTime(value: string | null): string {
  if (!value) return ''
  if (!ZONED_TIMESTAMP_PATTERN.test(value)) throw new Error('Timestamp sem fuso recebido do banco.')
  const instant = new Date(value.replace(' ', 'T'))
  if (Number.isNaN(instant.getTime())) throw new Error('Timestamp inválido recebido do banco.')
  const parts = saoPauloParts(instant)
  return `${String(parts.day).padStart(2, '0')}/${String(parts.month).padStart(2, '0')}/${parts.year} ${String(parts.hour).padStart(2, '0')}:${String(parts.minute).padStart(2, '0')}`
}

export function formatReportMoney(cents: number): string {
  if (!Number.isSafeInteger(cents)) throw new Error('Valor monetário inválido recebido do banco.')
  const absolute = Math.abs(cents)
  const integer = String(Math.floor(absolute / 100)).replace(/\B(?=(\d{3})+(?!\d))/g, '.')
  return `${cents < 0 ? '-' : ''}${integer},${String(absolute % 100).padStart(2, '0')}`
}

type CsvFormat = 'text' | 'date' | 'datetime' | 'money' | 'integer'
type CsvColumn = readonly [key: string, label: string, format: CsvFormat]

const ID = 'id'
const CREATED_AT = 'created_at'

export const REPORT_CSV_COLUMNS: Record<ReportExportModule, readonly CsvColumn[]> = {
  leads: [
    [ID, 'ID', 'text'], ['name', 'Nome', 'text'], ['niche', 'Nicho', 'text'], ['city', 'Cidade', 'text'],
    ['state', 'Estado', 'text'], ['status', 'Status', 'text'], ['offered_service', 'Serviço oferecido', 'text'],
    [CREATED_AT, 'Criado em', 'datetime'], ['updated_at', 'Atualizado em', 'datetime'],
    ['estimated_value', 'Valor estimado', 'money'], ['negotiated_value', 'Valor negociado', 'money'],
    ['contracted_value', 'Valor contratado (snapshot)', 'money'], ['needs', 'Necessidades', 'text'],
    ['priority', 'Prioridade', 'text'], ['has_website', 'Possui site', 'text'], ['has_instagram', 'Possui Instagram', 'text'],
    ['linked_client_id', 'Cliente vinculado', 'text'], ['converted_at', 'Convertido em', 'datetime'],
  ],
  opportunities: [
    [ID, 'ID', 'text'], ['name', 'Nome', 'text'], ['niche', 'Nicho', 'text'], ['city', 'Cidade', 'text'],
    ['state', 'Estado', 'text'], ['status', 'Status', 'text'], ['offered_service', 'Serviço oferecido', 'text'],
    [CREATED_AT, 'Criado em', 'datetime'], ['estimated_value', 'Valor estimado', 'money'],
    ['negotiated_value', 'Valor negociado', 'money'], ['contracted_value', 'Valor contratado (snapshot)', 'money'],
    ['needs', 'Necessidades', 'text'], ['priority', 'Prioridade', 'text'],
    ['has_website', 'Possui site', 'text'], ['has_instagram', 'Possui Instagram', 'text'],
    ['eligible', 'Elegível (1=sim, 0=não)', 'integer'],
  ],
  clients: [
    [ID, 'ID', 'text'], ['name', 'Nome', 'text'], ['niche', 'Nicho', 'text'], ['city', 'Cidade', 'text'],
    ['state', 'Estado', 'text'], ['status', 'Status', 'text'], ['source', 'Origem', 'text'],
    ['service', 'Serviço do contrato mais recente', 'text'], [CREATED_AT, 'Criado em', 'datetime'],
    ['converted_at', 'Convertido em', 'datetime'], ['linked_lead_id', 'Lead vinculado mais recente', 'text'],
  ],
  projects: [
    [ID, 'ID', 'text'], ['client_id', 'Cliente ID', 'text'], ['contract_id', 'Contrato ID', 'text'],
    ['source_link_id', 'Vínculo de origem ID', 'text'], ['name', 'Nome', 'text'], ['service', 'Serviço', 'text'],
    ['status', 'Status', 'text'], ['start_date', 'Início', 'date'], ['due_date', 'Prazo', 'date'],
    ['completed_at', 'Concluído em', 'datetime'], ['delivered_at', 'Entregue em', 'datetime'],
    [CREATED_AT, 'Criado em', 'datetime'], ['contracted_value', 'Valor contratado', 'money'],
  ],
  receipts: [
    [ID, 'ID', 'text'], ['contract_id', 'Contrato ID', 'text'], ['client_id', 'Cliente ID', 'text'],
    ['related_payment_id', 'Pagamento estornado ID', 'text'], ['type', 'Tipo', 'text'], ['amount', 'Valor', 'money'],
    ['received_at', 'Recebido em', 'datetime'], ['payment_method', 'Forma de pagamento', 'text'],
    ['service', 'Serviço', 'text'], ['niche', 'Nicho', 'text'], ['city', 'Cidade', 'text'],
  ],
  expenses: [
    [ID, 'ID', 'text'], ['client_id', 'Cliente ID', 'text'], ['contract_id', 'Contrato ID', 'text'],
    ['project_id', 'Projeto ID', 'text'], ['category_id', 'Categoria ID', 'text'], ['category_name', 'Categoria', 'text'],
    ['description', 'Descrição', 'text'], ['amount', 'Valor', 'money'], ['expense_date', 'Data da despesa', 'date'],
    ['due_date', 'Vencimento', 'date'], ['paid_at', 'Pago em', 'datetime'], ['status', 'Status', 'text'],
    ['payment_method', 'Forma de pagamento', 'text'], ['service', 'Serviço', 'text'],
    ['niche', 'Nicho', 'text'], ['city', 'Cidade', 'text'],
  ],
  consolidated: [
    ['bucket', 'Período', 'date'], ['niche', 'Nicho', 'text'], ['city', 'Cidade', 'text'], ['service', 'Serviço', 'text'],
    ['leads', 'Leads', 'integer'], ['clients', 'Clientes', 'integer'], ['projects', 'Projetos', 'integer'],
    ['movements', 'Movimentos', 'integer'], ['receipts_cents', 'Recebimentos', 'money'],
    ['refunds_cents', 'Estornos', 'money'], ['paid_expenses_cents', 'Despesas pagas', 'money'],
    ['lead_estimated_cents', 'Leads estimados', 'money'], ['lead_negotiated_cents', 'Leads negociados', 'money'],
    ['lead_contracted_cents', 'Leads contratados (snapshot)', 'money'],
    ['contract_contracted_cents', 'Contratos ativos', 'money'], ['project_contracted_cents', 'Projetos contratados', 'money'],
  ],
}

function csvValue(value: string | number | null, format: CsvFormat): string {
  if (value === null) return ''
  if (format === 'money') return formatReportMoney(Number(value))
  if (format === 'date') return formatReportDate(String(value))
  if (format === 'datetime') return formatReportDateTime(String(value))
  return String(value)
}

export function buildReportCsv(module: ReportExportModule, rows: ReportExportRow[]): string {
  const columns = REPORT_CSV_COLUMNS[module]
  return `\uFEFF${Papa.unparse({
    fields: columns.map(([, label]) => label),
    data: rows.map((row) => columns.map(([key, , format]) => protectCsvCell(csvValue(row[key] ?? null, format)))),
  }, {
    delimiter: ';', newline: '\r\n',
  })}`
}

export function reportExportFileName(module: ReportExportModule, startDate: string, endDate: string): string {
  return `ber-relatorio-${module}-${startDate}-a-${endDate}.csv`
}
