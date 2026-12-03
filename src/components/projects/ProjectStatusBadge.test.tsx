// @vitest-environment jsdom
import { cleanup, render, screen } from '@testing-library/react'
import { afterEach, describe, expect, it, vi } from 'vitest'
import { PROJECT_STATUSES } from '../../types/project'

const { getSettings } = vi.hoisted(() => ({ getSettings: vi.fn() }))
vi.mock('../../services/settingsService', () => ({ getSettings }))

import { DEFAULT_PREFERENCES } from '../../types/settings'
import { PreferencesProvider } from '../preferences/PreferencesProvider'
import { PROJECT_STATUS_LABELS, ProjectStatusBadge } from './ProjectStatusBadge'

afterEach(cleanup)

describe('ProjectStatusBadge', () => {
  it('renderiza todos os status de projeto com label próprio', () => {
    render(<div>{PROJECT_STATUSES.map((status) => <ProjectStatusBadge key={status} status={status} />)}</div>)
    for (const status of PROJECT_STATUSES) {
      expect(screen.getByText(PROJECT_STATUS_LABELS[status]).textContent).toBe(PROJECT_STATUS_LABELS[status])
    }
    expect(screen.queryByText('Em negociação')).toBeNull()
  })

  it('usa o rótulo de projeto preferido sem alterar o código do status', async () => {
    getSettings.mockResolvedValue({ preferences: {
      ...structuredClone(DEFAULT_PREFERENCES),
      projects: { ...structuredClone(DEFAULT_PREFERENCES.projects), statusLabels: {
        ...DEFAULT_PREFERENCES.projects.statusLabels, planning: 'Plano customizado',
      } },
    } })
    render(<PreferencesProvider><ProjectStatusBadge status="planning" /></PreferencesProvider>)
    expect((await screen.findByText('Plano customizado')).textContent).toBe('Plano customizado')
  })
})
