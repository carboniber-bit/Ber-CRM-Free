// @vitest-environment jsdom
import { cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import type { ScoringThresholds } from '../../lib/opportunity'

const { previewOpportunityRecalculation, confirmOpportunityRecalculation } = vi.hoisted(() => ({
  previewOpportunityRecalculation: vi.fn(),
  confirmOpportunityRecalculation: vi.fn(),
}))
vi.mock('../../services/settingsService', () => ({
  previewOpportunityRecalculation,
  confirmOpportunityRecalculation,
}))

import { OpportunityRecalculationCard } from './OpportunityRecalculationCard'
import type { OpportunityRecalculationPreview } from '../../services/settingsService'

const thresholds: ScoringThresholds = { veryHigh: 80, high: 60, medium: 40 }
const preview: OpportunityRecalculationPreview = {
  affected: 2,
  byPriority: { alta: 2 },
  thresholds,
  token: 'b'.repeat(64),
}
const confirmButton = () => screen.getByRole('button', { name: 'Confirmar recálculo' }) as HTMLButtonElement

afterEach(cleanup)

beforeEach(() => {
  previewOpportunityRecalculation.mockReset()
  confirmOpportunityRecalculation.mockReset()
  previewOpportunityRecalculation.mockResolvedValue(preview)
  confirmOpportunityRecalculation.mockResolvedValue(2)
})

describe('OpportunityRecalculationCard', () => {
  it('preserva thresholds/token da prévia e envia o objeto completo na confirmação', async () => {
    render(<OpportunityRecalculationCard thresholds={thresholds} />)
    fireEvent.click(screen.getByRole('button', { name: 'Calcular prévia' }))
    expect(await screen.findByText('2 registro(s) mudariam de prioridade.')).toBeTruthy()
    expect(previewOpportunityRecalculation).toHaveBeenCalledWith()

    fireEvent.click(confirmButton())
    await waitFor(() => expect(confirmOpportunityRecalculation).toHaveBeenCalledWith(preview))
  })

  it('desabilita a confirmação quando thresholds mudam e só libera após nova prévia', async () => {
    const changed: ScoringThresholds = { veryHigh: 75, high: 55, medium: 35 }
    previewOpportunityRecalculation
      .mockResolvedValueOnce(preview)
      .mockResolvedValueOnce({ ...preview, thresholds: changed })
    const { rerender } = render(<OpportunityRecalculationCard thresholds={thresholds} />)
    fireEvent.click(screen.getByRole('button', { name: 'Calcular prévia' }))
    await screen.findByText('2 registro(s) mudariam de prioridade.')

    rerender(<OpportunityRecalculationCard thresholds={changed} />)
    expect(confirmButton().disabled).toBe(true)
    expect(confirmOpportunityRecalculation).not.toHaveBeenCalled()

    fireEvent.click(screen.getByRole('button', { name: 'Calcular prévia' }))
    await waitFor(() => expect(confirmButton().disabled).toBe(false))
  })
})
