import { LEAD_STATUSES, NICHES } from './lead'
import { PROJECT_PRIORITIES } from './project'

export interface ServicePrices {
  site: number
  landing: number
  cardapio: number
  catalogo: number
  outros: number
}

export const SERVICE_LABELS: Record<keyof ServicePrices, string> = {
  site: 'Site',
  landing: 'Landing page',
  cardapio: 'Cardápio digital',
  catalogo: 'Catálogo digital',
  outros: 'Outros serviços',
}

export interface UserPreferences {
  version: 1
  company: {
    name: string
    niches: string[]
    services: Array<{
      code: string
      label: string
      defaultDays: number
      referenceValueCents: number | null
    }>
    paymentMethods: string[]
    commercialNotes: string
  }
  commercial: {
    statusLabels: Record<string, string>
    statusOrder: string[]
    defaultStatus: string
    followupIntervalsDays: number[]
    scoringThresholds: { veryHigh: number; high: number; medium: number }
  }
  opportunities: { needLabels: Record<string, string> }
  projects: {
    statusLabels: Record<string, string>
    taskCategories: string[]
    checklistTemplates: Array<{ name: string; items: string[] }>
    priorities: string[]
  }
  finance: { paymentMethods: string[]; display: 'compact' | 'comfortable' }
  ui: {
    density: 'compact' | 'comfortable'
    itemsPerPage: number
    defaultLeadSort: string
  }
}

export const DEFAULT_PREFERENCES: UserPreferences = {
  version: 1,
  company: {
    name: '',
    niches: [...NICHES],
    services: [
      { code: 'site', label: 'Site', defaultDays: 15, referenceValueCents: null },
      { code: 'landing', label: 'Landing page', defaultDays: 7, referenceValueCents: null },
      { code: 'cardapio', label: 'Cardápio digital', defaultDays: 10, referenceValueCents: null },
      { code: 'catalogo', label: 'Catálogo digital', defaultDays: 10, referenceValueCents: null },
      { code: 'outros', label: 'Outros serviços', defaultDays: 15, referenceValueCents: null },
    ],
    paymentMethods: ['pix', 'cartao', 'boleto', 'transferencia'],
    commercialNotes: '',
  },
  commercial: {
    statusLabels: {
      novo: 'Novo', contato_realizado: 'Contato realizado', aguardando_resposta: 'Aguardando resposta',
      pediu_informacoes: 'Pediu informações', interessado: 'Interessado', negociando: 'Negociando',
      aceitou: 'Aceitou', ignorou: 'Ignorou', nao_interessado: 'Não interessado',
      follow_up: 'Follow-up', perdido: 'Perdido',
    },
    statusOrder: [...LEAD_STATUSES],
    defaultStatus: 'novo',
    followupIntervalsDays: [1, 3, 7, 15],
    scoringThresholds: { veryHigh: 80, high: 60, medium: 40 },
  },
  opportunities: {
    needLabels: {
      site: 'Precisa de site', cardapio: 'Precisa de cardápio digital',
      landing: 'Precisa de landing page', catalogo: 'Precisa de catálogo digital',
      presenca: 'Precisa melhorar presença digital',
    },
  },
  projects: {
    statusLabels: {
      not_started: 'Não iniciado', planning: 'Planejamento', in_development: 'Em desenvolvimento',
      awaiting_client_info: 'Aguardando cliente', in_review: 'Em revisão',
      awaiting_approval: 'Aguardando aprovação', changes_requested: 'Alterações solicitadas',
      completed: 'Concluído', delivered: 'Entregue', cancelled: 'Cancelado',
    },
    taskCategories: ['Design', 'Conteúdo', 'Desenvolvimento', 'Revisão', 'Entrega'],
    checklistTemplates: [
      { name: 'Site', items: ['Briefing', 'Conteúdo', 'Layout', 'Homologação'] },
    ],
    priorities: [...PROJECT_PRIORITIES],
  },
  finance: { paymentMethods: ['pix', 'cartao', 'boleto', 'transferencia'], display: 'comfortable' },
  ui: { density: 'comfortable', itemsPerPage: 20, defaultLeadSort: 'created_desc' },
}

export interface UserSettings {
  owner_id: string
  service_prices: ServicePrices
  whatsapp_template: string
  preferences: UserPreferences
}

export const DEFAULT_SETTINGS: Omit<UserSettings, 'owner_id'> = {
  service_prices: { site: 0, landing: 0, cardapio: 0, catalogo: 0, outros: 0 },
  whatsapp_template: '',
  preferences: structuredClone(DEFAULT_PREFERENCES),
}

export const CANONICAL_LEAD_STATUSES = LEAD_STATUSES
