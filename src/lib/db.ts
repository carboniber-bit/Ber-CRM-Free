import type { SupabaseClient } from '@supabase/supabase-js'
import { supabase } from './supabase'

export const NOT_CONFIGURED =
  'Supabase não configurado. Preencha VITE_SUPABASE_URL e VITE_SUPABASE_ANON_KEY no .env.local.'

export function requireSupabase(): SupabaseClient {
  if (!supabase) throw new Error(NOT_CONFIGURED)
  return supabase
}

// #353: o RPC da 0011 já escreve a frase humana no registro do projeto (`raise exception ... using
// errcode`); reescrevê-la aqui criaria um segundo texto para a mesma condição — o `grep 'Equipe não
// ativa'` do plano passaria a achar duas verdades. Marcadores, não frases inteiras: a resposta do
// Postgres chega com contexto em volta. `error.code` não serve: `throwDbError` recebe `{ message }`.
// Camada genérica: preserva a mensagem crua para quem chama `throwDbError` direto (clientService,
// expenseService, contractService, activityService, painéis). `teamService.TEAM_DOMAIN_ERRORS` já
// normaliza para a frase canônica nas RPCs de equipe e chega aqui só quando nada casa — por isso os
// marcadores se sobrepõem de propósito, e mexer numa lista sem olhar a outra é o risco ancorado aqui.
const PASSTHROUGH_MARKERS = ['Equipe não ativa', 'Nenhuma equipe ativa', 'Ative sua equipe', 'Sessão autenticada necessária'] as const

export function translateDbError(message: string): string {
  if (message.includes('permission denied')) return 'Sem permissão no banco. Verifique se a migration foi executada (grants/RLS).'
  if (message.includes('Failed to fetch') || message.includes('fetch')) return 'Falha de conexão com o Supabase. Verifique sua internet.'
  if (message.includes('duplicate key')) return 'Registro duplicado.'
  if (message.includes('row-level security')) return 'Acesso negado pelas regras de segurança (RLS).'
  // Depois dos quatro ramos: um `duplicate key` que também carregue um marcador fica no ramo dele.
  for (const marker of PASSTHROUGH_MARKERS) {
    if (message.includes(marker)) return message
  }
  return 'Não foi possível concluir a operação. Tente novamente.'
}

export function throwDbError(error: { message: string } | null): void {
  if (error) throw new Error(translateDbError(error.message))
}
