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

export function parseDuplicateError(message: string | null | undefined): ParsedDuplicate | null {
  if (!message) return null
  const match = DUPLICATE_PATTERN.exec(message)
  if (!match) return null
  return { field: match[1] as DuplicateField, leadName: match[2], ownerName: match[3] }
}

export function duplicateErrorMessage(parsed: ParsedDuplicate): string {
  const owner = parsed.ownerName === UNKNOWN_OWNER_SENTINEL ? UNKNOWN_AUTHOR_LABEL : parsed.ownerName
  return `Já existe um lead com este ${DUPLICATE_FIELD_LABELS[parsed.field]}: ` +
    `"${parsed.leadName}" (cadastrado por ${owner}). Edite o registro existente em vez de criar um novo.`
}
