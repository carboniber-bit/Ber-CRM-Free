import { createContext, useCallback, useContext, useEffect, useMemo, useState, type ReactNode } from 'react'
import { getSettings } from '../../services/settingsService'
import { DEFAULT_PREFERENCES, type UserPreferences } from '../../types/settings'

interface PreferencesContextValue {
  preferences: UserPreferences
  loading: boolean
  refresh: () => Promise<void>
  updatePreferences: (next: UserPreferences) => void
}

const PreferencesContext = createContext<PreferencesContextValue>({
  preferences: DEFAULT_PREFERENCES,
  loading: false,
  refresh: async () => undefined,
  updatePreferences: () => undefined,
})

export function PreferencesProvider({ children }: { children: ReactNode }) {
  const [preferences, setPreferences] = useState<UserPreferences>(() => structuredClone(DEFAULT_PREFERENCES))
  const [loading, setLoading] = useState(true)

  const refresh = useCallback(async () => {
    setLoading(true)
    try {
      const settings = await getSettings()
      setPreferences(settings.preferences)
    } catch {
      setPreferences(structuredClone(DEFAULT_PREFERENCES))
    } finally {
      setLoading(false)
    }
  }, [])

  const updatePreferences = useCallback((next: UserPreferences) => setPreferences(next), [])
  useEffect(() => { void refresh() }, [refresh])
  const value = useMemo(() => ({ preferences, loading, refresh, updatePreferences }), [preferences, loading, refresh, updatePreferences])
  return <PreferencesContext.Provider value={value}>{children}</PreferencesContext.Provider>
}

export function usePreferences(): PreferencesContextValue {
  return useContext(PreferencesContext)
}
