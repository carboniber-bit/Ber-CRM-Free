import { useState } from 'react'
import { Button } from '../ui/Button'
import {
  confirmOpportunityRecalculation, previewOpportunityRecalculation,
  type OpportunityRecalculationPreview,
} from '../../services/settingsService'
import type { ScoringThresholds } from '../../lib/opportunity'

function sameThresholds(left: ScoringThresholds, right: ScoringThresholds): boolean {
  return left.veryHigh === right.veryHigh && left.high === right.high && left.medium === right.medium
}

export function OpportunityRecalculationCard({ thresholds }: { thresholds: ScoringThresholds }) {
  const [preview, setPreview] = useState<OpportunityRecalculationPreview | null>(null)
  const [busy, setBusy] = useState(false)
  const [message, setMessage] = useState('')
  const [error, setError] = useState('')
  const canConfirm = preview !== null
    && sameThresholds(preview.thresholds, thresholds)
    && preview.affected > 0

  async function calculate() {
    setBusy(true); setError(''); setMessage(''); setPreview(null)
    try {
      setPreview(await previewOpportunityRecalculation())
    } catch (cause) {
      setError(cause instanceof Error ? cause.message : 'Não foi possível calcular a prévia.')
    } finally { setBusy(false) }
  }

  async function confirm() {
    if (!preview || !canConfirm) return
    setBusy(true); setError('')
    try {
      const updated = await confirmOpportunityRecalculation(preview)
      setPreview(null); setMessage(`${updated} oportunidade(s) reclassificada(s).`)
    } catch (cause) {
      setError(cause instanceof Error ? cause.message : 'Não foi possível recalcular.')
    } finally { setBusy(false) }
  }

  return <section className="rounded-xl border border-line p-4">
    <h3 className="font-semibold">Recalcular prioridades salvas</h3>
    <p className="text-sm text-muted">Usa os thresholds salvos. Não recalcula o score nem altera necessidades.</p>
    <div className="mt-3 flex gap-2">
      <Button type="button" variant="outline" loading={busy} onClick={() => void calculate()}>Calcular prévia</Button>
      <Button type="button" disabled={busy || !canConfirm} onClick={() => void confirm()}>Confirmar recálculo</Button>
    </div>
    {preview && <p className="mt-2 text-sm">{preview.affected} registro(s) mudariam de prioridade.</p>}
    {message && <p role="status" className="mt-2 text-sm text-mint">{message}</p>}
    {error && <p role="alert" className="mt-2 text-sm text-danger">{error}</p>}
  </section>
}
