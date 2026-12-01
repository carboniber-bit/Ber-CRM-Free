import { createContext } from 'react'
import type { Team, TeamInvite, TeamMember, TeamSnapshot } from '../../types/team'

// As sete chaves e a ordem abaixo são o contrato que `src/hooks/useTeamContext.ts` e as Tasks
// 8/9/10/12 consomem. Nada aqui é reordenado ou renomeado pela rodada de fix: o shape é testado.
export interface TeamContextValue {
  // `snapshot !== null` significa "equipe ativa carregada para a conta vigente": o payload da RPC
  // sem equipe ativa publica `snapshot: null` junto de `team: null` (caso "zera o snapshot quando a
  // RPC devolve payload sem equipe ativa"). Dado de outra conta não é publicado em nenhum render,
  // nem no commit da troca (casos "nunca publica a equipe da conta anterior enquanto a nova carrega"
  // e "nenhum commit da conta nova contém dado da conta anterior", com sonda de commit).
  snapshot: TeamSnapshot | null
  team: Team | null
  // `members`/`invites` são constantes de módulo quando não há snapshot, e não listas novas por
  // render: as Tasks 9/10/12 colocam os dois em array de dependências (casos "o valor do contexto é
  // estável entre renders sem mudança de dados" e "conta sem equipe publica a mesma lista vazia em
  // todo render").
  members: TeamMember[]
  invites: TeamInvite[]
  // `loading` é true enquanto a conta vigente não tem resposta: já no primeiro render de uma
  // identidade nova, antes de qualquer escrita (caso "a resposta atrasada não derruba o loading da
  // carga vigente"), e durante um `refresh()` — que é o que o gate `loading && !team` da Task 8/9 lê.
  loading: boolean
  // `error` some enquanto há recarga da mesma conta, e o erro de uma conta nunca é publicado para
  // outra (caso "refresh publica loading e limpa o erro sem esperar a resposta").
  error: string | null
  // Recarrega o snapshot da conta vigente **sem esvaziar a tela**: `snapshot`/`team` continuam
  // publicados durante o voo (caso "refresh mantém o snapshot na tela enquanto recarrega"). A
  // promessa resolve quando termina a carga da conta capturada no closure do `value`, e não a da
  // conta vigente: um `refresh()` segurado por um filho através de uma troca de sessão consulta a
  // RPC e toma o slot da requisição em voo, então a resposta da conta vigente é descartada e
  // `loading` continua true (caracterizado no caso "refresh de closure antigo consulta e não
  // publica a conta antiga para a vigente"; sem sessão a chamada é no-op e não consulta — caso
  // "refresh sem sessão não consulta e não publica loading").
  refresh: () => Promise<void>
}

export const TeamContext = createContext<TeamContextValue | null>(null)
