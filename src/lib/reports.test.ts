import { describe, expect, it } from 'vitest'
import Papa from 'papaparse'
import { REPORT_CSV_COLUMNS } from './reports'
import { REPORT_EXPORT_MODULES } from '../types/report'
import {
  buildReportCsv, calculateRate, formatReportDate, formatReportDateTime,
  formatReportMoney, normalizeReportFilters, reportFilterAvailability,
  resolveReportPeriod, saoPauloLocalToUtc,
} from './reports'

describe('períodos de relatórios', () => {
  it('converte datas locais inclusivas para UTC com fim exclusivo', () => {
    expect(resolveReportPeriod({
      period: 'custom', startDate: '2026-11-25', endDate: '2026-11-25',
    }, new Date('2026-11-26T12:00:00Z'))).toEqual({
      startDate: '2026-11-25', endDate: '2026-11-25',
      startAt: '2026-11-25T03:00:00.000Z', endAt: '2026-11-26T03:00:00.000Z',
      bucket: 'day',
    })
  })

  it('respeita a mudança de horário histórica de São Paulo', () => {
    expect(saoPauloLocalToUtc('2018-11-03')).toBe('2018-11-03T03:00:00.000Z')
    expect(saoPauloLocalToUtc('2018-11-05')).toBe('2018-11-05T02:00:00.000Z')
    expect(() => saoPauloLocalToUtc('2018-11-04')).toThrow(/horário local inexistente/i)
  })

  it('calcula os presets a partir do dia local de referência', () => {
    const now = new Date('2026-11-25T18:00:00Z')
    expect(resolveReportPeriod({ period: 'today' }, now).endDate).toBe('2026-11-25')
    expect(resolveReportPeriod({ period: 'last_7_days' }, now).startDate).toBe('2026-11-19')
    expect(resolveReportPeriod({ period: 'previous_month' }, now)).toMatchObject({
      startDate: '2026-10-01', endDate: '2026-10-31',
    })
    expect(resolveReportPeriod({ period: 'this_year' }, now).startDate).toBe('2026-01-01')
    const january = new Date('2026-01-15T12:00:00Z')
    expect(resolveReportPeriod({ period: 'last_3_months' }, january).startDate).toBe('2025-11-01')
    expect(resolveReportPeriod({ period: 'last_6_months' }, january).startDate).toBe('2025-08-01')
    const february = new Date('2026-02-15T12:00:00Z')
    expect(resolveReportPeriod({ period: 'last_3_months' }, february).startDate).toBe('2025-12-01')
    expect(resolveReportPeriod({ period: 'last_6_months' }, february).startDate).toBe('2025-09-01')
  })

  it('rejeita período invertido e intervalo acima de 1095 dias', () => {
    expect(() => resolveReportPeriod({
      period: 'custom', startDate: '2026-11-26', endDate: '2026-11-25',
    })).toThrow(/menor ou igual/i)
    expect(() => resolveReportPeriod({
      period: 'custom', startDate: '2020-01-01', endDate: '2026-01-01',
    })).toThrow(/1095/i)
    expect(resolveReportPeriod({
      period: 'custom', startDate: '2018-01-01', endDate: '2020-12-30',
    })).toMatchObject({ startDate: '2018-01-01', endDate: '2020-12-30', bucket: 'month' })
  })
})

describe('filtros e taxas', () => {
  it('normaliza códigos canônicos e remove status inaplicável', () => {
    expect(normalizeReportFilters('financial', {
      period: 'today', status: 'active', city: ' São Paulo ', service: ' Site ',
    })).toEqual({ period: 'today', city: 'São Paulo', service: 'Site' })
    expect(normalizeReportFilters('clients', {
      period: 'today', status: 'novo',
    })).toEqual({ period: 'today' })
    expect(() => normalizeReportFilters('prospecting', {
      period: 'today', niche: 'nicho inexistente',
    })).toThrow(/nicho inválido/i)
    expect(normalizeReportFilters('clients', {
      period: 'today', niche: ' pizzaria ', status: ' active ',
    })).toEqual({ period: 'today', niche: 'pizzaria', status: 'active' })
    expect(normalizeReportFilters('clients', {
      period: 'today', niche: '   ', city: '  ', service: '\t',
    })).toEqual({ period: 'today' })
    expect(normalizeReportFilters('opportunities', {
      period: 'today', status: ' active ',
    })).toEqual({ period: 'today' })
    expect(normalizeReportFilters('prospecting', {
      period: 'today', status: ' novo ',
    })).toEqual({ period: 'today', status: 'novo' })
  })

  it('desabilita status em Financeiro e Consolidado', () => {
    expect(reportFilterAvailability('financial').status).toBe(false)
    expect(reportFilterAvailability('consolidated').status).toBe(false)
    expect(reportFilterAvailability('projects').status).toBe(true)
  })

  it('retorna null no denominador zero e marca amostra insuficiente', () => {
    expect(calculateRate(0, 0)).toEqual({ numerator: 0, denominator: 0, value: null, sufficient: false })
    expect(calculateRate(1, 4)).toEqual({ numerator: 1, denominator: 4, value: 0.25, sufficient: false })
    expect(calculateRate(1, 5)).toEqual({ numerator: 1, denominator: 5, value: 0.2, sufficient: true })
  })
})

