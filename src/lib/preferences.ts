import { MAX_MONEY_CENTS, parseMoneyInput, toMoneyDecimal } from './money'
import { LEAD_SORTS, LEAD_STATUSES, NEEDS, NICHES } from '../types/lead'
import { PROJECT_PRIORITIES, PROJECT_STATUSES } from '../types/project'
import {
  DEFAULT_PREFERENCES, SERVICE_LABELS,
  type ServicePrices, type UserPreferences,
} from '../types/settings'

export type PreferencesValidation =
  | { ok: true; value: UserPreferences }
  | { ok: false; errors: string[] }

const SERVICE_CODES = Object.keys(SERVICE_LABELS)
const PAGE_SIZES = [10, 20, 50, 100]

function object(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value)
}

function onlyKeys(value: Record<string, unknown>, keys: readonly string[]): boolean {
  const actual = Object.keys(value)
  return actual.length === keys.length && keys.every((key) => Object.hasOwn(value, key))
}

function exactKeys(value: unknown, keys: readonly string[]): value is Record<string, unknown> {
  return object(value) && onlyKeys(value, keys)
}

// Os caracteres de controle U+0009-U+000D são intencionais: fazem parte do conjunto de whitespace
// que a validação apara, então a regra no-control-regex não se aplica a esta expressão.
// oxlint-disable-next-line no-control-regex
const PREFERENCE_WHITESPACE = /^[\u0009-\u000d\u0020\u00a0\u1680\u2000-\u200a\u2028\u2029\u202f\u205f\u3000\ufeff]+|[\u0009-\u000d\u0020\u00a0\u1680\u2000-\u200a\u2028\u2029\u202f\u205f\u3000\ufeff]+$/g
const ISOLATED_SURROGATE = /[\uD800-\uDBFF](?![\uDC00-\uDFFF])|(?<![\uD800-\uDBFF])[\uDC00-\uDFFF]/

function normalizedPreferenceText(value: string): string | null {
  if (ISOLATED_SURROGATE.test(value)) return null
  return value.normalize('NFC').replace(PREFERENCE_WHITESPACE, '')
}

function preferenceKey(value: string): string {
  return (normalizedPreferenceText(value) ?? '').replace(/[A-Z]/g, (letter) => letter.toLowerCase())
}

function text(value: unknown, max: number, allowEmpty = false): value is string {
  if (typeof value !== 'string') return false
  const normalized = normalizedPreferenceText(value)
  return normalized !== null && Array.from(normalized).length <= max && (allowEmpty || normalized.length > 0)
}

function uniqueTexts(value: unknown, maxItems: number, maxLength: number, allowEmpty = false): value is string[] {
  if (!Array.isArray(value) || value.length > maxItems) return false
  if (!allowEmpty && value.length === 0) return false
  if (!value.every((item) => text(item, maxLength))) return false
  const normalized = value.map(preferenceKey)
  return new Set(normalized).size === normalized.length
}

function exactSet(value: unknown, allowed: readonly string[]): value is string[] {
  return uniqueTexts(value, allowed.length, 80)
    && value.length === allowed.length
    && allowed.every((item) => value.includes(item))
}

function labels(value: unknown, allowed: readonly string[]): value is Record<string, string> {
  if (!exactKeys(value, allowed)) return false
  return allowed.every((key) => text(value[key], 60))
    && new Set(allowed.map((key) => preferenceKey(String(value[key])))).size === allowed.length
}

function integer(value: unknown, min: number, max: number): value is number {
  return typeof value === 'number' && Number.isSafeInteger(value) && value >= min && value <= max
}

function paymentMethods(value: unknown): value is string[] {
  return uniqueTexts(value, 12, 40)
}

