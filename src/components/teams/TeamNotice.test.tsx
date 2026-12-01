// @vitest-environment jsdom
import { cleanup, render, screen } from '@testing-library/react'
import { MemoryRouter } from 'react-router-dom'
import { afterEach, describe, expect, it } from 'vitest'
import { TeamContext, type TeamContextValue } from './teamContext'
import { TeamNotice } from './TeamNotice'

function renderNotice(overrides: Partial<TeamContextValue> = {}) {
  const value: TeamContextValue = {
    snapshot: null,
    team: null,
    members: [],
    invites: [],
    loading: false,
    error: null,
    refresh: async () => {},
    ...overrides,
  }
  return render(
    <MemoryRouter>
      <TeamContext.Provider value={value}>
        <TeamNotice />
      </TeamContext.Provider>
    </MemoryRouter>,
  )
}

describe('TeamNotice', () => {
  afterEach(() => cleanup())

  it('avisa quando a carga terminou e a conta não tem equipe', () => {
    renderNotice()
    const notice = screen.getByRole('status')
    expect(notice.textContent).toContain('ainda não pertence a uma equipe')
    expect(notice.textContent).toContain('Crie uma equipe ou aceite um convite')
    expect(notice.querySelector('svg')?.getAttribute('aria-hidden')).toBe('true')
    expect(notice.querySelector('a')?.getAttribute('href')).toBe('/equipe')
  })

  it('some quando existe equipe ativa', () => {
    renderNotice({
      snapshot: {
        team: {
          id: 'team-1', name: 'Ber Studio', founder_user_id: 'u1',
          created_at: '2026-11-20T12:00:00Z', updated_at: '2026-11-20T12:00:00Z',
        },
        members: [], invites: [], generated_at: '2026-11-30T12:00:00Z',
      },
      team: {
        id: 'team-1', name: 'Ber Studio', founder_user_id: 'u1',
        created_at: '2026-11-20T12:00:00Z', updated_at: '2026-11-20T12:00:00Z',
      },
    })
    expect(screen.queryByRole('status')).toBeNull()
  })

  it('não aparece enquanto o snapshot carrega nem quando a carga falhou', () => {
    renderNotice({ loading: true })
    expect(screen.queryByRole('status')).toBeNull()
    cleanup()
    renderNotice({ error: 'Falha de conexão com o Supabase. Verifique sua internet.' })
    expect(screen.queryByRole('status')).toBeNull()
  })
})
