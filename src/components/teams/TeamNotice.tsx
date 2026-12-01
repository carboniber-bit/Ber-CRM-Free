import { Link } from 'react-router-dom'
import { UsersRound } from 'lucide-react'
import { useTeamContext } from '../../hooks/useTeamContext'

export function TeamNotice() {
  const { team, loading, error } = useTeamContext()
  // O gate lê as três chaves publicadas por `TeamProvider`: `loading` é true para qualquer
  // identidade ainda sem snapshot publicado (derivação no render, não só durante o voo), `error`
  // é a falha da carga vigente e `team === null` depois de `loading` false é o único estado que
  // significa "esta conta não tem equipe". `snapshot` é derivado do mesmo `team`, então checar
  // `team` basta. A migration 0011 dá uma equipe a todo dono de dados antigo, então este caso só
  // acontece em conta nova que ainda não aceitou convite nem criou equipe.
  if (loading || error || team) return null
  return (
    <div role="status" className="border-b border-line bg-elevated px-4 py-2.5 md:px-6">
      <Link to="/equipe" className="inline-flex items-start gap-2 text-sm text-ink hover:text-mint">
        <UsersRound className="mt-0.5 h-4 w-4 shrink-0" aria-hidden="true" />
        <span>
          Sua conta ainda não pertence a uma equipe. Crie uma equipe ou aceite um convite para ver e
          cadastrar junto com as outras pessoas os mesmos leads, clientes, projetos e financeiro.
        </span>
      </Link>
    </div>
  )
}
