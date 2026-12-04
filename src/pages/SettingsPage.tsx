import { useEffect, useRef, useState } from 'react'
import { Link } from 'react-router-dom'
import { HardDriveDownload, Save, UsersRound } from 'lucide-react'
import { getProfileName, getSettings, saveConfiguration } from '../services/settingsService'
import { exportBackup } from '../services/backupService'
import {
  DEFAULT_PREFERENCES, DEFAULT_SETTINGS, SERVICE_LABELS,
  type ServicePrices, type UserPreferences,
} from '../types/settings'
import { useAuth } from '../hooks/useAuth'
import { useToast } from '../hooks/useToast'
import { Button } from '../components/ui/Button'
import { Card } from '../components/ui/Card'
import { Input } from '../components/ui/Input'
import { Select } from '../components/ui/Select'
import { Skeleton } from '../components/ui/Skeleton'
import { Textarea } from '../components/ui/Textarea'
import { OpportunityRecalculationCard } from '../components/preferences/OpportunityRecalculationCard'
import { usePreferences } from '../components/preferences/PreferencesProvider'
import { formatMoney, parseMoneyInput } from '../lib/money'
import { applyServicePriceReferences, validatePreferences } from '../lib/preferences'
import { useTeamContext } from '../hooks/useTeamContext'
import { UNKNOWN_MEMBER_LABEL } from '../lib/teams'
import { DraftInput } from '../components/preferences/DraftInput'

const splitList = (text: string) => text.split(',').map((item) => item.trim()).filter(Boolean)

