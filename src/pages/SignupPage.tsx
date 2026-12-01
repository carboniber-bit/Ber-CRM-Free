import { useState, type FormEvent } from 'react'
import { Link, Navigate, useSearchParams } from 'react-router-dom'
import { UserPlus } from 'lucide-react'
import { Button } from '../components/ui/Button'
import { Card } from '../components/ui/Card'
import { Input } from '../components/ui/Input'
import { isSupabaseConfigured } from '../lib/supabase'
import { signUp } from '../services/authService'

export function SignupPage() {
  const [params] = useSearchParams()
  const inviteToken = params.get('invite') ?? ''
  const [fullName, setFullName] = useState('')
  const [email, setEmail] = useState(params.get('email') ?? '')
  const [password, setPassword] = useState('')
  const [confirm, setConfirm] = useState('')
  const [error, setError] = useState<string | null>(null)
  const [notice, setNotice] = useState<string | null>(null)
  const [submitting, setSubmitting] = useState(false)
  const [done, setDone] = useState(false)

  if (done) {
    // Com convite na URL e conta já confirmada (projeto com Auto Confirm), o caminho útil é o
    // aceite: a sessão existe, então /convite/:token renderiza o botão "Aceitar convite".
    if (inviteToken) return <Navigate to={`/convite/${encodeURIComponent(inviteToken)}`} replace />
    return <Navigate to="/" replace />
  }

  async function handleSubmit(event: FormEvent) {
    event.preventDefault()
    setError(null)
    setNotice(null)
    if (fullName.trim().length < 2) {
      setError('Informe seu nome — é ele que aparece nos cadastros.')
      return
    }
    if (!email.includes('@')) {
      setError('Informe um e-mail válido.')
      return
    }
    if (password.length < 6) {
      setError('A senha precisa ter pelo menos 6 caracteres.')
      return
    }
    if (password !== confirm) {
      setError('As senhas não coincidem.')
      return
    }
    setSubmitting(true)
    try {
      const result = await signUp(email.trim(), password, fullName.trim())
      if (result.needsConfirmation) {
        setNotice(
          'Conta criada. Falta a confirmação de e-mail: abra a mensagem do Supabase, confirme e '
          + (inviteToken ? 'volte ao convite para aceitar.' : 'entre no CRM.'),
        )
      } else {
        setDone(true)
      }
    } catch (e) {
      setError(e instanceof Error ? e.message : 'Não foi possível criar a conta.')
    } finally {
      setSubmitting(false)
    }
  }

  return (
    <Card title="Criar conta" dot="mint">
      <form onSubmit={(e) => void handleSubmit(e)} className="flex flex-col gap-4" noValidate>
        <Input
          label="Nome"
          autoComplete="name"
          placeholder="Como você aparece no CRM"
          value={fullName}
          onChange={(e) => setFullName(e.target.value)}
        />
        <Input
          label="E-mail"
          type="email"
          autoComplete="email"
          placeholder="voce@empresa.com"
          value={email}
          onChange={(e) => setEmail(e.target.value)}
        />
        <Input
          label="Senha"
          type="password"
          autoComplete="new-password"
          placeholder="Mínimo de 6 caracteres"
          value={password}
          onChange={(e) => setPassword(e.target.value)}
        />
        <Input
          label="Repetir senha"
          type="password"
          autoComplete="new-password"
          value={confirm}
          onChange={(e) => setConfirm(e.target.value)}
        />
        {error && (
          <p className="rounded-xl border border-danger/30 bg-danger/10 px-3.5 py-2.5 text-sm text-danger" role="alert">
            {error}
          </p>
        )}
        {notice && (
          <div className="rounded-xl border border-mint/30 bg-mint/10 px-3.5 py-2.5 text-sm text-ink" role="status">
            <p>{notice}</p>
            {inviteToken && (
              <Link
                to={`/convite/${encodeURIComponent(inviteToken)}`}
                className="mt-2 inline-block text-accent underline underline-offset-2"
              >
                Voltar para o convite
              </Link>
            )}
          </div>
        )}
        <Button
          type="submit"
          variant="mint"
          loading={submitting}
          disabled={!isSupabaseConfigured}
        >
          <UserPlus className="h-4 w-4" aria-hidden="true" />
          Criar conta
        </Button>
      </form>
      <p className="mt-4 text-xs text-muted/70">
        O e-mail precisa ser exatamente o do convite. Quem confirma a conta é o e-mail enviado pelo
        Supabase — o Ber CRM não envia nada.
      </p>
      <p className="mt-2 text-xs text-muted/70">
        <Link to="/login" className="text-accent underline underline-offset-2">
          Já tenho conta
        </Link>
      </p>
    </Card>
  )
}
