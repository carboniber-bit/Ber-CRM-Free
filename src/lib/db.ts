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

// Sentinela ≠ marcador. As duas strings abaixo são IDENTIFICADORES de máquina que o banco levanta
// quando um guard de lead convertido recusa o valor (`raise exception 'CONVERTED_LEAD_*' using
// errcode = '23514'` em 0006:27,30, copiado literal em 0011:1319,1322): nenhum dos dois arquivos
// promete essas frases ao usuário, então a frase humana mora aqui e não no SQL. Corrigir no SQL
// estava fora de questão porque as cópias compartilham a constraint — trocar só a de 0011 daria duas
// mensagens para o mesmo erro. `grep -rn CONVERTED_LEAD supabase/` devolve as duas em cada cópia e
// nenhum consumidor em `src/` antes deste ramo: sem ele, o `leadService.updateLead` (escrita direta)
// entregava o genérico da última linha desta função para um lead convertido.
const CONVERTED_LEAD_SENTINELS = [
  ['CONVERTED_LEAD_CONTRACT_LOCKED', 'Este lead já foi convertido: o valor contratado se edita no cliente.'],
  ['CONVERTED_LEAD_RECEIVED_LOCKED', 'Este lead já foi convertido: os recebimentos se lançam no cliente.'],
] as const

export function translateDbError(message: string): string {
  if (message.includes('permission denied')) return 'Sem permissão no banco. Verifique se a migration foi executada (grants/RLS).'
  if (message.includes('Failed to fetch') || message.includes('fetch')) return 'Falha de conexão com o Supabase. Verifique sua internet.'
  if (message.includes('duplicate key')) return 'Registro duplicado.'
  if (message.includes('row-level security')) return 'Acesso negado pelas regras de segurança (RLS).'
  // Depois dos quatro ramos, junto ao passthrough: uma sentinela que também chegue embrulhada num
  // `duplicate key` fica no ramo do banco, pela mesma razão da linha seguinte.
  for (const [sentinel, phrase] of CONVERTED_LEAD_SENTINELS) {
    if (message.includes(sentinel)) return phrase
  }
  // Depois dos quatro ramos: um `duplicate key` que também carregue um marcador fica no ramo dele.
  for (const marker of PASSTHROUGH_MARKERS) {
    if (message.includes(marker)) return message
  }
  return 'Não foi possível concluir a operação. Tente novamente.'
}

export function throwDbError(error: { message: string } | null): void {
  if (error) throw new Error(translateDbError(error.message))
}
