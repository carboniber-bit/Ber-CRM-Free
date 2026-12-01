import { useState, type FormEvent } from 'react'
import { Link, Navigate, useNavigate, useSearchParams } from 'react-router-dom'
import { LogIn, TriangleAlert } from 'lucide-react'
import { useAuth } from '../hooks/useAuth'
import { isSupabaseConfigured } from '../lib/supabase'
import { signIn } from '../services/authService'
import { Button } from '../components/ui/Button'
import { Card } from '../components/ui/Card'
import { Input } from '../components/ui/Input'

function internalNext(raw: string | null): string | null {
  if (!raw) return null
  if (!raw.startsWith('/')) return null
  // O que torna o guard exaustivo é a checagem de origem: o parser WHATWG remove TAB/LF/CR e trata
  // "\" como separador de caminho antes de dar o origin, então "/\evil.tld" e o TAB já decodificado
  // em "/<TAB>/evil.tld" colapsam em origem externa (medido: http://evil.tld/) e só "/\" lança, caso
  // do catch abaixo. Recusar "\" é defesa em profundidade: pega "/a\b" (vira /a/b), que a origem aceitaria.
  if (raw.includes('\\')) return null
  let probe: URL
  try {
    probe = new URL(raw, 'http://ber.internal')
  } catch {
    // Entrada que lança não é interna: é o caso defensivo de um guard que lê query string de link.
    return null
  }
  if (probe.origin !== 'http://ber.internal') return null
  if (!probe.pathname.startsWith('/') || probe.pathname.startsWith('//')) return null
  return raw
}

export function LoginPage() {
  const { session, loading } = useAuth()
  const navigate = useNavigate()
  const [params] = useSearchParams()
  const next = internalNext(params.get('next'))
  const [email, setEmail] = useState('')
  const [password, setPassword] = useState('')
  const [error, setError] = useState<string | null>(null)
  const [submitting, setSubmitting] = useState(false)

  if (!loading && session) return <Navigate to={next ?? '/'} replace />

  async function handleSubmit(event: FormEvent) {
    event.preventDefault()
    setError(null)

    if (!email.trim() || !password) {
      setError('Informe e-mail e senha.')
      return
    }

    setSubmitting(true)
    try {
      await signIn(email.trim(), password)
      navigate(next ?? '/', { replace: true })
    } catch (err) {
      setError(err instanceof Error ? err.message : 'Erro inesperado ao entrar.')
    } finally {
      setSubmitting(false)
    }
  }

  return (
    <div className="flex flex-col gap-4">
      {!isSupabaseConfigured && (
        <Card className="border-lime/30">
          <div className="flex items-start gap-3">
            <TriangleAlert className="mt-0.5 h-5 w-5 shrink-0 text-lime" />
            <div className="text-sm">
              <p className="font-medium text-ink">Supabase não configurado</p>
              <p className="mt-1 text-muted">
                Preencha as chaves no <code className="text-lime">.env.local</code> para habilitar o login.{' '}
                <Link to="/status" className="text-accent underline-offset-2 hover:underline">
                  Ver diagnóstico
                </Link>
              </p>
            </div>
          </div>
        </Card>
      )}

      <Card title="Entrar" dot="mint">
        <form onSubmit={handleSubmit} className="flex flex-col gap-4" noValidate>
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
            autoComplete="current-password"
            placeholder="Sua senha"
            value={password}
            onChange={(e) => setPassword(e.target.value)}
          />
          {error && (
            <p className="rounded-xl border border-danger/30 bg-danger/10 px-3.5 py-2.5 text-sm text-danger" role="alert">
              {error}
            </p>
          )}
          <Button type="submit" variant="mint" loading={submitting} disabled={!isSupabaseConfigured}>
            <LogIn className="h-4 w-4" />
            Entrar
          </Button>
        </form>
        <p className="mt-4 text-xs text-muted/70">
          Entrar exige conta confirmada. Se você recebeu um convite de equipe, crie sua conta com o
          mesmo e-mail do convite.{' '}
          <Link to="/criar-conta" className="text-accent underline underline-offset-2">
            Criar conta
          </Link>
        </p>
      </Card>
    </div>
  )
}