describe('CSV de relatórios', () => {
  it('formata datas e dinheiro no padrão brasileiro', () => {
    expect(formatReportDate('2026-11-25')).toBe('25/11/2026')
    expect(formatReportDate('2026-11-25T00:00:00')).toBe('25/11/2026')
    expect(formatReportDateTime('2026-11-25T12:30:00Z')).toBe('25/11/2026 09:30')
    expect(() => formatReportDateTime('2026-11-25T12:30:00')).toThrow(/sem fuso/i)
    expect(formatReportMoney(123456)).toBe('1.234,56')
    expect(formatReportMoney(-123456)).toBe('-1.234,56')
  })

  it('gera BOM, separador ponto e vírgula e proteção canônica contra fórmulas e controles', () => {
    const base = {
      id: '00000000-0000-4000-8000-000000000001', created_at: '2026-11-25T12:30:00Z',
      estimated_value: 123456,
    }
    const csv = buildReportCsv('leads', [
      { ...base, name: '=1+1' },
      { ...base, id: '00000000-0000-4000-8000-000000000002', name: '\n=1+1' },
      { ...base, id: '00000000-0000-4000-8000-000000000003', name: "'=1+1" },
      { ...base, id: '00000000-0000-4000-8000-000000000004', name: 'texto\u0000com controle' },
    ])
    expect(csv.charCodeAt(0)).toBe(0xFEFF)
    expect(csv).toContain(';')
    expect(csv).toContain('\r\n')
    expect(csv).toContain("'=1+1")
    expect(csv).toContain('1.234,56')
    const parsed = Papa.parse(csv.replace(/^\uFEFF/, ''), { delimiter: ';', header: true })
    expect(parsed.errors).toEqual([])
    expect(parsed.data).toMatchObject([
      { Nome: "'=1+1", 'Valor estimado': '1.234,56' },
      { Nome: "'\n=1+1" },
      { Nome: "''=1+1" },
      { Nome: "'texto\u0000com controle" },
    ])
  })

  it.each(REPORT_EXPORT_MODULES)('gera o schema e os formatos do export %s', (module) => {
    const row = {
      id: '00000000-0000-4000-8000-000000000001', name: 'Registro', niche: 'pizzaria', city: 'Campinas',
      state: 'SP', status: 'novo', offered_service: 'Site', service: 'Site', created_at: '2026-11-25T12:30:00Z',
      updated_at: '2026-11-25T12:30:00Z', estimated_value: 123456, negotiated_value: 123456,
      contracted_value: 123456, amount: 123456, expense_date: '2026-11-25', due_date: '2026-11-26',
      paid_at: '2026-11-25T12:30:00Z', received_at: '2026-11-25T12:30:00Z', converted_at: null,
      bucket: '2026-11-25T00:00:00', leads: 1, clients: 1, projects: 1, movements: 1,
      receipts_cents: 123456, refunds_cents: 0, paid_expenses_cents: 0, lead_estimated_cents: 123456,
      lead_negotiated_cents: 123456, lead_contracted_cents: 123456,
      contract_contracted_cents: 123456, project_contracted_cents: 123456,
    }
    const csv = buildReportCsv(module, [row])
    const parsed = Papa.parse(csv.replace(/^\uFEFF/, ''), { delimiter: ';', header: true })
    expect(csv.charCodeAt(0)).toBe(0xFEFF)
    expect(parsed.meta.fields).toEqual(REPORT_CSV_COLUMNS[module].map(([, label]) => label))
    expect(parsed.errors).toEqual([])
    if (module === 'consolidated') expect(parsed.data[0]).toMatchObject({ Período: '25/11/2026', Recebimentos: '1.234,56' })
    if (module === 'receipts' || module === 'expenses') expect(parsed.data[0]).toMatchObject({ Valor: '1.234,56' })
  })
})
