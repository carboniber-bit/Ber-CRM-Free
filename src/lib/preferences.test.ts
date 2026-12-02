// src/lib/preferences.test.ts
import { describe, expect, it } from 'vitest'
import { LEAD_STATUSES, NEEDS, NICHES } from '../types/lead'
import { PROJECT_STATUSES } from '../types/project'
import { DEFAULT_PREFERENCES, type UserPreferences } from '../types/settings'
import { applyServicePriceReferences, validatePreferences } from './preferences'
import { MAX_MONEY_CENTS } from './money'

function valid(): UserPreferences {
  return structuredClone(DEFAULT_PREFERENCES)
}

describe('validatePreferences', () => {
  it('aceita o default canônico e preserva a versão 1', () => {
    expect(validatePreferences(valid())).toEqual({ ok: true, value: valid() })
  })

  it('rejeita versão, códigos de status e ordem duplicada', () => {
    const wrongVersion = { ...valid(), version: 2 }
    expect(validatePreferences(wrongVersion).ok).toBe(false)

    const unknownStatus = valid()
    unknownStatus.commercial.statusOrder = [...LEAD_STATUSES, 'inventado']
    expect(validatePreferences(unknownStatus).ok).toBe(false)

    const duplicate = valid()
    duplicate.commercial.statusOrder[1] = duplicate.commercial.statusOrder[0]
    expect(validatePreferences(duplicate).ok).toBe(false)
  })

  it('exige conjuntos exatos de rótulos e códigos canônicos', () => {
    const labels = valid()
    delete labels.opportunities.needLabels.site
    expect(validatePreferences(labels).ok).toBe(false)

    const niches = valid()
    niches.company.niches = ['inventado']
    expect(validatePreferences(niches).ok).toBe(false)

    expect(LEAD_STATUSES.every((status) => status in valid().commercial.statusLabels)).toBe(true)
    expect(PROJECT_STATUSES.every((status) => status in valid().projects.statusLabels)).toBe(true)
    expect(NEEDS.every((need) => need in valid().opportunities.needLabels)).toBe(true)
    expect(NICHES.every((niche) => valid().company.niches.includes(niche))).toBe(true)
  })

  it('rejeita thresholds não decrescentes e limites inválidos', () => {
    const thresholds = valid()
    thresholds.commercial.scoringThresholds = { veryHigh: 50, high: 60, medium: 40 }
    expect(validatePreferences(thresholds).ok).toBe(false)

    const ui = valid()
    ui.ui.itemsPerPage = 15
    expect(validatePreferences(ui).ok).toBe(false)

    const money = valid()
    money.company.services[0].referenceValueCents = -1
    expect(validatePreferences(money).ok).toBe(false)
  })

  it('rejeita códigos de cliente/projeto, rótulo vazio ou duplicado, ordem incompleta e default inválido no domínio comercial', () => {
    const clientCode = valid()
    clientCode.commercial.statusLabels.active = 'Ativo'
    expect(validatePreferences(clientCode).ok).toBe(false)

    const projectCode = valid()
    projectCode.commercial.statusLabels.planning = 'Planejamento'
    expect(validatePreferences(projectCode).ok).toBe(false)

    const empty = valid()
    empty.commercial.statusLabels.novo = ''
    expect(validatePreferences(empty).ok).toBe(false)

    const duplicate = valid()
    duplicate.commercial.statusLabels.contato_realizado = duplicate.commercial.statusLabels.novo
    expect(validatePreferences(duplicate).ok).toBe(false)

    const incomplete = valid()
    incomplete.commercial.statusOrder = incomplete.commercial.statusOrder.slice(1)
    expect(validatePreferences(incomplete).ok).toBe(false)

    const invalidDefault = valid()
    invalidDefault.commercial.defaultStatus = 'active'
    expect(validatePreferences(invalidDefault).ok).toBe(false)
  })

  it('rejeita chaves extras e categorias de tarefa duplicadas', () => {
    const extra = { ...valid(), admin: true }
    expect(validatePreferences(extra).ok).toBe(false)

    const categories = valid()
    categories.projects.taskCategories = ['Design', 'Design']
    expect(validatePreferences(categories).ok).toBe(false)

    const emptyCategories = valid()
    emptyCategories.projects.taskCategories = []
    expect(validatePreferences(emptyCategories).ok).toBe(true)

    const emptyChecklistItems = valid()
    emptyChecklistItems.projects.checklistTemplates = [{ name: 'Site', items: [] }]
    expect(validatePreferences(emptyChecklistItems).ok).toBe(true)
  })

  it('aplica NFC, aparamento Unicode e limite em pontos de código sem alterar o conteúdo', () => {
    const whitespace = '\u0009\u000A\u000B\u000C\u000D\u0020\u00A0\u1680\u2000\u2001\u2002\u2003\u2004\u2005\u2006\u2007\u2008\u2009\u200A\u2028\u2029\u202F\u205F\u3000\uFEFF'
    const atLimit = valid()
    atLimit.company.services[0].label = `${whitespace}${'a\u0301'.repeat(60)}${whitespace}`
    const accepted = validatePreferences(atLimit)
    expect(accepted.ok).toBe(true)
    if (accepted.ok) expect(accepted.value.company.services[0].label).toBe(atLimit.company.services[0].label)

    const overLimit = valid()
    overLimit.company.services[0].label = `${whitespace}${'á'.repeat(61)}${whitespace}`
    expect(validatePreferences(overLimit).ok).toBe(false)

    const emojis = valid()
    emojis.company.services[0].label = '😀'.repeat(60)
    expect(validatePreferences(emojis).ok).toBe(true)
    emojis.company.services[0].label += '😀'
    expect(validatePreferences(emojis).ok).toBe(false)
  })

  it('rejeita whitespace-only, duplicidade ASCII e surrogate isolado', () => {
    const whitespaceOnly = valid()
    whitespaceOnly.company.services[0].label = '\u00A0\u2003\u2028\u2029\u3000\uFEFF'
    expect(validatePreferences(whitespaceOnly).ok).toBe(false)

    const duplicate = valid()
    duplicate.projects.taskCategories = ['Ana', ' ANA ']
    expect(validatePreferences(duplicate).ok).toBe(false)

    const surrogate = valid()
    surrogate.company.name = '\uD800'
    expect(validatePreferences(surrogate).ok).toBe(false)
  })

  it('rejeita cedo toda entrada que não é objeto', () => {
    for (const input of [undefined, null, 'x', []]) {
      expect(validatePreferences(input)).toEqual({ ok: false, errors: ['Preferências inválidas.'] })
    }
  })

  it('não muta a entrada recebida nem devolve o mesmo objeto', () => {
    const input = valid()
    const snapshot = structuredClone(input)

    const accepted = validatePreferences(input)
    expect(accepted.ok).toBe(true)
    expect(input).toEqual(snapshot)
    if (accepted.ok) {
      expect(accepted.value).not.toBe(input)
      accepted.value.company.name = 'mutado'
      accepted.value.company.services[0].referenceValueCents = 1
      accepted.value.projects.taskCategories.push('Mutado')
      expect(input).toEqual(snapshot)
    }

    const rejected = validatePreferences({ ...input, version: 2 })
    expect(rejected.ok).toBe(false)
    expect(input).toEqual(snapshot)

    const priced = applyServicePriceReferences(input, {
      site: 10, landing: 20, cardapio: null, catalogo: 0, outros: 30,
    })
    expect(priced).not.toBe(input)
    expect(priced.company.services[0].referenceValueCents).toBe(1000)
    expect(input).toEqual(snapshot)
  })

  it('aceita MAX_MONEY_CENTS como valor de referência e rejeita acima dele', () => {
    const atLimit = valid()
    atLimit.company.services[0].referenceValueCents = MAX_MONEY_CENTS
    expect(validatePreferences(atLimit).ok).toBe(true)

    const aboveLimit = valid()
    aboveLimit.company.services[0].referenceValueCents = MAX_MONEY_CENTS + 1
    expect(validatePreferences(aboveLimit).ok).toBe(false)
  })
})

describe('applyServicePriceReferences', () => {
  it('converte cada serviço pelo próprio valor e preserva null, zero e decimais', () => {
    const result = applyServicePriceReferences(valid(), {
      site: 1200.5, landing: 750, cardapio: null, catalogo: 0, outros: 300,
    })
    expect(result.company.services.find((service) => service.code === 'site')?.referenceValueCents)
      .toBe(120050)
    expect(result.company.services.find((service) => service.code === 'landing')?.referenceValueCents)
      .toBe(75000)
    expect(result.company.services.find((service) => service.code === 'cardapio')?.referenceValueCents)
      .toBeNull()
    expect(result.company.services.find((service) => service.code === 'catalogo')?.referenceValueCents)
      .toBe(0)
  })

  it('rejeita preço com mais de duas casas ou fora do limite', () => {
    expect(() => applyServicePriceReferences(valid(), {
      site: 1.001, landing: 0, cardapio: 0, catalogo: 0, outros: 0,
    })).toThrow('Preço de serviço inválido.')
  })
})
