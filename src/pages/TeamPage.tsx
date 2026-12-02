import { useEffect, useState, type FormEvent } from 'react'
import { KeyRound, Mail, UsersRound } from 'lucide-react'
import { Button } from '../components/ui/Button'
import { Card } from '../components/ui/Card'
import { ConfirmDialog } from '../components/ui/ConfirmDialog'
import { Input } from '../components/ui/Input'
import { Skeleton } from '../components/ui/Skeleton'
import { useAuth } from '../hooks/useAuth'
import { useTeamContext } from '../hooks/useTeamContext'
import { useToast } from '../hooks/useToast'
import {
  buildInviteEmailDraft,
  formatTeamDateTime,
  inviteDisplayStatus,
  teamInviteUrl,
  UNKNOWN_MEMBER_LABEL,
} from '../lib/teams'
import {
  createOwnTeam,
  createTeamInvite,
  leaveTeam,
  renameTeam,
  revokeTeamInvite,
} from '../services/teamService'
import { TEAM_INVITE_STATUS_LABELS, type CreatedTeamInvite } from '../types/team'

type BusyAction = 'create' | 'rename' | 'invite' | 'revoke' | 'leave'

export function TeamPage() {
  const { team, members, invites, loading, error, refresh } = useTeamContext()
  const { user } = useAuth()
  const { toast } = useToast()
  const [teamName, setTeamName] = useState('')
  const [renameValue, setRenameValue] = useState('')
  const [inviteEmail, setInviteEmail] = useState('')
  const [lastInvite, setLastInvite] = useState<CreatedTeamInvite | null>(null)
  const [busy, setBusy] = useState<BusyAction | null>(null)
  // A saída é a única ação desta tela que tira a pessoa da tela: ela sempre passa pelo
  // ConfirmDialog, nunca por um clique direto no RPC (ruling do brief, §3d).
  const [leaveOpen, setLeaveOpen] = useState(false)
  // Relógio do render no padrão da casa (DashboardPage/FollowUpsPage): um convite que vence com a
  // página aberta tem que aparecer como expirado sem recarga de dados — e sem ler `new Date()`
  // no corpo do render.
  const [nowIso, setNowIso] = useState(() => new Date().toISOString())

  // `team` chega null enquanto o snapshot carrega, então useState(team.name) é impossível; o efeito precisa
  // viver antes dos returns antecipados para não mudar a ordem dos hooks entre renders.
  useEffect(() => {
    setRenameValue(team?.name ?? '')
  }, [team?.name])

  useEffect(() => {
    const timer = window.setInterval(() => setNowIso(new Date().toISOString()), 60_000)
    return () => window.clearInterval(timer)
  }, [])

  if (loading && !team) return <Skeleton className="h-96" />

  // O gate exige `! team` porque a tela de erro abaixo substitui tudo: quando já existe equipe
  // carregada, o aviso vive junto do snapshot (bloco em 189) em vez de jogar o snapshot fora.
  if (error && !team) {
    return (
      <div className="flex flex-col gap-5">
        <h1 className="font-display text-xl font-bold text-ink">Equipe</h1>
        <Card className="border-danger/40" role="alert">
          <p className="text-sm text-danger">{error}</p>
          <Button variant="outline" className="mt-3" onClick={() => void refresh()}>
            Tentar novamente
          </Button>
        </Card>
      </div>
    )
  }

  if (!team) {
    const nameTooShort = teamName.trim().length > 0 && teamName.trim().length < 2
    const create = async (event: FormEvent) => {
      event.preventDefault()
      setBusy('create')
      try {
        await createOwnTeam(teamName)
        setTeamName('')
        await refresh()
        toast('Equipe criada. Convide as outras contas para usarem os mesmos cadastros.')
      } catch (e) {
        toast(e instanceof Error ? e.message : 'Não foi possível criar a equipe.', 'error')
      } finally {
        setBusy(null)
      }
    }
    return (
      <div className="flex flex-col gap-5">
        <h1 className="font-display text-xl font-bold text-ink">Equipe</h1>
        <Card title="Sua equipe" dot="mint">
          <p className="text-sm text-muted">
            Esta tela aparece porque a conta ainda não tem equipe. Quem já tinha cadastros ganhou uma
            equipe automática do sistema: nessa conta a página abre direto na equipe, e quem administra
            renomeia e convida. Numa equipe criada aqui, os cadastros de leads, clientes, projetos e
            financeiro que esta conta fizer passam a ser os mesmos para todos os membros — inclusive o
            bloqueio de cadastro duplicado.
          </p>
          <form onSubmit={(e) => void create(e)} className="mt-4 flex flex-col gap-4 sm:flex-row sm:items-end" noValidate>
            <Input
              label="Nome da equipe"
              placeholder="Ber Studio"
              value={teamName}
              onChange={(e) => setTeamName(e.target.value)}
              error={nameTooShort ? 'Use pelo menos 2 caracteres.' : undefined}
              className="sm:flex-1"
            />
            <Button type="submit" variant="mint" loading={busy === 'create'} disabled={teamName.trim().length < 2}>
              <UsersRound className="h-4 w-4" />
              Criar equipe
            </Button>
          </form>
          <p className="mt-3 text-xs text-muted/70">
            Esta conta vira administradora da equipe. Nada é importado de outras contas por este botão:
            os cadastros dela entram na equipe a partir de agora, e cada convidado aceita pelo próprio
            e-mail.
          </p>
        </Card>
      </div>
    )
  }

  const inviterName = members.find((member) => member.user_id === user?.id)?.full_name ?? null
  const inviteUrl = lastInvite ? teamInviteUrl(window.location.origin, lastInvite.token) : null
  const emailDraft = lastInvite && inviteUrl
    ? buildInviteEmailDraft({
        teamName: team.name,
        inviterName,
        inviteeEmail: lastInvite.email,
        url: inviteUrl,
      })
    : null

  const rename = async (event: FormEvent) => {
    event.preventDefault()
    setBusy('rename')
    try {
      await renameTeam(renameValue)
      await refresh()
      toast('Nome da equipe atualizado.')
    } catch (e) {
      toast(e instanceof Error ? e.message : 'Não foi possível renomear a equipe.', 'error')
    } finally {
      setBusy(null)
    }
  }

  const invite = async (event: FormEvent) => {
    event.preventDefault()
    setBusy('invite')
    try {
      setLastInvite(await createTeamInvite(inviteEmail))
      setInviteEmail('')
      await refresh()
      toast('Convite gerado. Envie o link manualmente — o sistema não dispara e-mails.')
    } catch (e) {
      toast(e instanceof Error ? e.message : 'Não foi possível gerar o convite.', 'error')
    } finally {
      setBusy(null)
    }
  }

  const revoke = async (inviteId: string) => {
    setBusy('revoke')
    try {
      await revokeTeamInvite(inviteId)
      // O token revogado passa a ser recusado pelo banco: descartar o painel se ele é justamente
      // o convite que está em tela, senão a página continua oferecendo link e rascunho mortos.
      if (lastInvite?.invite_id === inviteId) setLastInvite(null)
      await refresh()
      toast('Convite revogado.')
    } catch (e) {
      toast(e instanceof Error ? e.message : 'Não foi possível revogar o convite.', 'error')
    } finally {
      setBusy(null)
    }
  }

  const leave = async () => {
    setBusy('leave')
    try {
      await leaveTeam()
      // Mesma razão do revoke: o token do convite foi emitido para a equipe que acaba de morrer
      // para esta conta — oferecê-lo depois da saída é oferecer um link que o banco recusa.
      setLastInvite(null)
      setInviteEmail('')
      setLeaveOpen(false)
      await refresh()
      toast('Você saiu da equipe.')
    } catch (e) {
      // Sem refresh no caminho de erro: se o banco recusou, o snapshot continua sendo a verdade.
      setLeaveOpen(false)
      toast(e instanceof Error ? e.message : 'Não foi possível sair da equipe.', 'error')
    } finally {
      setBusy(null)
    }
  }

  return (
    <div className="flex flex-col gap-5">
      <div>
        <h1 className="font-display text-xl font-bold text-ink">Equipe</h1>
        <p className="mt-1 text-sm text-muted">
          {members.length} {members.length === 1 ? 'pessoa' : 'pessoas'} {members.length === 1 ? 'compartilha' : 'compartilham'} os mesmos cadastros.
        </p>
      </div>

      {/* Falha de `refresh()` com equipe na tela: o snapshot antigo continua listando (é o que a
          pessoa já viu), mas ele deixou de ser garantia de novidade — sem este aviso a página fica
          muda e o membro removido ou o convite revogado seguem aparecendo como vivos. Mesmo card do
          ramo de erro sem equipe, por baixo do cabeçalho e sem sumir com o resto. */}
      {error ? (
        <Card className="border-danger/40" role="alert">
          <p className="text-sm text-danger">{error}</p>
          <Button variant="outline" className="mt-3" onClick={() => void refresh()}>
            Tentar novamente
          </Button>
        </Card>
      ) : null}

      <Card title="Equipe" dot="mint">
        <p className="text-sm text-ink">{team.name}</p>
        <form onSubmit={(e) => void rename(e)} className="mt-4 flex flex-col gap-4 sm:flex-row sm:items-end" noValidate>
          <Input
            label="Nome da equipe"
            placeholder={team.name}
            value={renameValue}
            onChange={(e) => setRenameValue(e.target.value)}
            className="sm:flex-1"
          />
          <Button type="submit" variant="outline" loading={busy === 'rename'} disabled={renameValue.trim().length < 2}>
            Salvar nome
          </Button>
        </form>
        <p className="mt-3 text-xs text-muted/70">
          O nome aparece nos convites. Ele não muda dados nem permissões: todos os membros são administradores.
        </p>
      </Card>

      <Card title="Membros" dot="accent">
        <ul className="flex flex-col divide-y divide-line">
          {members.map((member) => (
            <li key={member.user_id} className="flex flex-wrap items-center justify-between gap-2 py-2.5">
              <div>
                <p className="text-sm text-ink">{member.full_name ?? member.email ?? UNKNOWN_MEMBER_LABEL}</p>
                {/* Sem full_name o rótulo já é o e-mail; repetir a linha duplicaria o mesmo texto. */}
                {member.full_name ? (
                  <p className="text-xs text-muted">{member.email ?? 'e-mail indisponível'}</p>
                ) : null}
              </div>
              <div className="flex flex-wrap items-center gap-3">
                <span className="text-xs text-muted">
                  {member.user_id === team.founder_user_id ? 'Fundador · ' : ''}
                  {member.user_id === user?.id ? 'você · ' : ''}
                  entrou em {formatTeamDateTime(member.joined_at)}
                </span>
                {/* Self-scoped por construção, igual à RPC (`leave_team()` não recebe usuário): o
                    predicate é o mesmo do rótulo "você" acima. Não existe botão para tirar outra
                    pessoa desta equipe — o motivo de Segurança da 0011 continua valendo para terceiros. */}
                {member.user_id === user?.id ? (
                  <Button variant="outline" loading={busy === 'leave'} onClick={() => setLeaveOpen(true)}>
                    Sair da equipe
                  </Button>
                ) : null}
              </div>
            </li>
          ))}
        </ul>
        <ConfirmDialog
          open={leaveOpen}
          title="Sair da equipe"
          description="Você perde o acesso aos cadastros da equipe, inclusive os que criou — eles continuam com quem ficar, e nada é apagado. Para voltar, crie uma equipe nova ou aceite um convite."
          confirmLabel="Confirmar saída"
          loading={busy === 'leave'}
          onConfirm={() => void leave()}
          onCancel={() => setLeaveOpen(false)}
        />
      </Card>

      <Card title="Convidar por e-mail" dot="lime">
        <form onSubmit={(e) => void invite(e)} className="flex flex-col gap-4 sm:flex-row sm:items-end" noValidate>
          <Input
            label="E-mail para convidar"
            type="email"
            placeholder="irmao@exemplo.com"
            value={inviteEmail}
            onChange={(e) => setInviteEmail(e.target.value)}
            className="sm:flex-1"
          />
          <Button type="submit" variant="mint" loading={busy === 'invite'} disabled={!inviteEmail.includes('@')}>
            <Mail className="h-4 w-4" />
            Gerar convite
          </Button>
        </form>
        {lastInvite && inviteUrl && emailDraft && (
          <div className="mt-4 rounded-2xl border border-lime/30 bg-lime/5 p-4" role="status">
            <p className="text-sm font-medium text-ink">Convite para {lastInvite.email}</p>
            <p className="mt-1 text-xs text-muted">
              Expira em {formatTeamDateTime(lastInvite.expires_at)} e só pode ser usado uma vez, pelo e-mail
              convidado. O Ber CRM não envia e-mails: copie o link ou abra o rascunho abaixo.
            </p>
            <Input
              label="Link do convite"
              readOnly
              value={inviteUrl}
              onFocus={(e) => e.currentTarget.select()}
              className="mt-3 bg-surface"
            />
            <a
              href={`mailto:${lastInvite.email}?subject=${encodeURIComponent(emailDraft.subject)}&body=${encodeURIComponent(emailDraft.body)}`}
              className="mt-3 inline-flex h-9 items-center gap-2 rounded-xl border border-line bg-surface px-3 text-sm text-ink transition-colors hover:bg-elevated"
            >
              <KeyRound className="h-4 w-4" />
              Abrir rascunho de e-mail
            </a>
          </div>
        )}
      </Card>

      <Card title="Convites" dot="pink">
        {invites.length === 0 ? (
          <p className="text-sm text-muted">Nenhum convite gerado ainda.</p>
        ) : (
          <ul className="flex flex-col divide-y divide-line">
            {invites.map((invite) => {
              const status = inviteDisplayStatus(invite, nowIso)
              return (
                <li key={invite.id} className="flex flex-wrap items-center justify-between gap-2 py-2.5">
                  <div>
                    <p className="text-sm text-ink">{invite.email}</p>
                    <p className="text-xs text-muted">
                      {TEAM_INVITE_STATUS_LABELS[status]} · expira em {formatTeamDateTime(invite.expires_at)}
                    </p>
                  </div>
                  {status === 'pending' && (
                    <Button
                      variant="outline"
                      loading={busy === 'revoke'}
                      onClick={() => void revoke(invite.id)}
                      aria-label={`Revogar convite para ${invite.email}`}
                    >
                      Revogar
                    </Button>
                  )}
                </li>
              )
            })}
          </ul>
        )}
      </Card>
    </div>
  )
}
