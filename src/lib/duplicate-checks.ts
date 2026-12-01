import { UNKNOWN_AUTHOR_LABEL } from './teams'

export type DuplicateField = 'phone' | 'email' | 'instagram'

export interface ParsedDuplicate {
  field: DuplicateField
  leadName: string
  ownerName: string
}

export const DUPLICATE_FIELD_LABELS: Record<DuplicateField, string> = {
  phone: 'Telefone ou WhatsApp',
  email: 'E-mail',
  instagram: 'Instagram',
}

const UNKNOWN_OWNER_SENTINEL = '(desconhecido)'

const DUPLICATE_PATTERN = /^Lead duplicado na equipe: (phone|email|instagram) já cadastrado como "(.*)" por (.*)\.$/

// Caminho de corrida (fix round 1, I4): o lookup do trigger e o insert nao sao atomicos, entao duas
// sessoes simultaneas podem passar as duas na checagem e a segunda morrer no indice unico antes de
// receber a frase estruturada. Nesse caso o que chega ao front nao e a mensagem do trigger e sim o
// 23505 cru do PostgreSQL, que so traz o nome do indice. Os tres nomes abaixo sao exatamente os
// indices de leads criados na Secao 11.3 do 0011; um 23505 de qualquer outro indice (o de CNPJ de
// cliente, o de nome de categoria) continua devolvendo null para nao virar "lead duplicado" falso.
// Sem o autor no texto, o ownerName vem do sentinel que o proprio trigger usa quando nao resolve o
// rotulo -- mesma string, mesmo tratamento em duplicateErrorMessage, nada de rotulo novo.
const UNIQUE_INDEX_PATTERN = /duplicate key value violates unique constraint "([a-z0-9_]+)"/

const DUPLICATE_INDEX_FIELDS: Record<string, DuplicateField> = {
  leads_team_phone_key: 'phone',
  leads_team_email_key: 'email',
  leads_team_instagram_key: 'instagram',
}

export function parseDuplicateError(message: string | null | undefined): ParsedDuplicate | null {
  if (!message) return null
  const match = DUPLICATE_PATTERN.exec(message)
  if (match) return { field: match[1] as DuplicateField, leadName: match[2], ownerName: match[3] }
  const violated = UNIQUE_INDEX_PATTERN.exec(message)
  if (violated) {
    const field = DUPLICATE_INDEX_FIELDS[violated[1]]
    if (field) return { field, leadName: '', ownerName: UNKNOWN_OWNER_SENTINEL }
  }
  return null
}

export function duplicateErrorMessage(parsed: ParsedDuplicate): string {
  if (!parsed.leadName) {
    return `Já existe um lead com este ${DUPLICATE_FIELD_LABELS[parsed.field]} na equipe. ` +
      'Edite o registro existente em vez de criar um novo.'
  }
  const owner = parsed.ownerName === UNKNOWN_OWNER_SENTINEL ? UNKNOWN_AUTHOR_LABEL : parsed.ownerName
  return `Já existe um lead com este ${DUPLICATE_FIELD_LABELS[parsed.field]}: ` +
    `"${parsed.leadName}" (cadastrado por ${owner}). Edite o registro existente em vez de criar um novo.`
}
