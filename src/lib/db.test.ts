import type { SupabaseClient } from '@supabase/supabase-js'
import { describe, expect, it, vi } from 'vitest'

// `./db` importa `./supabase`, que chamaria `createClient` com as credenciais do `.env.local`. A
// camada de mensagem não depende de cliente nenhum: mocke o módulo para o teste não tocar rede.
const { stubSupabase } = vi.hoisted(() => ({ stubSupabase: { rpc: vi.fn() } }))
vi.mock('./supabase', () => ({ supabase: stubSupabase }))

import { NOT_CONFIGURED, requireSupabase, throwDbError, translateDbError } from './db'

const GENERIC = 'Não foi possível concluir a operação. Tente novamente.'

// Frases literais do `0011_etapa3_teams.sql` (`raise exception ... using errcode`). Se o mapper
// reescrever qualquer uma delas, o `grep` do plano passa a achar duas verdades para a mesma condição.
const TEAM_NOT_ACTIVE = 'Equipe não ativa: crie sua equipe ou aceite um convite.'
const NO_ACTIVE_TEAM = 'Nenhuma equipe ativa para esta conta.'
const ACTIVATE_TEAM = 'Ative sua equipe antes de convidar pessoas.'
const NO_SESSION = 'Sessão autenticada necessária.'

function thrownMessage(fn: () => void): string | null {
  try {
    fn()
    return null
  } catch (error) {
    return (error as Error).message
  }
}

describe('translateDbError - passthrough das frases do RPC', () => {
  it('devolve a frase exata do banco para o marcador "Equipe não ativa"', () => {
    expect(translateDbError(TEAM_NOT_ACTIVE)).toBe(TEAM_NOT_ACTIVE)
  })

  it('devolve a frase exata do banco para o marcador "Nenhuma equipe ativa"', () => {
    expect(translateDbError(NO_ACTIVE_TEAM)).toBe(NO_ACTIVE_TEAM)
  })

  it('devolve a frase exata do banco para o marcador "Ative sua equipe"', () => {
    expect(translateDbError(ACTIVATE_TEAM)).toBe(ACTIVATE_TEAM)
  })

  it('devolve a frase exata do banco para o marcador "Sessão autenticada necessária"', () => {
    expect(translateDbError(NO_SESSION)).toBe(NO_SESSION)
  })

  // Par do marcador: ele é reconhecido por trecho, não por igualdade. Sem esta linha, um
  // `PASSTHROUGH_MARKERS.includes(message)` passaria verde nas quatro frases nuas acima.
  // Aceitar o embrulho `P0001: error: {...}` inteiro é decisão, não descuido: o passthrough devolve a
  // mensagem crua. Qual forma o Postgres realmente entrega só é observável com a 0011 aplicada, e é o
  // que se re-confirma no smoke da Task 16 antes de pensar em extrair a frase.
  it('reconhece o marcador mesmo embutido na resposta técnica do Postgres', () => {
    const wrapped = `P0001: error: {"message":"${TEAM_NOT_ACTIVE}"}`
    expect(translateDbError(wrapped)).toBe(wrapped)
    expect(translateDbError(wrapped)).not.toBe(GENERIC)
  })

  // Par do fallthrough: `not.toBe(entrada)` é o que impede um `return message` incondicional no topo
  // de passar verde nestes casos.
  it('mantém o generic para uma mensagem técnica sem marcador', () => {
    const technical = 'null value in column "name" of relation "teams" violates not-null constraint'
    expect(translateDbError(technical)).not.toBe(technical)
    expect(translateDbError(technical)).toBe(GENERIC)
  })

  it('mantém o generic para a mensagem vazia', () => {
    expect(translateDbError('')).not.toBe('')
    expect(translateDbError('')).toBe(GENERIC)
  })
})

describe('translateDbError - ramos que já existiam', () => {
  it('traduz permission denied', () => {
    const fromDb = 'permission denied for table teams'
    expect(translateDbError(fromDb)).toBe('Sem permissão no banco. Verifique se a migration foi executada (grants/RLS).')
    expect(translateDbError(fromDb)).not.toBe(fromDb)
  })

  it('traduz falha de fetch', () => {
    const fromDb = 'Failed to fetch'
    expect(translateDbError(fromDb)).toBe('Falha de conexão com o Supabase. Verifique sua internet.')
    expect(translateDbError(fromDb)).not.toBe(fromDb)
  })

  it('traduz duplicate key', () => {
    const fromDb = 'duplicate key value violates unique constraint "leads_email_key"'
    expect(translateDbError(fromDb)).toBe('Registro duplicado.')
    expect(translateDbError(fromDb)).not.toBe(fromDb)
  })

  it('traduz row-level security', () => {
    const fromDb = 'new row violates row-level security policy for table "leads"'
    expect(translateDbError(fromDb)).toBe('Acesso negado pelas regras de segurança (RLS).')
    expect(translateDbError(fromDb)).not.toBe(fromDb)
  })

  // Ordem declarada: os quatro ramos são anteriores ao passthrough. Um `duplicate key` que também
  // carregue um marcador fica no ramo do `duplicate key`, não no passthrough.
  it('declara a precedência dos ramos sobre o passthrough', () => {
    const mixed = `duplicate key value violates unique constraint "team_owner_unique": ${TEAM_NOT_ACTIVE}`
    expect(translateDbError(mixed)).toBe('Registro duplicado.')
    expect(translateDbError(mixed)).not.toBe(mixed)
  })
})

describe('requireSupabase / throwDbError', () => {
  it('requireSupabase devolve o cliente configurado', () => {
    expect(requireSupabase()).toBe(stubSupabase as unknown as SupabaseClient)
  })

  it('requireSupabase lança a mensagem de configuração quando o cliente é nulo', async () => {
    vi.resetModules()
    vi.doMock('./supabase', () => ({ supabase: null }))
    const db = await import('./db')
    expect(thrownMessage(() => db.requireSupabase())).toBe(NOT_CONFIGURED)
    vi.doUnmock('./supabase')
    vi.resetModules()
  })

  it('throwDbError(null) não lança', () => {
    expect(thrownMessage(() => throwDbError(null))).toBeNull()
  })

  // É o contrato que o toast da Task 8/9/10 lê: a frase do banco tem de chegar inteira no Error.
  it('throwDbError repõe a frase humana do banco no Error lançado', () => {
    expect(thrownMessage(() => throwDbError({ message: TEAM_NOT_ACTIVE }))).toBe(TEAM_NOT_ACTIVE)
    expect(thrownMessage(() => throwDbError({ message: TEAM_NOT_ACTIVE }))).not.toBe(GENERIC)
  })

  it('throwDbError mantém a frase genérica para mensagem sem marcador', () => {
    expect(thrownMessage(() => throwDbError({ message: 'relação "teams" não existe' }))).toBe(GENERIC)
  })
})
