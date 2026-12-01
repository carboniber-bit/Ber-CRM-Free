// @vitest-environment jsdom
import { act, cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react'
import { MemoryRouter, Route, Routes } from 'react-router-dom'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { signUp } from '../services/authService'
import { SignupPage } from './SignupPage'

vi.mock('../services/authService', () => ({
  signUp: vi.fn(),
}))

const token = 'abcdef0123456789abcdef0123456789'

function renderPage(path = `/criar-conta?email=irmao%40ber.dev&invite=${token}`) {
  return render(
    <MemoryRouter initialEntries={[path]}>
      <Routes>
        <Route path="/criar-conta" element={<SignupPage />} />
        <Route path="/convite/:token" element={<h1>Convite</h1>} />
        <Route path="/" element={<h1>Dashboard</h1>} />
      </Routes>
    </MemoryRouter>,
  )
}

afterEach(() => cleanup())
beforeEach(() => vi.clearAllMocks())

describe('SignupPage', () => {
  it('pré-preenche o e-mail vindo do convite', async () => {
    renderPage()
    expect((await screen.findByLabelText('E-mail') as HTMLInputElement).value).toBe('irmao@ber.dev')
  })

  it('não chama o serviço quando as senhas diferem', async () => {
    renderPage('/criar-conta')
    fireEvent.change(screen.getByLabelText('Nome'), { target: { value: 'Irmão' } })
    fireEvent.change(screen.getByLabelText('E-mail'), { target: { value: 'a@b.dev' } })
    fireEvent.change(screen.getByLabelText('Senha'), { target: { value: 'secret123' } })
    fireEvent.change(screen.getByLabelText('Repetir senha'), { target: { value: 'secret124' } })
    await act(async () => {
      fireEvent.click(screen.getByRole('button', { name: 'Criar conta' }))
    })
    expect(screen.getByRole('alert').textContent).toContain('As senhas não coincidem.')
    expect(signUp).not.toHaveBeenCalled()
  })

  // Um caso por validação: o `handleSubmit` do Step 8 sai em ordem (nome → e-mail → senha →
  // confirmação), então um teste sem nome preencher jamais veria 'As senhas não coincidem.'.
  it('exige nome antes de chamar o serviço', async () => {
    renderPage('/criar-conta')
    fireEvent.change(screen.getByLabelText('E-mail'), { target: { value: 'a@b.dev' } })
    fireEvent.change(screen.getByLabelText('Senha'), { target: { value: 'secret123' } })
    fireEvent.change(screen.getByLabelText('Repetir senha'), { target: { value: 'secret123' } })
    await act(async () => {
      fireEvent.click(screen.getByRole('button', { name: 'Criar conta' }))
    })
    expect(screen.getByRole('alert').textContent).toContain('Informe seu nome')
    expect(signUp).not.toHaveBeenCalled()
  })

  it('não afirma que a conta está pronta quando a confirmação de e-mail falta', async () => {
    vi.mocked(signUp).mockResolvedValue({ needsConfirmation: true })
    renderPage()
    fireEvent.change(screen.getByLabelText('Nome'), { target: { value: 'Irmão' } })
    fireEvent.change(screen.getByLabelText('E-mail'), { target: { value: 'irmao@ber.dev' } })
    fireEvent.change(screen.getByLabelText('Senha'), { target: { value: 'secret123' } })
    fireEvent.change(screen.getByLabelText('Repetir senha'), { target: { value: 'secret123' } })
    await act(async () => {
      fireEvent.click(screen.getByRole('button', { name: 'Criar conta' }))
    })
    await waitFor(() => expect(signUp).toHaveBeenCalledWith('irmao@ber.dev', 'secret123', 'Irmão'))
    expect(await screen.findByText(/confirmação de e-mail/)).toBeTruthy()
    expect(screen.getByRole('link', { name: /Voltar para o convite/ }).getAttribute('href'))
      .toBe(`/convite/${token}`)
    expect(screen.queryByRole('heading', { name: 'Dashboard' })).toBeNull()
  })

  it('entra direto quando o projeto não exige confirmação e não há convite', async () => {
    vi.mocked(signUp).mockResolvedValue({ needsConfirmation: false })
    renderPage('/criar-conta')
    fireEvent.change(screen.getByLabelText('Nome'), { target: { value: 'Amigo' } })
    fireEvent.change(screen.getByLabelText('E-mail'), { target: { value: 'amigo@ber.dev' } })
    fireEvent.change(screen.getByLabelText('Senha'), { target: { value: 'secret123' } })
    fireEvent.change(screen.getByLabelText('Repetir senha'), { target: { value: 'secret123' } })
    await act(async () => {
      fireEvent.click(screen.getByRole('button', { name: 'Criar conta' }))
    })
    expect(await screen.findByRole('heading', { name: 'Dashboard' })).toBeTruthy()
  })

  // F1 (I-1): com ?invite= e projeto que autoconfirma, a conta já entra logada — o caminho
  // útil é o convite, não a tela muda no formulário.
  it('leva de volta ao convite quando a conta já entra confirmada', async () => {
    vi.mocked(signUp).mockResolvedValue({ needsConfirmation: false })
    renderPage()
    fireEvent.change(screen.getByLabelText('Nome'), { target: { value: 'Irmão' } })
    fireEvent.change(screen.getByLabelText('E-mail'), { target: { value: 'irmao@ber.dev' } })
    fireEvent.change(screen.getByLabelText('Senha'), { target: { value: 'secret123' } })
    fireEvent.change(screen.getByLabelText('Repetir senha'), { target: { value: 'secret123' } })
    await act(async () => {
      fireEvent.click(screen.getByRole('button', { name: 'Criar conta' }))
    })
    expect(await screen.findByRole('heading', { name: 'Convite' })).toBeTruthy()
  })

  it('mostra a mensagem do servidor sem maquiar', async () => {
    vi.mocked(signUp).mockRejectedValue(new Error('Este e-mail já tem uma conta.'))
    renderPage('/criar-conta')
    fireEvent.change(screen.getByLabelText('Nome'), { target: { value: 'Amigo' } })
    fireEvent.change(screen.getByLabelText('E-mail'), { target: { value: 'amigo@ber.dev' } })
    fireEvent.change(screen.getByLabelText('Senha'), { target: { value: 'secret123' } })
    fireEvent.change(screen.getByLabelText('Repetir senha'), { target: { value: 'secret123' } })
    await act(async () => {
      fireEvent.click(screen.getByRole('button', { name: 'Criar conta' }))
    })
    expect((await screen.findByRole('alert')).textContent).toContain('Este e-mail já tem uma conta.')
  })
})
