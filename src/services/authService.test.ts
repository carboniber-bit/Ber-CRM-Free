import { describe, expect, it, vi } from 'vitest'
import { signUp, translateAuthError } from './authService'

// F6 (M-4): mock de módulo no padrão do repo (vi.hoisted + vi.mock, como teamService.test.ts
// faz com '../lib/db'). Não vaza para os casos de translateAuthError — função pura, sem supabase.
const supabaseAuth = vi.hoisted(() => ({
  signUp: vi.fn(),
  signInWithPassword: vi.fn(),
  signOut: vi.fn(),
}))
vi.mock('../lib/supabase', () => ({
  supabase: { auth: supabaseAuth },
  isSupabaseConfigured: true,
  supabaseUrl: 'http://supabase.test',
  supabaseAnonKey: 'anon-key-test',
}))

describe('translateAuthError', () => {
  it('traduz credenciais inválidas', () => {
    expect(translateAuthError('Invalid login credentials')).toBe('E-mail ou senha incorretos.')
  })

  it('traduz e-mail ainda não confirmado', () => {
    expect(translateAuthError('Email not confirmed')).toBe('E-mail ainda não confirmado. Verifique sua caixa de entrada.')
  })

  it('traduz limite de tentativas', () => {
    expect(translateAuthError('Request rate limit exceeded')).toBe('Muitas tentativas. Aguarde um momento e tente novamente.')
  })

  it('traduz falha de conexão', () => {
    expect(translateAuthError('Failed to fetch')).toBe('Falha de conexão com o Supabase. Verifique a URL e sua internet.')
  })

  it('traduz e-mail já registrado', () => {
    expect(translateAuthError('User with this email has already been registered')).toBe('Este e-mail já tem uma conta.')
  })

  it('traduz senha curta demais', () => {
    expect(translateAuthError('Password should be at least 6 characters')).toBe('A senha precisa ter pelo menos 6 caracteres.')
  })

  it('traduz e-mail inválido', () => {
    expect(translateAuthError('Invalid email address')).toBe('E-mail inválido.')
  })

  it('traduz cadastro desativado no projeto', () => {
    expect(translateAuthError('Signups not allowed for this project')).toBe('Cadastro de contas está desativado neste projeto. Peça ao administrador.')
  })

  it('cai no fallback neutro para mensagem desconhecida', () => {
    expect(translateAuthError('unexpected server payload')).toBe('Não foi possível concluir. Tente novamente.')
  })
})

// A chave `full_name` é exatamente a que o trigger handle_new_user copia para
// public.profiles.full_name (supabase/migrations/0001_profiles.sql:34-42). Se for renomeada,
// o membro aparece sem nome para a equipe — nada mais cairia.
describe('signUp', () => {
  it('manda full_name no metadata e entra direto quando há sessão', async () => {
    supabaseAuth.signUp.mockResolvedValueOnce({ data: { session: {} }, error: null })
    await expect(signUp('a@b.dev', 'secret123', 'Nome')).resolves.toEqual({ needsConfirmation: false })
    expect(supabaseAuth.signUp).toHaveBeenCalledWith({
      email: 'a@b.dev',
      password: 'secret123',
      options: { data: { full_name: 'Nome' } },
    })
  })

  it('reporta needsConfirmation quando o projeto exige confirmação de e-mail', async () => {
    supabaseAuth.signUp.mockResolvedValueOnce({ data: { session: null }, error: null })
    await expect(signUp('a@b.dev', 'secret123', 'Nome')).resolves.toEqual({ needsConfirmation: true })
  })
})
