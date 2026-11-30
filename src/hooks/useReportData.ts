import { useCallback, useEffect, useMemo, useRef, useState } from 'react'
import { normalizeReportFilters } from '../lib/reports'
import { loadReportData } from '../services/reportService'
import type { ReportData, ReportFilters, ReportView } from '../types/report'

interface ReportSnapshot {
  view: ReportView
  scopeKey: string
  data: ReportData
}

interface ScopedError {
  view: ReportView
  scopeKey: string
  message: string
}

interface ScopedLoading {
  view: ReportView
  scopeKey: string
  value: boolean
}

export interface UseReportDataResult {
  data: ReportData | null
  loading: boolean
  error: string | null
  reload: () => void
}

export function useReportData(view: ReportView, input: ReportFilters): UseReportDataResult {
  const filters = useMemo(() => normalizeReportFilters(view, input), [view, input])
  const scopeKey = JSON.stringify(filters)
  const [snapshot, setSnapshot] = useState<ReportSnapshot | null>(null)
  const snapshotRef = useRef<ReportSnapshot | null>(null)
  const [scopedError, setScopedError] = useState<ScopedError | null>(null)
  const [loadingState, setLoadingState] = useState<ScopedLoading>({ view, scopeKey, value: true })
  const [reloadToken, setReloadToken] = useState(0)
  const requestVersion = useRef(0)
  const activeRef = useRef(false)

  useEffect(() => {
    const version = requestVersion.current + 1
    requestVersion.current = version
    activeRef.current = true
    const current = snapshotRef.current
    if (!current || current.view !== view || current.scopeKey !== scopeKey) {
      snapshotRef.current = null
      setSnapshot(null)
      setScopedError(null)
    }
    setLoadingState({ view, scopeKey, value: true })

    void loadReportData(view, filters).then(
      (data) => {
        if (!activeRef.current || requestVersion.current !== version) return
        const next = { view, scopeKey, data }
        snapshotRef.current = next
        setSnapshot(next)
        setScopedError(null)
        setLoadingState({ view, scopeKey, value: false })
      },
      (cause: unknown) => {
        if (!activeRef.current || requestVersion.current !== version) return
        setScopedError({
          view, scopeKey,
          message: cause instanceof Error ? cause.message : 'Erro ao carregar relatório.',
        })
        setLoadingState({ view, scopeKey, value: false })
      },
    )

    return () => { activeRef.current = false }
  }, [view, filters, scopeKey, reloadToken])

  const reload = useCallback(() => {
    setReloadToken((token) => token + 1)
  }, [])

  const matchesScope = snapshot?.view === view && snapshot.scopeKey === scopeKey
  const error = scopedError && scopedError.view === view && scopedError.scopeKey === scopeKey
    ? scopedError.message
    : null
  const loading = loadingState.view === view && loadingState.scopeKey === scopeKey
    ? loadingState.value
    : true
  return { data: snapshot && matchesScope ? snapshot.data : null, loading, error, reload }
}
