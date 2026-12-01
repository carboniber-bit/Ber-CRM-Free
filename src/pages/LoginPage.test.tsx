// @vitest-environment jsdom
import { cleanup, render, screen } from '@testing-library/react'
import type { Session, User } from '@supabase/supabase-js'
import { MemoryRouter, Route, Routes } from 'react-router-dom'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { AuthContext } from '../components/auth/authContext'
import { LoginPage } from './LoginPage'

// O arquivo não toca rede: signIn/signOut são mocks e a sessão é publicada pelo Provider.
vi.mock('../services/authService', () => ({
  signIn: vi.fn(),
  signOut: vi.fn(),
}))

function renderAt(path: string) {
  return render(
    <MemoryRouter initialEntries={[path]}>
      <AuthContext.Provider
        value={{
          session: {} as unknown as Session,
          user: { id: 'u1', email: 'eu@ber.dev' } as unknown as User,
          loading: false,
          signOut: vi.fn(),
        }}
      >
        <Routes>
          <Route path="/login" element={<LoginPage />} />
          <Route path="/" element={<h1>Dashboard</h1>} />
          <Route path="/equipe" element={<h1>Equipe</h1>} />
        </Routes>
      </AuthContext.Provider>
    </MemoryRouter>,
  )
}

afterEach(() => cleanup())
beforeEach(() => vi.clearAllMocks())

// Sessão viva: cada caso afirma para onde o LoginPage vai depois de ler ?next=.
describe('LoginPage ?next=', () => {
  it('aceita destino interno', async () => {
    renderAt('/login?next=%2Fequipe')
    expect(await screen.findByRole('heading', { name: 'Equipe' })).toBeTruthy()
  })

  it('rejeita URL absoluta externa e cai no default', async () => {
    renderAt('/login?next=https%3A%2F%2Fevil.tld')
    expect(await screen.findByRole('heading', { name: 'Dashboard' })).toBeTruthy()
  })

  it('rejeita protocol-relative //evil.tld', async () => {
    renderAt('/login?next=%2F%2Fevil.tld%2Fequipe')
    expect(await screen.findByRole('heading', { name: 'Dashboard' })).toBeTruthy()
  })

  // F2 (I-2): depois de uma decodagem a URL vira "/<TAB>/evil.tld"; o parser WHATWG descarta o
  // TAB e colapsa em "//evil.tld" — externo. Sem o guard, o Navigate lança no render.
  it('rejeita caminho com TAB embutido que colapsa em host externo', async () => {
    renderAt('/login?next=%2F%09%2Fevil.tld')
    expect(await screen.findByRole('heading', { name: 'Dashboard' })).toBeTruthy()
  })

  it('rejeita /\\evil.tld', async () => {
    renderAt('/login?next=%2F%5Cevil.tld')
    expect(await screen.findByRole('heading', { name: 'Dashboard' })).toBeTruthy()
  })

  it('sem next vai para o default', async () => {
    renderAt('/login')
    expect(await screen.findByRole('heading', { name: 'Dashboard' })).toBeTruthy()
  })
})