export function validatePreferences(input: unknown): PreferencesValidation {
  const errors: string[] = []
  if (!object(input)) return { ok: false, errors: ['Preferências inválidas.'] }
  // Acoplamento obrigatório: é esta allowlist que dá sentido ao `as unknown as UserPreferences` do
  // retorno no fim da função. Uma oitava seção adicionada só aqui, sem o bloco de checagem
  // correspondente, fluiria para o valor aceito sem nenhuma validação de conteúdo.
  if (!onlyKeys(input, ['version','company','commercial','opportunities','projects','finance','ui'])) {
    errors.push('Há campos desconhecidos nas preferências.')
  }
  if (input.version !== 1) errors.push('A versão das preferências deve ser 1.')

  const company = input.company
  if (exactKeys(company, ['name','niches','services','paymentMethods','commercialNotes'])) {
    if (!text(company.name, 120, true)) errors.push('Nome da empresa inválido.')
    if (!exactSet(company.niches, NICHES)) errors.push('Nichos devem usar a lista canônica.')
    if (!paymentMethods(company.paymentMethods)) errors.push('Formas de pagamento inválidas.')
    if (!text(company.commercialNotes, 2000, true)) errors.push('Notas comerciais inválidas.')
    if (Array.isArray(company.services) && company.services.length > 0 && company.services.length <= 20) {
      const codes = company.services.map((service) => object(service) ? service.code : null)
      if (new Set(codes).size !== codes.length || codes.some((code) => !SERVICE_CODES.includes(String(code)))) {
        errors.push('Códigos de serviço inválidos ou duplicados.')
      }
      for (const service of company.services) {
        if (!exactKeys(service, ['code','label','defaultDays','referenceValueCents'])) {
          errors.push('Serviço com campos inválidos.')
          continue
        }
        if (!text(service.label, 60)) errors.push('Rótulo de serviço inválido.')
        if (!integer(service.defaultDays, 1, 365)) errors.push('Prazo padrão inválido.')
        if (service.referenceValueCents !== null
          && !integer(service.referenceValueCents, 0, MAX_MONEY_CENTS)) {
          errors.push('Valor de referência inválido.')
        }
      }
    } else errors.push('Lista de serviços inválida.')
  } else errors.push('Seção company inválida.')

  const commercial = input.commercial
  if (exactKeys(commercial, ['statusLabels','statusOrder','defaultStatus','followupIntervalsDays','scoringThresholds'])) {
    if (!labels(commercial.statusLabels, LEAD_STATUSES)) errors.push('Rótulos de status comercial inválidos.')
    if (!exactSet(commercial.statusOrder, LEAD_STATUSES)) errors.push('Ordem de status comercial inválida.')
    if (typeof commercial.defaultStatus !== 'string' || !LEAD_STATUSES.includes(commercial.defaultStatus as never)) {
      errors.push('Status padrão inválido.')
    }
    if (!Array.isArray(commercial.followupIntervalsDays)
      || commercial.followupIntervalsDays.length === 0
      || commercial.followupIntervalsDays.length > 10
      || !commercial.followupIntervalsDays.every((day) => integer(day, 1, 365))
      || new Set(commercial.followupIntervalsDays).size !== commercial.followupIntervalsDays.length) {
      errors.push('Intervalos de follow-up inválidos.')
    }
    const thresholds = commercial.scoringThresholds
    if (exactKeys(thresholds, ['veryHigh','high','medium'])
      && integer(thresholds.veryHigh, 1, 100)
      && integer(thresholds.high, 1, 100)
      && integer(thresholds.medium, 0, 100)
      && thresholds.veryHigh > thresholds.high
      && thresholds.high > thresholds.medium) {
      // válido
    } else errors.push('Thresholds devem satisfazer veryHigh > high > medium.')
  } else errors.push('Seção commercial inválida.')

  const opportunities = input.opportunities
  if (exactKeys(opportunities, ['needLabels'])) {
    if (!labels(opportunities.needLabels, NEEDS)) errors.push('Rótulos de necessidades inválidos.')
  } else errors.push('Seção opportunities inválida.')

  const projects = input.projects
  if (exactKeys(projects, ['statusLabels','taskCategories','checklistTemplates','priorities'])) {
    if (!labels(projects.statusLabels, PROJECT_STATUSES)) errors.push('Rótulos de status de projeto inválidos.')
    if (!uniqueTexts(projects.taskCategories, 30, 40, true)) errors.push('Categorias de tarefa inválidas.')
    if (!exactSet(projects.priorities, PROJECT_PRIORITIES)) errors.push('Prioridades inválidas.')
    if (!Array.isArray(projects.checklistTemplates) || projects.checklistTemplates.length > 20) {
      errors.push('Checklists inválidos.')
    } else {
      for (const template of projects.checklistTemplates) {
        if (!exactKeys(template, ['name','items']) || !text(template.name, 80)
          || !uniqueTexts(template.items, 30, 120, true)) errors.push('Checklist inválido.')
      }
    }
  } else errors.push('Seção projects inválida.')

  const finance = input.finance
  if (exactKeys(finance, ['paymentMethods','display'])) {
    if (!paymentMethods(finance.paymentMethods)) errors.push('Formas de pagamento financeiras inválidas.')
    if (finance.display !== 'compact' && finance.display !== 'comfortable') errors.push('Exibição financeira inválida.')
  } else errors.push('Seção finance inválida.')

  const ui = input.ui
  if (exactKeys(ui, ['density','itemsPerPage','defaultLeadSort'])) {
    if (ui.density !== 'compact' && ui.density !== 'comfortable') errors.push('Densidade inválida.')
    if (!integer(ui.itemsPerPage, 10, 100) || !PAGE_SIZES.includes(ui.itemsPerPage)) {
      errors.push('Itens por página inválido.')
    }
    if (typeof ui.defaultLeadSort !== 'string' || !(LEAD_SORTS as readonly string[]).includes(ui.defaultLeadSort)) {
      errors.push('Ordenação padrão inválida.')
    }
  } else errors.push('Seção ui inválida.')

  if (errors.length > 0) return { ok: false, errors }
  return { ok: true, value: structuredClone(input) as unknown as UserPreferences }
}

export type ServicePriceReferences = Partial<Record<keyof ServicePrices, number | null>>

export function applyServicePriceReferences(
  preferences: UserPreferences,
  prices: ServicePriceReferences,
): UserPreferences {
  const next = structuredClone(preferences)
  const centsByCode = new Map<string, number | null>()
  for (const code of SERVICE_CODES) {
    const price = prices[code as keyof ServicePrices]
    if (price === null) {
      centsByCode.set(code, null)
      continue
    }
    if (price === undefined) continue
    if (typeof price !== 'number' || !Number.isFinite(price) || price < 0) {
      throw new Error('Preço de serviço inválido.')
    }
    const cents = parseMoneyInput(String(price))
    // `1.001` e lido como milhar pela regra brasileira, entao exige ida e volta em centavos.
    if (cents === null || Number(toMoneyDecimal(cents)) !== price) {
      throw new Error('Preço de serviço inválido.')
    }
    centsByCode.set(code, cents)
  }
  for (const service of next.company.services) {
    const cents = centsByCode.get(service.code)
    if (cents !== undefined) {
      service.referenceValueCents = cents
    }
  }
  return next
}

export function defaultPreferences(): UserPreferences {
  return structuredClone(DEFAULT_PREFERENCES)
}

export function commercialStatusLabel(preferences: UserPreferences, status: string): string {
  return preferences.commercial.statusLabels[status] ?? status
}

export function projectStatusLabel(preferences: UserPreferences, status: string): string {
  return preferences.projects.statusLabels[status] ?? status
}

export function needLabel(preferences: UserPreferences, need: string): string {
  return preferences.opportunities.needLabels[need] ?? need
}
