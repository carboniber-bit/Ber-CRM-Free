import { supabase } from '../lib/supabase'

const NOT_CONFIGURED =
  'Supabase não configurado. Preencha VITE_SUPABASE_URL e VITE_SUPABASE_ANON_KEY no .env.local.'

export function translateAuthError(message: string): string {
  if (message.includes('Invalid login credentials')) return 'E-mail ou senha incorretos.'
  if (message.includes('Email not confirmed')) return 'E-mail ainda não confirmado. Verifique sua caixa de entrada.'
  if (message.includes('rate limit')) return 'Muitas tentativas. Aguarde um momento e tente novamente.'
  if (message.includes('already been registered')) return 'Este e-mail já tem uma conta.'
  if (message.includes('Password should be at least')) return 'A senha precisa ter pelo menos 6 caracteres.'
  if (message.includes('Invalid email address')) return 'E-mail inválido.'
  if (message.includes('Signups not allowed')) return 'Cadastro de contas está desativado neste projeto. Peça ao administrador.'
  if (message.includes('Failed to fetch') || message.includes('fetch')) return 'Falha de conexão com o Supabase. Verifique a URL e sua internet.'
  return 'Não foi possível concluir. Tente novamente.'
}

export async function signIn(email: string, password: string): Promise<void> {
  if (!supabase) throw new Error(NOT_CONFIGURED)
  const { error } = await supabase.auth.signInWithPassword({ email, password })
  if (error) throw new Error(translateAuthError(error.message))
}

export async function signUp(
  email: string,
  password: string,
  fullName: string,
): Promise<{ needsConfirmation: boolean }> {
  if (!supabase) throw new Error(NOT_CONFIGURED)
  const { data, error } = await supabase.auth.signUp({
    email,
    password,
    // O trigger handle_new_user (supabase/migrations/0001_profiles.sql:34-42) copia exatamente
    // esta chave para public.profiles.full_name. Sem ela o membro aparece sem nome para a equipe.
    options: { data: { full_name: fullName } },
  })
  if (error) throw new Error(translateAuthError(error.message))
  return { needsConfirmation: !data.session }
}

export async function signOut(): Promise<void> {
  if (!supabase) return
  const { error } = await supabase.auth.signOut()
  if (error) throw new Error('Não foi possível sair. Tente novamente.')
}