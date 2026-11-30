// @vitest-environment jsdom
import { act, cleanup, renderHook, waitFor } from '@testing-library/react'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import type { ProspectingReport, ReportData, ReportFilters, ReportView } from '../types/report'
import { useReportData } from './useReportData'

const { loadReportData, stateUpdates } = vi.hoisted(() => ({
  loadReportData: vi.fn(),
  stateUpdates: vi.fn(),
}))

vi.mock('../services/reportService', () => ({ loadReportData }))

vi.mock('react', async (importOriginal) => {
  const actual = await importOriginal<typeof import('react')>()
  const realUseState = actual.useState
  return {
    ...actual,
    useState: ((...args: Parameters<typeof actual.useState>) => {
      const [state, setState] = (realUseState as (...values: unknown[]) => [
        unknown, (value: unknown) => void,
      ])(...args)
      return [state, (value: unknown) => {
        stateUpdates(value)
        return setState(value)
      }]
    }) as typeof actual.useState,
  }
})

const baseFilters: ReportFilters = {
  period: 'custom', startDate: '2026-11-20', endDate: '2026-11-26', city: 'São Paulo',
}

function report(total: number, filters: ReportFilters = baseFilters): ProspectingReport {
  return {
    meta: {
      generatedAt: '2026-11-26T12:00:00Z', startDate: '2026-11-20', endDate: '2026-11-26',
      startAt: '2026-11-20T03:00:00Z', endAt: '2026-11-27T03:00:00Z', filters, warnings: [],
    },
    cohort: { total },
    events: { contacts: 0, contactedLeads: 0, responses: 0, respondedLeads: 0, conversions: 0 },
    rates: {
      response: { numerator: 0, denominator: 0, value: null, sufficient: false },
      conversion: { numerator: 0, denominator: 0, value: null, sufficient: false },
    },
    series: [], byStatus: [], byNiche: [], byCity: [], byService: [], ranking: [],
  }
}

function cohortTotal(data: ReportData | null): number | null {
  return data && 'cohort' in data ? data.cohort.total : null
}

function deferred<T>() {
  let resolve!: (value: T) => void
  let reject!: (reason: unknown) => void
  const promise = new Promise<T>((resolvePromise, rejectPromise) => {
    resolve = resolvePromise
    reject = rejectPromise
  })
  return { promise, resolve, reject }
}

let consoleError: ReturnType<typeof vi.spyOn>
let consoleWarn: ReturnType<typeof vi.spyOn>

beforeEach(() => {
  loadReportData.mockReset()
  stateUpdates.mockClear()
  consoleError = vi.spyOn(console, 'error')
  consoleWarn = vi.spyOn(console, 'warn')
})

afterEach(() => {
  cleanup()
  expect(consoleError).not.toHaveBeenCalled()
  expect(consoleWarn).not.toHaveBeenCalled()
  consoleError.mockRestore()
  consoleWarn.mockRestore()
})

describe('useReportData', () => {
  it('publica loading e depois um snapshot completo do escopo', async () => {
    loadReportData.mockResolvedValue(report(7))
    const { result } = renderHook(() => useReportData('prospecting', baseFilters))

    expect(result.current.loading).toBe(true)
    expect(result.current.data).toBeNull()
    await waitFor(() => expect(result.current.loading).toBe(false))
    expect(cohortTotal(result.current.data)).toBe(7)
    expect(result.current.error).toBeNull()
    expect(loadReportData).toHaveBeenCalledWith('prospecting', baseFilters)
  })

  it('descarta a resposta antiga quando a nova responde primeiro', async () => {
    const first = deferred<ReportData>()
    const second = deferred<ReportData>()
    loadReportData.mockReturnValueOnce(first.promise).mockReturnValueOnce(second.promise)
    const { result, rerender } = renderHook(
      ({ filters }) => useReportData('prospecting', filters),
      { initialProps: { filters: baseFilters } },
    )
    const nextFilters = { ...baseFilters, city: 'Campinas' }
    rerender({ filters: nextFilters })

    await act(async () => { second.resolve(report(2, nextFilters)) })
    await waitFor(() => expect(cohortTotal(result.current.data)).toBe(2))
    await act(async () => { first.resolve(report(99)) })

    expect(cohortTotal(result.current.data)).toBe(2)
    expect(result.current.data?.meta.filters.city).toBe('Campinas')
    expect(result.current.error).toBeNull()
  })

  it('publica loading do novo filtro antes do efeito, sem flash de estado vazio concluído', async () => {
    loadReportData.mockResolvedValue(report(7))
    const { result, rerender } = renderHook(
      ({ filters }) => useReportData('prospecting', filters),
      { initialProps: { filters: baseFilters } },
    )
    await waitFor(() => expect(cohortTotal(result.current.data)).toBe(7))

    loadReportData.mockReturnValue(new Promise<ReportData>(() => {}))
    rerender({ filters: { ...baseFilters, city: 'Campinas' } })
    expect(result.current.data).toBeNull()
    expect(result.current.loading).toBe(true)
  })

  it('limpa o snapshot ao trocar de escopo e não mistura visões', async () => {
    loadReportData.mockResolvedValue(report(7))
    const { result, rerender } = renderHook(
      ({ view, filters }) => useReportData(view, filters),
      { initialProps: { view: 'prospecting', filters: baseFilters } as {
        view: ReportView
        filters: ReportFilters
      } },
    )
    await waitFor(() => expect(cohortTotal(result.current.data)).toBe(7))

    loadReportData.mockReturnValue(new Promise<ReportData>(() => {}))
    rerender({ view: 'financial', filters: { period: 'today' } })

    expect(result.current.data).toBeNull()
    expect(result.current.loading).toBe(true)
    expect(result.current.error).toBeNull()
  })

  it('preserva o último snapshot quando a atualização do mesmo escopo falha', async () => {
    loadReportData.mockResolvedValueOnce(report(7)).mockRejectedValueOnce(new Error('Falha temporária.'))
    const { result } = renderHook(() => useReportData('prospecting', baseFilters))
    await waitFor(() => expect(cohortTotal(result.current.data)).toBe(7))

    act(() => { result.current.reload() })
    await waitFor(() => expect(result.current.error).toBe('Falha temporária.'))
    expect(cohortTotal(result.current.data)).toBe(7)
    expect(result.current.loading).toBe(false)

    loadReportData.mockResolvedValueOnce(report(8))
    act(() => { result.current.reload() })
    await waitFor(() => expect(cohortTotal(result.current.data)).toBe(8))
    expect(result.current.error).toBeNull()
  })

  it('não atualiza estado depois do unmount', async () => {
    const request = deferred<ReportData>()
    loadReportData.mockReturnValue(request.promise)
    const { unmount } = renderHook(() => useReportData('prospecting', baseFilters))
    unmount()
    stateUpdates.mockClear()

    await act(async () => { request.resolve(report(7)) })
    expect(stateUpdates).not.toHaveBeenCalled()
    expect(consoleError).not.toHaveBeenCalled()
    expect(consoleWarn).not.toHaveBeenCalled()
  })

  it('traduz rejeição que não é Error para mensagem explícita', async () => {
    loadReportData.mockRejectedValue('boom')
    const { result } = renderHook(() => useReportData('prospecting', baseFilters))
    await waitFor(() => expect(result.current.error).toBe('Erro ao carregar relatório.'))
    expect(result.current.data).toBeNull()
  })
})
