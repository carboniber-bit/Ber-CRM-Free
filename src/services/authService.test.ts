import { describe, expect, it } from 'vitest'
import { translateAuthError } from './authService'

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
