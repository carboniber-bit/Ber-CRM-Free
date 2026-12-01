import { useEffect, useState, type ReactNode } from 'react'
import { Link, Navigate, useNavigate, useParams } from 'react-router-dom'
import { Mail, ShieldCheck, TriangleAlert } from 'lucide-react'
import { Button } from '../components/ui/Button'
import { Card } from '../components/ui/Card'
import { Skeleton } from '../components/ui/Skeleton'
import { useAuth } from '../hooks/useAuth'
import { useTeamContext } from '../hooks/useTeamContext'
import { formatInviteExpiry } from '../lib/teams'
import { acceptTeamInvite, previewTeamInvite } from '../services/teamService'
import { TEAM_INVITE_STATUS_LABELS, type InvitePreview } from '../types/team'

type Phase =
  | { kind: 'loading' }
  | { kind: 'error'; message: string }
  | { kind: 'ready'; preview: InvitePreview }

function Panel({ children }: { children: ReactNode }) {
  return <div className="flex flex-col gap-4">{children}</div>
}

export function TeamInvitationPage() {
  const { token = '' } = useParams()
  const auth = useAuth()
  const { refresh } = useTeamContext()
  const navigate = useNavigate()
  const [phase, setPhase] = useState<Phase>({ kind: 'loading' })
  const [accepting, setAccepting] = useState(false)
  const [acceptError, setAcceptError] = useState<string | null>(null)
  const [accepted, setAccepted] = useState(false)

  useEffect(() => {
    let active = true
    previewTeamInvite(token)
      .then((preview) => { if (active) setPhase({ kind: 'ready', preview }) })
      .catch((e: unknown) => {
        if (!active) return
        setPhase({
          kind: 'error',
          message: e instanceof Error && e.message ? e.message : 'Não foi possível carregar o convite.',
        })
      })
    return () => { active = false }
  }, [token])

  const loginHref = `/login?next=${encodeURIComponent(`/convite/${token}`)}`

  if (accepted) return <Navigate to="/equipe" replace />
  if (auth.loading || phase.kind === 'loading') return <Skeleton className="h-64" />

  if (phase.kind === 'error') {
    return (
      <Panel>
        <Card title="Convite" dot="danger">
          <div role="alert" className="flex items-start gap-3">
            <TriangleAlert className="mt-0.5 h-5 w-5 shrink-0 text-danger" aria-hidden="true" />
            <p className="text-sm text-danger">{phase.message}</p>
          </div>
          <Link to="/login" className="mt-4 inline-block text-sm text-accent underline underline-offset-2">
            Ir para o login
          </Link>
        </Card>
      </Panel>
    )
  }

  const { preview } = phase

  if (preview.status !== 'pending') {
    return (
      <Panel>
        <Card title="Convite indisponível" dot="muted">
          <p className="text-sm text-ink">
            Este convite para <span className="font-medium">{preview.team_name}</span> está{' '}
            {TEAM_INVITE_STATUS_LABELS[preview.status].toLowerCase()} e não pode mais ser aceito.
          </p>
          <p className="mt-2 text-xs text-muted">
            Peça um novo convite a quem administra a equipe. Convites valem por 7 dias e só funcionam uma vez.
          </p>
          <Link to="/login" className="mt-4 inline-block text-sm text-accent underline underline-offset-2">
            Ir para o login
          </Link>
        </Card>
      </Panel>
    )
  }

  if (!auth.session) {
    return (
      <Panel>
        <Card title="Convite para equipe" dot="mint">
          <p className="text-sm text-ink">
            {preview.invited_by_name ?? 'O administrador'} convidou <span className="font-medium">{preview.email}</span>
            {' '}para a equipe <span className="font-medium">{preview.team_name}</span>.
          </p>
          <p className="mt-2 text-xs text-muted">
            Expira em {formatInviteExpiry(preview.expires_at)}. Todos os membros são administradores: veem e editam
            os mesmos cadastros.
          </p>
          <div className="mt-4 flex flex-col gap-2">
            <Link
              to={`/criar-conta?email=${encodeURIComponent(preview.email)}&invite=${encodeURIComponent(token)}`}
              className="inline-flex h-10 items-center justify-center gap-2 rounded-xl bg-mint px-4 text-sm font-medium text-bg transition-colors hover:bg-mint/85"
            >
              <Mail className="h-4 w-4" aria-hidden="true" />
              Criar conta com este e-mail
            </Link>
            <Link
              to={loginHref}
              className="inline-flex h-10 items-center justify-center gap-2 rounded-xl border border-line bg-surface px-4 text-sm text-ink transition-colors hover:bg-elevated"
            >
              Já tenho conta
            </Link>
          </div>
        </Card>
      </Panel>
    )
  }

  if (!preview.is_mine) {
    return (
      <Panel>
        <Card title="Convite para outra conta" dot="accent">
          <p className="text-sm text-ink">
            Este convite foi emitido para outro e-mail: <span className="font-medium">{preview.email}</span>.
          </p>
          <p className="mt-2 text-xs text-muted">
            Você está conectado como {auth.user?.email ?? 'esta conta'}. A equipe é vinculada ao e-mail do
            convite, não ao link.
          </p>
          <Button
            variant="outline"
            className="mt-4"
            onClick={() => {
              void (async () => {
                await auth.signOut()
                navigate(loginHref, { replace: true })
              })()
            }}
          >
            Sair desta conta
          </Button>
        </Card>
      </Panel>
    )
  }

  return (
    <Panel>
      <Card title="Convite para equipe" dot="mint">
        <p className="text-sm text-ink">
          Sua conta <span className="font-medium">{auth.user?.email}</span> pode entrar na equipe{' '}
          <span className="font-medium">{preview.team_name}</span>.
        </p>
        {acceptError && (
          <p
            role="alert"
            className="mt-3 rounded-xl border border-danger/30 bg-danger/10 px-3.5 py-2.5 text-sm text-danger"
          >
            {acceptError}
          </p>
        )}
        <p className="mt-3 text-xs text-muted">
          Ao aceitar, você passa a ver os cadastros da equipe e eles passam a ver os seus. O bloqueio de lead
          duplicado passa a valer para os dois lados.
        </p>
        <Button
          variant="mint"
          className="mt-4"
          loading={accepting}
          onClick={() => {
            void (async () => {
              setAcceptError(null)
              setAccepting(true)
              try {
                await acceptTeamInvite(token)
                await refresh()
                setAccepted(true)
              } catch (e) {
                setAcceptError(e instanceof Error ? e.message : 'Não foi possível aceitar o convite.')
              } finally {
                setAccepting(false)
              }
            })()
          }}
        >
          <ShieldCheck className="h-4 w-4" aria-hidden="true" />
          Aceitar convite
        </Button>
      </Card>
    </Panel>
  )
}
