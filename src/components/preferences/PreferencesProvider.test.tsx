// @vitest-environment jsdom
// src/components/preferences/PreferencesProvider.test.tsx
import { cleanup, fireEvent, render, screen } from '@testing-library/react'
import { afterEach, describe, expect, it, vi } from 'vitest'
import { DEFAULT_PREFERENCES, DEFAULT_SETTINGS, type UserSettings } from '../../types/settings'

const { getSettings, saveConfiguration } = vi.hoisted(() => ({ getSettings: vi.fn(), saveConfiguration: vi.fn() }))
vi.mock('../../services/settingsService', () => ({ getSettings, saveConfiguration }))

import { PreferencesProvider, usePreferences } from './PreferencesProvider'

function Density() {
  const { preferences, loading } = usePreferences()
  return <span>{loading ? 'carregando' : preferences.ui.density}</span>
}

function SaveDensity() {
  const { preferences, updatePreferences } = usePreferences()
  const next = { ...preferences, ui: { ...preferences.ui, density: 'compact' as const } }
  return <>
    <span>densidade: {preferences.ui.density}</span>
    <button type="button" onClick={() => void saveConfiguration('Ana', DEFAULT_SETTINGS.service_prices, '', next, true)
      .then((saved: UserSettings) => updatePreferences(saved.preferences))}>
      Salvar densidade
    </button>
  </>
}

afterEach(cleanup)

describe('PreferencesProvider', () => {
  it('usa defaults sem provedor e carrega preferências salvas', async () => {
    getSettings.mockResolvedValue({ owner_id: 'owner', service_prices: {}, whatsapp_template: '', preferences: {
      ...structuredClone(DEFAULT_PREFERENCES), ui: { ...DEFAULT_PREFERENCES.ui, density: 'compact' },
    } })
    render(<PreferencesProvider><Density /></PreferencesProvider>)
    expect((await screen.findByText('compact')).textContent).toBe('compact')
    expect(getSettings).toHaveBeenCalledTimes(1)
  })

  it('mantém defaults quando a leitura falha', async () => {
    getSettings.mockRejectedValue(new Error('offline'))
    render(<PreferencesProvider><Density /></PreferencesProvider>)
    expect((await screen.findByText('comfortable')).textContent).toBe('comfortable')
  })

  it('atualiza o consumidor depois de salvar sem remontar o provedor', async () => {
    const initial = { ...structuredClone(DEFAULT_PREFERENCES), ui: { ...DEFAULT_PREFERENCES.ui, density: 'comfortable' as const } }
    const saved = { ...initial, ui: { ...initial.ui, density: 'compact' as const } }
    getSettings.mockResolvedValueOnce({ preferences: initial })
    saveConfiguration.mockResolvedValue({ preferences: saved })
    render(<PreferencesProvider><SaveDensity /></PreferencesProvider>)
    expect((await screen.findByText('densidade: comfortable')).textContent).toBe('densidade: comfortable')
    fireEvent.click(screen.getByRole('button', { name: 'Salvar densidade' }))
    expect((await screen.findByText('densidade: compact')).textContent).toBe('densidade: compact')
    expect(saveConfiguration).toHaveBeenCalledTimes(1)
    expect(getSettings).toHaveBeenCalledTimes(1)
  })
})
