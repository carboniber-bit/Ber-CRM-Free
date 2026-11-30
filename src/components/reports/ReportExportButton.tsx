import { useLayoutEffect, useRef, useState } from 'react'
import { Download } from 'lucide-react'
import { exportReport } from '../../services/reportService'
import type {
  ReportExportFile, ReportExportModule, ReportFilters, ReportView,
} from '../../types/report'
import { Button } from '../ui/Button'
import { Card } from '../ui/Card'

const MODULES: Record<ReportView, ReportExportModule[]> = {
  prospecting: ['leads'], opportunities: ['opportunities'], clients: ['clients'],
  projects: ['projects'], financial: ['receipts', 'expenses'], consolidated: ['consolidated'],
}

const LABELS: Record<ReportExportModule, string> = {
  leads: 'Leads', opportunities: 'Oportunidades', clients: 'Clientes', projects: 'Projetos',
  receipts: 'Recebimentos e estornos', expenses: 'Despesas', consolidated: 'Consolidado',
}

interface ReportExportButtonProps {
  view: ReportView
  filters: ReportFilters
}

export function ReportExportButton({ view, filters }: ReportExportButtonProps) {
  const available = MODULES[view]
  const [selection, setSelection] = useState<{ view: ReportView; module: ReportExportModule }>({
    view, module: available[0],
  })
  const module = selection.view === view && available.includes(selection.module)
    ? selection.module
    : available[0]
  const [exporting, setExporting] = useState(false)
  const [progress, setProgress] = useState<{ loaded: number; total: number } | null>(null)
  const [error, setError] = useState<string | null>(null)
  const [completed, setCompleted] = useState<ReportExportFile | null>(null)
  const activeRef = useRef(false)
  const requestVersion = useRef(0)
  const scopeKey = JSON.stringify(filters)

  useLayoutEffect(() => {
    requestVersion.current += 1
    activeRef.current = false
    setExporting(false)
    setProgress(null)
    setError(null)
    setCompleted(null)
    activeRef.current = true
    return () => {
      activeRef.current = false
      requestVersion.current += 1
    }
  }, [view, scopeKey])

  const download = (file: ReportExportFile) => {
    const url = URL.createObjectURL(new Blob([file.csv], { type: 'text/csv;charset=utf-8' }))
    const anchor = document.createElement('a')
    anchor.href = url
    anchor.download = file.fileName
    document.body.appendChild(anchor)
    anchor.click()
    anchor.remove()
    URL.revokeObjectURL(url)
  }

  const run = async () => {
    const version = requestVersion.current + 1
    requestVersion.current = version
    activeRef.current = true
    setExporting(true)
    setError(null)
    setCompleted(null)
    setProgress({ loaded: 0, total: 0 })
    try {
      const file = await exportReport(module, filters, (loaded, total) => {
        if (activeRef.current && requestVersion.current === version) setProgress({ loaded, total })
      })
      if (!activeRef.current || requestVersion.current !== version) return
      download(file)
      setCompleted(file)
    } catch (cause) {
      if (!activeRef.current || requestVersion.current !== version) return
      setError(cause instanceof Error ? cause.message : 'Erro ao exportar relatório.')
    } finally {
      if (activeRef.current && requestVersion.current === version) setExporting(false)
    }
  }

  return (
    <Card title="Exportar CSV">
      <div className="flex flex-wrap items-end gap-3">
        <label className="text-sm text-muted">
          Módulo
          <select className="mt-1 block rounded-xl border border-line bg-bg px-3 py-2 text-ink"
            value={module} disabled={exporting}
            onChange={(event) => setSelection({ view, module: event.target.value as ReportExportModule })}>
            {available.map((item) => <option key={item} value={item}>{LABELS[item]}</option>)}
          </select>
        </label>
        <Button aria-label="Exportar CSV" loading={exporting} onClick={() => { void run() }}>
          <Download className="h-4 w-4" /> Exportar CSV
        </Button>
      </div>
      {progress && exporting && (
        <p role="status" className="mt-3 text-xs text-muted">
          {progress.total > 0 ? `${progress.loaded} de ${progress.total} registros` : 'Preparando exportação…'}
        </p>
      )}
      {completed && <p role="status" className="mt-3 text-xs text-mint">Download de {completed.total} registro(s) concluído.</p>}
      {error && <p role="alert" className="mt-3 text-sm text-danger">{error}</p>}
    </Card>
  )
}
