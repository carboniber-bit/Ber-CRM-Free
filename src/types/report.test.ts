import { describe, expect, it } from 'vitest'
import { NICHES } from './lead'
import { REPORT_VIEWS, reportGroupLabel, reportNiches, reportStatusLabel, reportStatusOptions } from './report'

describe('contratos de relatórios', () => {
  it('expõe exatamente as seis visões da especificação', () => {
    expect(REPORT_VIEWS).toEqual([
      'prospecting', 'opportunities', 'clients', 'projects', 'financial', 'consolidated',
    ])
  })

  it('usa o domínio de status canônico de cada visão', () => {
    expect(reportStatusOptions('prospecting')).toContain('novo')
    expect(reportStatusOptions('clients')).toContain('awaiting_payment')
    expect(reportStatusOptions('projects')).toContain('awaiting_approval')
    expect(reportStatusOptions('financial')).toBeNull()
    expect(reportStatusOptions('consolidated')).toBeNull()
  })

  it('reutiliza os nichos canônicos sem criar códigos paralelos', () => {
    expect(reportNiches()).toEqual(NICHES)
  })

  it('apresenta rótulos pt-BR sem perder o código canônico', () => {
    expect(reportStatusLabel('prospecting', 'contato_realizado')).toBe('Contato realizado')
    expect(reportStatusLabel('clients', 'awaiting_payment')).toBe('Aguardando pagamento')
    expect(reportStatusLabel('projects', 'in_development')).toBe('Em desenvolvimento')
    expect(reportStatusLabel('projects', 'status-desconhecido')).toBe('status-desconhecido')
    expect(reportGroupLabel('prospecting', 'niche', 'barbearia')).toBe('Barbearia')
    expect(reportGroupLabel('opportunities', 'need', 'site')).toBe('Precisa de site')
    expect(reportGroupLabel('opportunities', 'priority', 'media')).toBe('Média')
    expect(reportGroupLabel('clients', 'status', 'awaiting_payment')).toBe('Aguardando pagamento')
  })
})