export function SettingsPage() {
  const { user } = useAuth()
  const { team, members, loading: teamLoading, error: teamError } = useTeamContext()
  const { toast } = useToast()
  const { refresh } = usePreferences()
  const [preferences, setPreferences] = useState<UserPreferences>(() => structuredClone(DEFAULT_PREFERENCES))
  const [error, setError] = useState('')
  const savingRef = useRef(false)
  const [fullName, setFullName] = useState('')
  const [prices, setPrices] = useState<ServicePrices>({ ...DEFAULT_SETTINGS.service_prices })
  const [template, setTemplate] = useState(DEFAULT_SETTINGS.whatsapp_template)
  const [loading, setLoading] = useState(true)
  const [loadError, setLoadError] = useState<string | null>(null)
  const [reloadKey, setReloadKey] = useState(0)
  const [saving, setSaving] = useState(false)
  const [writesPausedConfirmed, setWritesPausedConfirmed] = useState(false)
  const [exporting, setExporting] = useState(false)
  const [backupError, setBackupError] = useState('')
  const [backupMessage, setBackupMessage] = useState('')
  const mountedRef = useRef(false)
  const exportingRef = useRef(false)
  const exportRequestRef = useRef(0)
  const activeExportIdRef = useRef<number | null>(null)
  const backupScopeRef = useRef<string | null>(null)

  const currentBackupScope = user?.id && team?.id ? `${user.id}:${team.id}` : null

  useEffect(() => {
    mountedRef.current = true
    backupScopeRef.current = currentBackupScope
    exportRequestRef.current += 1
    return () => {
      mountedRef.current = false
      exportRequestRef.current += 1
    }
  }, [currentBackupScope])

  useEffect(() => {
    let active = true
    void Promise.all([getSettings(), getProfileName()])
      .then(([settings, profileName]) => {
        if (!active) return
        setPrices(settings.service_prices)
        setTemplate(settings.whatsapp_template)
        setPreferences(settings.preferences)
        setFullName(profileName)
      })
      .catch((e: unknown) => {
        if (!active) return
        const message = e instanceof Error && e.message
          ? e.message
          : 'Erro ao carregar configurações.'
        setLoadError(message)
        toast(message, 'error')
      })
      .finally(() => { if (active) setLoading(false) })
    return () => { active = false }
  }, [toast, reloadKey])

  const reload = () => {
    setLoading(true)
    setLoadError(null)
    setReloadKey((key) => key + 1)
  }

  const save = async () => {
    if (savingRef.current) return
    savingRef.current = true
    setSaving(true); setError('')
    try {
      const validation = validatePreferences(preferences)
      if (!validation.ok) throw new Error(validation.errors.join(' '))
      const nextPreferences = applyServicePriceReferences(validation.value, prices)
      const saved = await saveConfiguration(fullName.trim(), prices, template, nextPreferences, true)
      setPreferences(saved.preferences)
      setPrices(saved.service_prices)
      setTemplate(saved.whatsapp_template)
      await refresh()
      toast('Configurações salvas.')
    } catch (cause) {
      const message = cause instanceof Error ? cause.message : 'Não foi possível salvar as configurações.'
      setError(message)
      toast(message, 'error')
    } finally {
      savingRef.current = false
      setSaving(false)
    }
  }

  const exportTeamBackup = async () => {
    const scope = backupScopeRef.current
    if (!scope || !team || !writesPausedConfirmed || exportingRef.current || savingRef.current) return
    const requestId = ++exportRequestRef.current
    const isCurrent = () => mountedRef.current && backupScopeRef.current === scope && exportRequestRef.current === requestId
    activeExportIdRef.current = requestId
    exportingRef.current = true
    setExporting(true)
    setBackupError('')
    setBackupMessage('')
    try {
      const blob = await exportBackup(true)
      if (!isCurrent()) return
      const url = URL.createObjectURL(blob)
      const anchor = document.createElement('a')
      anchor.href = url
      anchor.download = `ber-crm-backup-${new Date().toISOString().replace(/[:.]/g, '-')}.zip`
      document.body.appendChild(anchor)
      try {
        anchor.click()
      } finally {
        anchor.remove()
        URL.revokeObjectURL(url)
      }
      setWritesPausedConfirmed(false)
      setBackupMessage('Backup ZIP gerado localmente. Guarde o arquivo em local seguro e mantenha a pausa até o navegador concluir o download.')
      toast('Backup ZIP exportado.')
    } catch (cause) {
      if (isCurrent()) {
        const message = cause instanceof Error && cause.message
          ? cause.message
          : 'Não foi possível exportar o backup.'
        setBackupError(message)
        toast(message, 'error')
      }
    } finally {
      if (mountedRef.current && activeExportIdRef.current === requestId) {
        activeExportIdRef.current = null
        exportingRef.current = false
        setExporting(false)
      }
    }
  }

  function updateService(index: number, patch: Partial<UserPreferences['company']['services'][number]>) {
    setPreferences((current) => ({ ...current, company: { ...current.company,
      services: current.company.services.map((service, position) => position === index ? { ...service, ...patch } : service),
    } }))
  }

  if (loading) return <Skeleton className="h-96" />

  if (loadError) {
    return (
      <div className="mx-auto flex max-w-3xl flex-col gap-5">
        <h1 className="font-display text-xl font-bold text-ink">Configurações</h1>
        <Card className="border-danger/40" role="alert">
          <p className="text-sm text-danger">{loadError}</p>
          <Button type="button" variant="outline" className="mt-3" onClick={reload}>
            Tentar novamente
          </Button>
        </Card>
      </div>
    )
  }

  const referenceValues = applyServicePriceReferences(preferences, prices)

  return (
    <div className="mx-auto flex max-w-3xl flex-col gap-5">
      <h1 className="font-display text-xl font-bold text-ink">Configurações</h1>

      <Card title="Perfil" dot="mint">
        <div className="grid grid-cols-1 gap-3 sm:grid-cols-2">
          <Input
            label="Seu nome"
            value={fullName}
            onChange={(e) => setFullName(e.target.value)}
            placeholder="Como você aparece no CRM"
          />
          <Input label="E-mail" value={user?.email ?? ''} disabled />
        </div>
      </Card>

      <Card title="Empresa e serviços" dot="mint" className="space-y-4">
        <Input label="Nome da empresa" value={preferences.company.name} maxLength={120}
          onChange={(event) => setPreferences((current) => ({ ...current, company: { ...current.company, name: event.target.value } }))} />
        <Textarea label="Notas comerciais" value={preferences.company.commercialNotes} maxLength={2000}
          onChange={(event) => setPreferences((current) => ({ ...current, company: { ...current.company, commercialNotes: event.target.value } }))} />
        <DraftInput label="Formas de pagamento da empresa" value={preferences.company.paymentMethods.join(', ')}
          onText={(text) => setPreferences((current) => ({ ...current, company: { ...current.company, paymentMethods: splitList(text) } }))} />
        <div className="space-y-3">
          {preferences.company.services.map((service, index) => <div key={service.code} className="grid gap-3 sm:grid-cols-3">
            <Input label={`Serviço ${index + 1}`} value={service.label} maxLength={60}
              onChange={(event) => updateService(index, { label: event.target.value })} />
            <Input label={`Prazo padrão em dias — ${service.label || service.code}`} type="number" min={1} max={365}
              value={String(service.defaultDays)}
              onChange={(event) => updateService(index, { defaultDays: Number(event.target.value) })} />
            <p className="self-end text-sm text-muted">Código imutável: {service.code}</p>
          </div>)}
        </div>
      </Card>

      <Card title="Equipe" dot="pink">
        {team ? (
          <>
            <p className="text-sm text-ink">{team.name}</p>
            <p className="mt-1 text-xs text-muted">
              {members.length} {members.length === 1 ? 'pessoa' : 'pessoas'}
              {' '}{members.length === 1 ? 'compartilha' : 'compartilham'} estes cadastros:
              {/* Mesmo rótulo da página Equipe, vindo de lib/teams: duas telas, uma falta só. */}
              {' '}{members.map((member) => member.full_name ?? member.email ?? UNKNOWN_MEMBER_LABEL).join(', ')}.
            </p>
            <Link
              to="/equipe"
              className="mt-3 inline-flex h-9 items-center gap-2 rounded-xl border border-line bg-elevated px-3 text-sm text-ink transition-colors hover:bg-line"
            >
              <UsersRound className="h-4 w-4" aria-hidden="true" />
              Gerenciar equipe
            </Link>
          </>
        ) : teamLoading || teamError ? (
          <p className="text-sm text-muted">Ainda não foi possível confirmar a equipe desta conta.</p>
        ) : (
          <p className="text-sm text-muted">
            Sua conta ainda não tem equipe.{' '}
            <Link to="/equipe" className="text-mint underline underline-offset-2">
              Criar equipe
            </Link>
            .
          </p>
        )}
      </Card>

      <Card title="Preços padrão por serviço" dot="lime">
        <p className="mb-3 text-xs text-muted">
          Usados como sugestão de valor estimado ao cadastrar leads. Valores estimados não são faturamento.
        </p>
        <div className="grid grid-cols-1 gap-3 sm:grid-cols-2">
          {(Object.keys(SERVICE_LABELS) as Array<keyof ServicePrices>).map((key) => {
            const referenceValueCents = referenceValues.company.services
              .find((service) => service.code === key)?.referenceValueCents
            return <div key={key} className="space-y-1">
              <DraftInput
                label={`${SERVICE_LABELS[key]} (R$)`}
                type="text"
                inputMode="decimal"
                value={String(prices[key])}
                onText={(text) => {
                  const parsed = Number(text.replace(',', '.'))
                  if (!Number.isFinite(parsed)) return false
                  const value = Math.max(0, parsed)
                  if (parseMoneyInput(String(value)) === null) return false
                  const nextPrices = { ...prices, [key]: value }
                  setPrices(nextPrices)
                  setPreferences((current) => applyServicePriceReferences(current, nextPrices))
                  if (parsed < 0) return false
                }}
              />
              {referenceValueCents !== null && referenceValueCents !== undefined && (
                <p className="text-xs text-muted">Referência: {formatMoney(referenceValueCents)}</p>
              )}
            </div>
          })}
        </div>
      </Card>

      <Card title="Comercial e prospecção" dot="pink" className="space-y-4">
        <Select label="Status comercial padrão" value={preferences.commercial.defaultStatus}
          options={preferences.commercial.statusOrder.map((status) => ({
            value: status, label: preferences.commercial.statusLabels[status],
          }))}
          onChange={(event) => setPreferences((current) => ({ ...current, commercial: {
            ...current.commercial, defaultStatus: event.target.value,
          } }))} />
        <DraftInput label="Ordem dos status (separada por vírgula)" value={preferences.commercial.statusOrder.join(', ')}
          onText={(text) => setPreferences((current) => ({ ...current, commercial: { ...current.commercial, statusOrder: splitList(text) } }))} />
        {preferences.commercial.statusOrder.map((status) => <Input key={status} label={`Rótulo comercial — ${status}`}
          value={preferences.commercial.statusLabels[status] ?? ''}
          onChange={(event) => setPreferences((current) => ({ ...current, commercial: { ...current.commercial,
            statusLabels: { ...current.commercial.statusLabels, [status]: event.target.value },
          } }))} />)}
        <DraftInput label="Intervalos de follow-up em dias" value={preferences.commercial.followupIntervalsDays.join(', ')}
          onText={(text) => setPreferences((current) => ({ ...current, commercial: { ...current.commercial,
            followupIntervalsDays: splitList(text).map(Number).filter(Number.isInteger),
          } }))} />
        <div className="grid gap-3 sm:grid-cols-3">
          {(['veryHigh', 'high', 'medium'] as const).map((key) => <Input key={key} type="number" min={0} max={100}
            label={`Threshold ${key}`} value={String(preferences.commercial.scoringThresholds[key])}
            onChange={(event) => setPreferences((current) => ({ ...current, commercial: { ...current.commercial,
              scoringThresholds: { ...current.commercial.scoringThresholds, [key]: Number(event.target.value) },
            } }))} />)}
        </div>
        <OpportunityRecalculationCard thresholds={preferences.commercial.scoringThresholds} />
      </Card>

      <Card title="Oportunidades" dot="lime" className="space-y-4">
        {Object.entries(preferences.opportunities.needLabels).map(([need, label]) => <Input key={need}
          label={`Rótulo da necessidade — ${need}`} value={label}
          onChange={(event) => setPreferences((current) => ({ ...current, opportunities: { needLabels: {
            ...current.opportunities.needLabels, [need]: event.target.value,
          } } }))} />)}
        <p className="text-sm text-muted">Scores e necessidades já gravados não são recalculados ao salvar.</p>
      </Card>

      <Card title="Projetos" dot="accent" className="space-y-4">
        <DraftInput label="Categorias de tarefa" value={preferences.projects.taskCategories.join(', ')}
          onText={(text) => setPreferences((current) => ({ ...current, projects: { ...current.projects, taskCategories: splitList(text) } }))} />
        {Object.entries(preferences.projects.statusLabels).map(([status, label]) => <Input key={status}
          label={`Rótulo de projeto — ${status}`} value={label}
          onChange={(event) => setPreferences((current) => ({ ...current, projects: { ...current.projects,
            statusLabels: { ...current.projects.statusLabels, [status]: event.target.value },
          } }))} />)}
      </Card>

      <Card title="Financeiro" dot="mint" className="space-y-4">
        <Select label="Exibição financeira" value={preferences.finance.display}
          options={[{ value: 'comfortable', label: 'Confortável' }, { value: 'compact', label: 'Compacta' }]}
          onChange={(event) => setPreferences((current) => ({ ...current, finance: {
            ...current.finance, display: event.target.value as 'compact' | 'comfortable',
          } }))} />
        <p className="text-sm text-muted">Categorias de receita são gerenciadas no recebimento. Categorias de despesa continuam no financeiro.</p>
      </Card>

      <Card title="Interface" dot="pink" className="space-y-4">
        <Select label="Densidade" value={preferences.ui.density}
          options={[{ value: 'comfortable', label: 'Confortável' }, { value: 'compact', label: 'Compacta' }]}
          onChange={(event) => setPreferences((current) => ({ ...current, ui: {
            ...current.ui, density: event.target.value as 'compact' | 'comfortable',
          } }))} />
        <Select label="Itens por página" value={String(preferences.ui.itemsPerPage)}
          options={[10, 20, 50, 100].map((value) => ({ value: String(value), label: String(value) }))}
          onChange={(event) => setPreferences((current) => ({ ...current, ui: {
            ...current.ui, itemsPerPage: Number(event.target.value),
          } }))} />
        <Select label="Ordenação padrão de leads" value={preferences.ui.defaultLeadSort}
          options={[
            { value: 'created_desc', label: 'Mais recentes' }, { value: 'created_asc', label: 'Mais antigos' },
            { value: 'score_desc', label: 'Maior score' }, { value: 'score_asc', label: 'Menor score' },
          ]}
          onChange={(event) => setPreferences((current) => ({ ...current, ui: {
            ...current.ui, defaultLeadSort: event.target.value,
          } }))} />
      </Card>

      <Card title="Mensagem inicial do WhatsApp" dot="accent">
        <Textarea
          label="Template (editável a cada envio)"
          value={template}
          onChange={(e) => setTemplate(e.target.value)}
          placeholder="Olá! Sou especializado em sites para negócios locais. Vi que vocês ainda não têm um site e posso ajudar..."
        />
        {template.trim() && (
          <div className="mt-3 rounded-xl border border-line bg-elevated p-3">
            <p className="text-xs text-muted">Preview:</p>
            <p className="mt-1 whitespace-pre-wrap text-sm text-ink">{template}</p>
          </div>
        )}
        <p className="mt-2 text-xs text-muted">
          O CRM nunca envia mensagens automaticamente. Você revisa e envia manualmente no WhatsApp.
        </p>
      </Card>

      <Card title="Backup" dot="mint" className="space-y-3">
        <p className="text-sm text-muted">
          O backup manual não substitui o backup gerenciado do banco. Planos gratuitos têm limites de retenção e tamanho.
        </p>
        <p className="text-sm text-muted">
          Este arquivo ainda não pode ser restaurado pelo CRM. Guarde o ZIP apenas como cópia local de segurança.
        </p>
        <p className="text-xs text-muted">
          A coleta usa consultas independentes (snapshot lógico multi-query), sem consistência transacional entre tabelas. Sem pausa real de todas as sessões, membros da equipe e jobs escritores, as consultas podem refletir instantes diferentes.
        </p>
        {!team && (
          <p className="text-sm text-muted">Crie ou entre em uma equipe para exportar o backup.</p>
        )}
        <label className="flex items-start gap-2 text-sm text-ink">
          <input
            type="checkbox"
            checked={writesPausedConfirmed}
            disabled={!team || exporting}
            onChange={(event) => setWritesPausedConfirmed(event.target.checked)}
          />
          Confirmo que as alterações no CRM estão pausadas em todas as sessões até o término da exportação.
        </label>
        <div>
          <Button
            type="button"
            variant="outline"
            loading={exporting}
            disabled={!team || !writesPausedConfirmed || saving}
            onClick={() => void exportTeamBackup()}
          >
            <HardDriveDownload className="h-4 w-4" aria-hidden="true" />
            Exportar backup
          </Button>
        </div>
        {backupMessage && <p role="status" className="text-sm text-mint">{backupMessage}</p>}
        {backupError && <p role="alert" className="text-sm text-danger">{backupError}</p>}
      </Card>

      {error && <p role="alert" className="text-sm text-danger">{error}</p>}

      <div className="flex justify-end">
        <Button type="button" variant="mint" loading={saving} onClick={() => void save()}>
          <Save className="h-4 w-4" aria-hidden="true" />
          Salvar configurações
        </Button>
      </div>
    </div>
  )
}
