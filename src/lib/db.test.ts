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

// Sentinelas de máquina do lead convertido: `raise exception 'CONVERTED_LEAD_*' using errcode =
// '23514'` nasce em 0006:27,30 e é copiado literal em 0011:1319,1322. O banco escreve o
// IDENTIFICADOR, nunca uma frase — quem deve devolver texto pt-BR ao usuário é este mapper, e é por
// isso que a correção foi no front: trocar o texto no SQL de um dos dois arquivos deixaria duas
// mensagens para a mesma constraint. Os dois pares abaixo são byte-idênticos aos de `src/lib/db.ts`.
const CONTRACT_SENTINEL = 'CONVERTED_LEAD_CONTRACT_LOCKED'
const RECEIVED_SENTINEL = 'CONVERTED_LEAD_RECEIVED_LOCKED'
const CONTRACT_PHRASE = 'Este lead já foi convertido: o valor contratado se edita no cliente.'
const RECEIVED_PHRASE = 'Este lead já foi convertido: os recebimentos se lançam no cliente.'

describe('translateDbError - sentinelas do lead convertido', () => {
  // Frase afirmada, não "qualquer coisa menos o genérico": o genérico também satisfaz um
  // `not.toBe(GENERIC)` mal escrito se a frase mudar de lado.
  it('traduz a sentinela do valor contratado', () => {
    expect(translateDbError(CONTRACT_SENTINEL)).toBe(CONTRACT_PHRASE)
    expect(translateDbError(CONTRACT_SENTINEL)).not.toBe(GENERIC)
    expect(translateDbError(CONTRACT_SENTINEL)).not.toBe(CONTRACT_SENTINEL)
  })

  it('traduz a sentinela do recebimento', () => {
    expect(translateDbError(RECEIVED_SENTINEL)).toBe(RECEIVED_PHRASE)
    expect(translateDbError(RECEIVED_SENTINEL)).not.toBe(GENERIC)
    expect(translateDbError(RECEIVED_SENTINEL)).not.toBe(RECEIVED_SENTINEL)
  })

  // Par negativo pedido pela revisão: a sentinela não pode ser engolida por nenhum dos quatro ramos
  // anteriores. `duplicate key` é o ramo que o mesmo UPDATE de lead convertido chamaria se o guard
  // virasse um índice único, e RLS é o ramo que a escrita direta sem equipe vinha ocupando.
  it('não cai no duplicate key nem no ramo de RLS', () => {
    for (const sentinel of [CONTRACT_SENTINEL, RECEIVED_SENTINEL]) {
      expect(translateDbError(sentinel)).not.toBe('Registro duplicado.')
      expect(translateDbError(sentinel)).not.toBe('Acesso negado pelas regras de segurança (RLS).')
      expect(translateDbError(sentinel)).not.toBe('Sem permissão no banco. Verifique se a migration foi executada (grants/RLS).')
      expect(translateDbError(sentinel)).not.toBe('Falha de conexão com o Supabase. Verifique sua internet.')
    }
  })

  // As duas sentinelas compartilham o prefixo 'CONVERTED_LEAD_' e o sufixo '_LOCKED': um ramo único
  // que devolvesse uma frase só para as duas passaria verde em tudo acima e mentiria no produto.
  it('não colapsa as duas sentinelas na mesma frase', () => {
    expect(translateDbError(CONTRACT_SENTINEL)).not.toBe(translateDbError(RECEIVED_SENTINEL))
  })

  // Precedência declarada, como o caso de cima faz com os marcadores: o ramo das sentinelas entra
  // depois dos quatro ramos, então uma mensagem que também diga 'duplicate key' continua no ramo
  // do banco. Sem este par, mover o laço para o topo da função era um mutante invisível.
  it('declara a precedência dos quatro ramos sobre as sentinelas', () => {
    const mixed = `duplicate key value violates unique constraint "leads_pkey": ${CONTRACT_SENTINEL}`
    expect(translateDbError(mixed)).toBe('Registro duplicado.')
    expect(translateDbError(mixed)).not.toBe(CONTRACT_PHRASE)
  })

  // Embrulho realista de um raise vindo de trigger (SQLSTATE 23514) no PostgREST. Limitação
  // conhecida e declarada: a forma exata que o cliente recebe só é observável com a 0011 aplicada,
  // e se o Postgres devolver o NOME da constraint em vez do texto do raise o mapper não casa —
  // por isso o apply da 0011 tem de anotar o texto literal recebido, não só o SQLSTATE do erro.
  it('traduz a sentinela embrulhada no texto do check constraint', () => {
    const wrapped = `new row for relation "leads" violates check constraint "leads_contracted_value_range": ${CONTRACT_SENTINEL}`
    expect(translateDbError(wrapped)).toBe(CONTRACT_PHRASE)
    expect(translateDbError(wrapped)).not.toBe(wrapped)
    expect(translateDbError(wrapped)).not.toBe(GENERIC)
  })

  it('throwDbError repõe a frase humana da sentinela no Error lançado', () => {
    expect(thrownMessage(() => throwDbError({ message: RECEIVED_SENTINEL }))).toBe(RECEIVED_PHRASE)
    expect(thrownMessage(() => throwDbError({ message: RECEIVED_SENTINEL }))).not.toBe(GENERIC)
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
