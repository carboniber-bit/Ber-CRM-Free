# WP4 — Equipe e Colaboração: Plano de Implementação

> **For agentic workers:** REQUIRED SUB-SKILL: use `superpowers:subagent-driven-development` (recommended) ou `superpowers:executing-plans` para implementar este plano task a task. Os passos usam checkboxes (`- [ ]`) para acompanhamento.

**Goal:** Transformar o Ber CRM de um CRM de usuário único em um CRM compartilhado por uma equipe, mantendo isolamento total entre equipes diferentes.

**Architecture:** A fronteira de acesso deixa de ser `owner_id = auth.uid()` e passa a ser `team_id` validado por `public.team_members` através de funções `security definer` (`current_user_team_id()` / `is_team_member()`). `owner_id` continua sendo o autor da linha (default `auth.uid()`), **com garantia real no banco**: o ramo INSERT das policies da Seção 7.2 exige `public.is_team_member_of(team_id, owner_id)` (função `security definer` criada na Seção 3), isto é, o autor tem de ser membro da equipe da linha. A fórmula legada `with check (auth.uid() = owner_id)` (6 policies: `0002:75/129/211/239`, `0008:61/66`) é derrubada em 7.1 e **não** volta na forma antiga, porque `log_lead_status_change` (`0002:138-182`) e `log_followup_completion` (`0004:75-96`) inserem `lead_activities` com o `owner_id` do pai; a garantia de UPDATE fica no `guard_team_immutable` da Seção 8, que impede trocar de autor. e as 19 FKs compostas `(owner_id, …)` do esquema, mais as 3 FKs simples entre tabelas de negócio que eram garantidas só por policy (`lead_activities`/`lead_followups`/`lead_digital_checks`.`lead_id`, `0002:106/190/224`), são **re-keyadas para `(team_id, …)`** — 22 ao todo — para que um membro possa derivar dados de registros criados por outro. `updated_by` registra a última alteração. `user_settings` e `profiles` continuam pessoais. Convites são por e-mail com token de uso único armazenado apenas como hash, e a duplicidade de identificadores dentro da equipe é bloqueada por trigger com índice único condicional.

**Tech Stack:** React 19.3.1 + TypeScript + Vite + Tailwind v4 + React Router 7 + `@supabase/supabase-js` (somente anon key) + Vitest 5 + @testing-library/react 16 + jsdom + oxlint; PostgreSQL/RLS do Supabase Free.

**Spec:** `docs/superpowers/specs/2026-11-30-etapa3-equipe-colaboracao-design.md` (aprovada em 2026-11-30)

## Global Constraints

Cada task exige implicitamente esta seção inteira.

- **Sem Service Role Key.** Somente `VITE_SUPABASE_URL` + `VITE_SUPABASE_ANON_KEY` no frontend. Nenhuma RPC deste plano pode exigir backend, Edge Function ou chave privilegiada.
- **Sem Docker.** A máquina do usuário não suporta Docker. Testes SQL são executados no Supabase remoto (SQL Editor / `supabase db push`) mediante autorização explícita, nunca em container local.
- **Somente planos gratuitos.** Sem billing, serviços pagos, trials ou APIs pagas. Sem envio automático de e-mail/WhatsApp: o convite gera **rascunho de e-mail manual** (`mailto:`/copiar) com link.
- **RLS obrigatória e isolamento entre equipes.** Toda tabela nova tem `alter table ... enable row level security` + `revoke ... from anon` e policies `to authenticated`. Nenhuma query autenticada pode retornar linha de outra equipe.
- **Não migrar para Next.js/NestJS nem substituir o Supabase.**
- **UI em pt-BR**, identidade visual existente (primária verde + Montserrat/Roboto; acentos azul/lima/rosa).
- **Sem dados fictícios e sem promessas falsas.** Não inventar nomes de equipe, membros ou e-mails; não afirmar que algo foi testado se não foi executado; não declarar concluído com falhas críticas abertas.
- **Integridade financeira:** valores monetários permanecem `numeric(14,2)`; nada de valores estimados como receita.
- **Operações destrutivas** (drop de policy/column/constraint, `set not null`, backfill) só em transação com backup lógico prévio e confirmação explícita do usuário.
- **Commits:** trabalhar direto em `main` (sem worktree/branch). **Nenhum publish ou deploy** — a publicação
  no Vercel é manual e é do usuário. Em 2026-11-30 o usuário deu autorização contínua de
  **commit + `git push origin main` a cada task validada** ("vai fazendo commit e push"), o que **substitui**
  os títulos de passo ainda não executados que dizem "Commit local de checkpoint (somente após autorização
  explícita do usuário; nunca push)" — ler o título como "commit e push". Os Tasks 1–6 já rodaram sob a
  redação antiga; não reescrever o que eles fizeram.
- **Nunca** `git push --force`, nunca pular hooks, e antes de qualquer `git checkout`/`reset`/`stash` neste
  workspace (que é compartilhado) conferir `git status`. Sem git identity no ambiente de subagente, usar
  `git -c user.name=carboniber-bit -c user.email=carboniber@gmail.com commit`.
- **Numeração de migrations:** WP4 = `0011_etapa3_teams.sql`. Settings/backup viram `0012`, segurança/auditoria vira `0013`/`0014` (Task 2 trata dos documentos).
- **Testes:** TDD (RED → GREEN) em todo código de produção; gate de cada task = `npm test`, `npm run build`, `npm run lint` verdes. Cada gate redireciona para um log em `.superpowers/sdd/2026-11-30-etapa3-equipe-colaboracao/`, imprime `echo "<nome> exit=$?"` e só então é filtrado com `grep -a` — nunca `| tail` (o exit sairia do `tail`) e nunca encadear gate com `git commit`.
- **Divisão de gate (convenção que substitui o texto dos passos já medidos):** a task roda **gate focado**
  (`npx vitest run <arquivos tocados>` + `npx tsc -b` + `npx oxlint` nos arquivos-alvo); a suíte inteira, o
  `npm run build` e o lint de repo pertencem ao **controlador**, um comando por vez. As linhas
  `Run: npm test && npm run build && npm run lint` que ficaram em passos das Tasks 3–16 são histórico: `&&`
  esconde o exit do comando que falhou e há registro de duas suítes do Vitest simultâneas deadlockando
  nesta máquina (suíte verde, exit 1) — por isso o controlador também nunca despacha duas suítes completas
  concorrentes. Medido nesta execução: `oxlint src supabase/tests` = 28 warnings / 0 errors é a baseline, e
  `npm test` = 89 arquivos / 1485 testes.

---

## Pré-condição de execução (bloqueio real)

O WP3 (Relatórios) ainda está **sem commit** no workspace. O WP4 edita arquivos que o WP3 deixou modificados/não rastreados:

- `src/lib/csv.ts`, `src/lib/csv.test.ts`
- `src/lib/reports.ts`, `src/services/reportService.ts`, `src/types/report.ts`
- `src/routes/AppRoutes.tsx`, `src/pages/DashboardPage.tsx`
- `supabase/migrations/0010_etapa3_reports.sql`, `supabase/tests/etapa3_reports.sql`

- [ ] Antes da **Task 1**, confirmar com o usuário o commit do WP3 (`git status --short` limpo ou apenas docs pendentes) e que o `0010` já foi aplicado no remoto (`select count(*) from pg_proc where proname like 'get_report_%'`). Sem isso, o diff do WP4 fica inseparável do WP3 e o gate de revisão perde valor.

---

## Amendment de escopo declarado (não implementado neste plano)

A spec lista "filtro opcional por responsável/autor nas visões de relatório". **Filtro de autor nos relatórios agregados fica fora deste WP**, com motivo verificado:

- As 6 RPCs de `0010_etapa3_reports.sql` agregam na server-side sem parâmetro de autor, e o `report_*` `security_invoker` não lê GUC de sessão.
- Adicionar `p_author uuid` obrigaria **recriar 8 functions (~1.450 linhas de corpo: `0010:393-1836`)** — `create or replace` não muda lista de argumentos. Isso incharia o WP4 e colocaria em risco um pacote já aprovado.

Entregues aqui, que cobrem a intenção no plano gratuito:

1. Rótulo **"Cadastrado por"** (autor) e **"Última alteração por"** nas listas e fichas de Leads
   (Task 12), Clientes (Task 13) e Projetos/Despesas (Task 14).
2. Filtro por autor na lista de Leads (Task 12 — `.eq('owner_id', …)` no frontend — RLS-safe). Nas demais
   listas o autor é exibido sem filtro próprio: os módulos ainda não têm barra de filtros por autor e
   adicionar quatro seria escopo sem pedido.
3. Coluna `criado_por` no CSV de exportação de leads (Task 15).

- [ ] Comunicar essa decisão ao usuário no relatório final da Task 16, para re-planejamento no WP de Configurações/Relatórios.

---

## Regra central: `team_id` é a fronteira e as FKs compostas mudam para `team_id`

O esquema atual amarra cada linha filha ao pai pelo par `(owner_id, …)`. Inventário das **19 FKs
compostas** keyed por `owner_id` (obtido por `grep -A2 "foreign key (owner_id" supabase/migrations/*.sql`):

| # | Constraint | Origem | Alvo |
| --- | --- | --- | --- |
| 1 | `lead_client_links_lead_owner_fk` | `0006:97` | `leads (owner_id, id)` cascade |
| 2 | `lead_client_links_client_owner_fk` | `0006:99` | `clients (owner_id, id)` restrict |
| 3 | `contracts_client_owner_fk` | `0006:130` | `clients (owner_id, id)` restrict |
| 4 | `contracts_source_link_owner_fk` | `0006:132` | `lead_client_links (owner_id, id)` restrict |
| 5 | `projects_contract_owner_fk` | `0006:171` | `contracts (owner_id, client_id, id)` restrict |
| 6 | `projects_source_link_owner_fk` | `0006:173` | `lead_client_links (owner_id, id)` restrict |
| 7 | `client_activities_client_owner_fk` | `0006:196` | `clients (owner_id, id)` cascade |
| 8 | `client_activities_project_owner_fk` | `0006:198` | `projects (owner_id, client_id, id)` restrict |
| 9 | `client_activities_contract_owner_fk` | `0006:200` | `contracts (owner_id, client_id, id)` restrict |
| 10 | `project_tasks_project_owner_fk` | `0008:22` | `projects (owner_id, id)` cascade |
| 11 | `project_revisions_project_owner_fk` | `0008:45` | `projects (owner_id, id)` cascade |
| 12 | `contract_installments_contract_owner_fk` | `0009:33` | `contracts (owner_id, id)` cascade |
| 13 | `financial_payments_contract_owner_fk` | `0009:54` | `contracts (owner_id, id)` restrict |
| 14 | `financial_payments_related_owner_fk` | `0009:56` | `financial_payments (owner_id, contract_id, id)` restrict |
| 15 | `financial_payment_allocations_payment_owner_fk` | `0009:84` | `financial_payments (owner_id, contract_id, id)` restrict |
| 16 | `financial_payment_allocations_installment_owner_fk` | `0009:86` | `contract_installments (owner_id, contract_id, id)` restrict |
| 17 | `financial_expenses_category_owner_fk` | `0009:112` | `expense_categories (owner_id, id)` restrict |
| 18 | `financial_expenses_project_owner_fk` | `0009:114` | `projects (owner_id, id)` restrict |
| 19 | `financial_expenses_contract_owner_fk` | `0009:116` | `contracts (owner_id, id)` restrict |

A planilha acima **não é o inventário completo da regra**: ela só enumera FKs já compostas.
Existem exatamente **3 FKs simples entre tabelas de negócio** no esquema, que nunca tiveram par
`(owner_id, …)` e cuja fronteira de tenant era garantida **só por policy**
(`with check (... and public.owns_lead(lead_id))` em `0002:127-134`, `209-216`, `237-244`):

| # | Constraint (nome automático) | Origem | Alvo pós-re-key |
| --- | --- | --- | --- |
| 20 | `lead_activities_lead_id_fkey` | `0002:106` | `lead_activities_lead_team_fk` → `leads (team_id, id)` cascade |
| 21 | `lead_followups_lead_id_fkey` | `0002:190` | `lead_followups_lead_team_fk` → `leads (team_id, id)` cascade |
| 22 | `lead_digital_checks_lead_id_fkey` | `0002:224` | `lead_digital_checks_lead_team_fk` → `leads (team_id, id)` cascade |

Exaustividade verificada por `grep -n "references" supabase/migrations/000[1-9]*.sql 0010*.sql`
filtrando `auth.users` e `owner_id`: sobem exatamente `0002:106`, `0002:190`, `0002:224` — nenhuma
outra FK simples entre tabelas de negócio existe em `0001`–`0010`, e nenhuma das três foi
renomeada ou derrubada depois.

**A regra cobre, portanto, 22 FKs** — as 19 compostas `(owner_id, …)` mais as 3 simples de filho de
lead cujo tenant era garantido por `owns_lead`. A formulação correta não é "toda FK composta ganha
`team_id`", e sim: **nenhuma FK entre duas das 16 tabelas de negócio pode continuar dependendo de
policy para impor a equipe**. É isso que a Seção 6.5.4 faz e que a auditoria 6.5.6 da migration
assevera no instante da aplicação (`array_length(conkey, 1) = 1` sobre as 16 tabelas com pai nas 16);
o harness prova o comportamento com o caso `t13` (ataque e repoint barrados com 23503; o controle
positivo não tem asserção de propósito — o sinal dele é qualquer erro não tratado abortar o bloco antes
do `reset role`). Sem o re-key, a Seção 7 troca a única barreira dessas três tabelas por
`is_team_member(team_id)` da própria linha — que é sempre a equipe do chamador — e abre
`lead_digital_checks` para filho cross-team, travando o membro legítimo da outra equipe no
`unique (lead_id, item)` de `0002:230` com 23505.

**Por que a "regra de linhagem" da spec é impossível.** `public.financial_expenses` referencia
**três** pais ao mesmo tempo (`expense_categories`, `projects`, `contracts`) por `(owner_id, …)`.
Se o irmão cria uma categoria (dono = ele) e lança um gasto no meu contrato (dono = eu), não existe
valor de `owner_id` que satisfaça as três FKs simultaneamente. Qualquer regra do tipo "o filho
herda o dono do pai" se rompe no instante em que a equipe tem dois autores. A correção adotada, e
que este plano implementa, é **mover a integridade referencial composta para `team_id`**.

| Campo | Regra | Motivo |
| --- | --- | --- |
| `team_id` | Fronteira de acesso **e** chave das FKs compostas. Default `public.current_user_team_id()`; em RPC definer, `v_team := public.current_user_team_id()`. Imutável. | Único critério das policies e da integridade entre membros. |
| `owner_id` | Continua o autor da linha (`default auth.uid()`), sem reescrita de dados. | Preserva histórico, índices `(owner_id,…)` e a semântica das telas existentes. |
| `updated_by` | Autor da última alteração, carimbado por trigger. | Responde "quem mexeu por último". |
| `created_by` | **Não criado** — seria cópia exata de `owner_id`. `client_activities.created_by` e `financial_payments.created_by` já existem e permanecem. | Evita coluna morta. |

Consequências operacionais (todas verificáveis):

1. Em cada RPC, `v_owner uuid := auth.uid()` **permanece** para os `insert`s; o que muda são os
   91 predicados `owner_id = v_owner` → `team_id = v_team` das 26 funções vivas, o guard de equipe
   ativa e a chave do advisory lock (`v_owner` → `v_team`, 21 ocorrências), para não serializar a
   equipe inteira por autor. (103/24 são a contagem dos arquivos inteiros, que inclui as duas
   redefinições mortas de `update_client` — ver o inventário da Task 5.)
2. A UI mostra **`owner_id`** como "Cadastrado por" e **`updated_by`** como "Última alteração por",
   ambos resolvidos pelo mapa de membros (`teamMemberName`). O rótulo "Responsável" já existe e aponta
   para `responsible_name` (a pessoa de contato no estabelecimento), por isso a autoria usa outro nome.
3. `team_id` tem FK `references public.teams (id) on delete restrict`: uma equipe com dados não é
   apagável, o que elimina o risco de exclusão em cascata pelo founder.
4. Consequência documental do item 3 + do `on delete cascade` de `owner_id`: **não existe rotina de
   exclusão de conta de membro no MVP**. Remover alguém do time é item do WP de Segurança, nunca
   feito pelo painel.

---

## Estrutura de arquivos

| Arquivo | Ação | Responsabilidade |
| --- | --- | --- |
| `supabase/migrations/0011_etapa3_teams.sql` | Criar | Núcleo de equipe, `team_id`/autoria nas 16 tabelas, policies, RPCs de equipe/convite, reescrita das RPCs de negócio, normalização e bloqueio de duplicidade. |
| `supabase/tests/etapa3_teams.sql` | Criar | Harness SQL de RLS multiusuário (2 membros + 1 forasteiro + 1 dono de outra equipe). |
| `src/types/team.ts` | Criar | Tipos `Team`, `TeamMember`, `TeamInvite`, `TeamSnapshot`, `CreatedTeamInvite`, `InvitePreview`, `LeadConflict` e constantes. |
| `src/lib/teams.ts` | Criar | Helpers puros: URL do convite, rótulos, expiração, mapeamento autor→nome, rascunho de e-mail. |
| `src/lib/teams.test.ts` | Criar | Testes unitários dos helpers. |
| `src/lib/duplicate-checks.ts` | Criar | Tradução do erro estruturado do trigger em mensagem pt-BR + classificação. |
| `src/lib/duplicate-checks.test.ts` | Criar | Testes unitários do parser/mensagens. |
| `src/services/teamService.ts` | Criar | Chamadas RPC de equipe/convites + `findLeadConflict`. |
| `src/services/teamService.test.ts` | Criar | Testes com `vi.hoisted` de `requireSupabase`/`rpc`. |
| `src/components/teams/TeamProvider.tsx` | Criar | Carrega snapshot por sessão, expõe o `TeamContextValue` (`snapshot`, `team`, `members`, `invites`, `loading`, `error`, `refresh`). |
| `src/components/teams/teamContext.ts` | Criar | Contexto React (mesmo padrão de `components/auth/authContext.ts`). |
| `src/hooks/useTeamContext.ts` | Criar | Hook que lança fora do provider (padrão `useAuth.ts`). |
| `src/components/teams/TeamNotice.tsx` | Criar | Banner global quando a conta autenticada ainda não tem equipe. |
| `src/pages/TeamPage.tsx` | Criar | Rota `/equipe`: estado da equipe, membros, convites, criação de equipe. |
| `src/pages/TeamInvitationPage.tsx` | Criar | Rota pública `/convite/:token`: preview + aceite. |
| `src/pages/SignupPage.tsx` | Criar | Rota `/criar-conta` (hoje não existe cadastro) com `?email=&invite=`. |
| `src/services/authService.ts` | Modificar | `signUp(email, password, fullName)` e tradução dos erros de e-mail/senha já usados pelo convite. |
| `src/pages/LoginPage.tsx` | Modificar | Suporte a `?next=` validado para voltar ao convite após entrar. |
| `src/routes/AppRoutes.tsx` | Modificar | Rotas `/equipe`, `/convite/:token`, `/criar-conta`. |
| `src/main.tsx` | Modificar | `TeamProvider` entre `AuthProvider` e `ToastProvider`. |
| `src/layouts/AppLayout.tsx` | Modificar | Item de navegação **Equipe** + `TeamNotice` abaixo do header. |
| `src/types/lead.ts` | Modificar | `team_id`/`updated_by` **opcionais** em `Lead` e `ownerId` em `LeadFilters`; `owner_id` passa a ser exibido como "Cadastrado por". |
| `src/services/leadService.ts` | Modificar | Tradução do erro de duplicidade (`throwLeadError`) e filtro `ownerId` em `listLeads`. |
| `src/components/leads/*` | Modificar | Aviso de duplicidade de equipe no formulário e select "Cadastrado por" na barra de filtros. |
| `src/pages/LeadDetailPage.tsx` | Modificar | Linhas "Cadastrado por" / "Última alteração por" na ficha (Task 12). |
| `src/types/client.ts`, `src/types/project.ts`, `src/types/finance.ts` | Modificar | `team_id`/`updated_by` **opcionais** nos tipos de leitura (Tasks 13-14). |
| `src/pages/ClientsPage.tsx`, `src/pages/ClientDetailPage.tsx` | Modificar | Autor no card da lista e na ficha de clientes (Task 13). |
| `src/pages/ProjectsPage.tsx`, `src/pages/ProjectDetailPage.tsx` | Modificar | Coluna "Cadastrado por" na Lista e par de linhas na ficha (Task 14). Vista em cards/Kanban fica sem autor — decisão registrada na Task 14. |
| `src/pages/FinancePage.tsx`, `src/components/clients/ClientFinancePanel.tsx`, `src/components/finance/ExpensePanel.tsx` | Modificar | "· por <autor>" em cada despesa (Task 14). |
| `src/pages/DashboardPage.tsx` | **Sem alteração** | Coberto pela migration: o dashboard lê pelas mesmas tabelas sob RLS e, com `0011`, passa a agregar a equipe inteira sozinho. Nenhum widget novo de "atividade do time" entra neste WP (a spec cita a intenção, mas sem pedido concreto). |
| `src/lib/reports.ts`, `src/services/reportService.ts` | **Sem alteração** | Filtro de autor nos relatórios agregados fica fora do WP — ver *Amendment de escopo declarado*. |
| `src/test/teamFixtures.ts` | Criar | Fixture compartilhado de `TeamContextValue` para os testes de UI das Tasks 12-14. |
| `src/lib/csv.ts` | Modificar | Coluna final `criado_por` (export) mantendo import tolerante. |
| `src/pages/SettingsPage.tsx` | Modificar | Card-resumo de equipe com link para `/equipe`. |
| `README.md` | Modificar | Nova seção **Equipe e colaboração** + ajustes em `### Segurança`, `## Estrutura do projeto` e `## Roadmap por etapas`. Verificado: o repositório **não** tem `docs/supabase-schema.md` nem `docs/TEST-PLAN.md` (em `docs/` só existem `superpowers/plans` e `superpowers/specs`); o documento de schema continua sendo a própria migration comentada, e o plano de teste manual vive no README. |
| `docs/superpowers/plans/2026-11-26-etapa3-configuracoes-backup.md` | Modificar | Renumerar `0011/0012/0013` → `0012/0013/0014`. |
| `docs/superpowers/plans/2026-11-26-etapa3-seguranca-finalizacao.md` | Modificar | Renumerar + nota de impacto do WP4. |
| `docs/superpowers/specs/2026-11-26-etapa3-finalizacao-design.md` | Modificar | Nota de impacto do WP4. |

---

### Task 1: Fundação de contratos de equipe (tipos + helpers puros)

**Files:**
- Create: `src/types/team.ts`
- Create: `src/lib/teams.ts`
- Test: `src/lib/teams.test.ts`

**Interfaces:**
- Consumes: nada (folha).
- Produces: `Team`, `TeamMember`, `TeamInvite`, `TeamInviteStatus`, `TeamSnapshot`, `CreatedTeamInvite`, `InvitePreview`, `LeadConflict`, `TeamRole`, `TEAM_INVITE_STATUS_LABELS`, `TEAM_INVITE_TTL_DAYS`, `UNKNOWN_AUTHOR_LABEL`, `teamInviteUrl`, `isTeamSnapshotReady`, `teamMemberName`, `isInviteExpired`, `inviteDisplayStatus`, `buildInviteEmailDraft`, `formatInviteExpiry`. As Tasks 7, 8, 9, 10, 11 consomem estes nomes exatos.

- [ ] **Step 1: Escrever o teste que falha**

Criar `src/lib/teams.test.ts`:

```ts
import { describe, expect, it } from 'vitest'
import {
  buildInviteEmailDraft,
  isInviteExpired,
  isTeamSnapshotReady,
  teamInviteUrl,
  teamMemberName,
  UNKNOWN_AUTHOR_LABEL,
} from './teams'
import type { TeamMember, TeamSnapshot } from '../types/team'

const member: TeamMember = {
  user_id: '11111111-1111-4111-8111-111111111111',
  email: 'eu@ber.dev',
  full_name: 'Bernardo',
  role: 'admin',
  joined_at: '2026-11-30T12:00:00Z',
}

const snapshot: TeamSnapshot = {
  team: {
    id: 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
    name: 'Ber Studio',
    founder_user_id: member.user_id,
    created_at: '2026-11-30T12:00:00Z',
    updated_at: '2026-11-30T12:00:00Z',
  },
  members: [member],
  invites: [],
  generated_at: '2026-11-30T12:00:00Z',
}

describe('teams helpers', () => {
  it('monta a URL do convite a partir da origem e do token', () => {
    expect(teamInviteUrl('https://ber-crm.vercel.app/', 'ab12')).toBe(
      'https://ber-crm.vercel.app/convite/ab12',
    )
    expect(teamInviteUrl('https://ber-crm.vercel.app/', 'a+b/c')).toBe(
      'https://ber-crm.vercel.app/convite/a%2Bb%2Fc',
    )
  })

  it('considera o snapshot pronto apenas com equipe carregada', () => {
    expect(isTeamSnapshotReady(snapshot)).toBe(true)
    expect(isTeamSnapshotReady(null)).toBe(false)
    expect(isTeamSnapshotReady({ ...snapshot, team: null })).toBe(false)
  })

  it('resolve o nome do responsável e usa rótulo honesto para autor desconhecido', () => {
    expect(teamMemberName([member], member.user_id)).toBe('Bernardo')
    expect(teamMemberName([member], null)).toBe(UNKNOWN_AUTHOR_LABEL)
    expect(teamMemberName([member], '99999999-9999-4999-8999-999999999999')).toBe(
      UNKNOWN_AUTHOR_LABEL,
    )
  })

  it('trata convite expirado pela data, não pelo status', () => {
    const invite = {
      id: 'i1',
      email: 'irmao@ber.dev',
      role: 'admin' as const,
      status: 'pending' as const,
      created_at: '2026-11-20T12:00:00Z',
      accepted_at: null,
      invited_by_name: 'Bernardo',
      expires_at: '2026-11-27T12:00:00Z',
    }
    expect(isInviteExpired(invite, '2026-11-30T00:00:00Z')).toBe(true)
    expect(isInviteExpired(invite, '2026-11-27T12:00:00Z')).toBe(true)
    expect(isInviteExpired({ ...invite, expires_at: '2026-12-05T12:00:00Z' }, '2026-11-30T00:00:00Z')).toBe(false)
  })

  it('gera rascunho de convite com link e sem prometer envio automático', () => {
    const draft = buildInviteEmailDraft({
      teamName: 'Ber Studio',
      inviterName: 'Bernardo',
      inviteeEmail: 'irmao@ber.dev',
      url: 'https://ber-crm.vercel.app/convite/ab12',
    })
    expect(draft.subject).toContain('Ber Studio')
    expect(draft.body).toContain('https://ber-crm.vercel.app/convite/ab12')
    expect(draft.body).toContain('irmao@ber.dev')
    expect(draft.body).toContain('expira em 7 dias')
    expect(draft.body).toContain('o sistema não envia e-mails')
    expect(draft.body).not.toMatch(/envio\s+autom|automaticamente/i)
  })

  it('usa rótulo honesto quando quem administra a equipe não tem nome', () => {
    const draft = buildInviteEmailDraft({
      teamName: 'Ber Studio',
      inviterName: null,
      inviteeEmail: 'amigo@ber.dev',
      url: 'https://ber-crm.vercel.app/convite/ab12',
    })
    expect(draft.body).toContain('Um administrador convidou amigo@ber.dev')
    expect(UNKNOWN_AUTHOR_LABEL).toBe('Autor anterior')
  })
})
```

- [ ] **Step 2: Rodar o teste e confirmar a falha correta**

Run: `npm test src/lib/teams.test.ts`
Expected: FAIL — `Failed to resolve import "./teams"` em Vitest antigo; no Vitest 5.1.1 deste repo a
mensagem real é `Cannot find module './teams' imported from <abs path>` com **zero testes coletados**
(`no tests`). O que importa é a falha ser de módulo ausente, não de asserção — não ajuste o teste para
"consertar" a mensagem.

- [ ] **Step 3: Criar os tipos**

Criar `src/types/team.ts`:

```ts
export type TeamRole = 'admin'

export type TeamInviteStatus = 'pending' | 'accepted' | 'revoked' | 'expired'

export interface Team {
  id: string
  name: string
  founder_user_id: string
  created_at: string
  updated_at: string
}

export interface TeamMember {
  user_id: string
  email: string | null
  full_name: string | null
  role: TeamRole
  joined_at: string
}

export interface TeamInvite {
  id: string
  email: string
  role: TeamRole
  status: TeamInviteStatus
  created_at: string
  accepted_at: string | null
  invited_by_name: string | null
  expires_at: string
}

export interface TeamSnapshot {
  team: Team | null
  members: TeamMember[]
  invites: TeamInvite[]
  generated_at: string
}

export interface CreatedTeamInvite {
  invite_id: string
  token: string
  email: string
  expires_at: string
}

export interface InvitePreview {
  team_name: string
  invited_by_name: string | null
  email: string
  status: TeamInviteStatus
  expires_at: string
  is_mine: boolean
}

export interface LeadConflict {
  field: 'phone' | 'email' | 'instagram'
  lead_id: string
  lead_name: string
  status: string
  owner_id: string | null
  owner_name: string | null
}

export const TEAM_INVITE_STATUS_LABELS: Record<TeamInviteStatus, string> = {
  pending: 'Pendente',
  accepted: 'Aceito',
  revoked: 'Revogado',
  expired: 'Expirado',
}

export const TEAM_INVITE_TTL_DAYS = 7
```

- [ ] **Step 4: Implementar os helpers**

Criar `src/lib/teams.ts`:

```ts
import {
  TEAM_INVITE_TTL_DAYS,
  type InvitePreview,
  type TeamInvite,
  type TeamMember,
  type TeamSnapshot,
} from '../types/team'

export const UNKNOWN_AUTHOR_LABEL = 'Autor anterior'

export function teamInviteUrl(baseUrl: string, token: string): string {
  return `${baseUrl.replace(/\/+$/, '')}/convite/${encodeURIComponent(token)}`
}

export function isTeamSnapshotReady(snapshot: TeamSnapshot | null): boolean {
  return Boolean(snapshot?.team)
}

export function teamMemberName(members: TeamMember[], userId: string | null | undefined): string {
  if (!userId) return UNKNOWN_AUTHOR_LABEL
  const match = members.find((member) => member.user_id === userId)
  return match?.full_name ?? match?.email ?? UNKNOWN_AUTHOR_LABEL
}

export function isInviteExpired(invite: Pick<TeamInvite, 'expires_at'>, nowIso: string): boolean {
  return new Date(invite.expires_at).getTime() <= new Date(nowIso).getTime()
}

export function inviteDisplayStatus(
  invite: Pick<TeamInvite, 'status' | 'expires_at'>,
  nowIso: string,
): InvitePreview['status'] {
  if (invite.status === 'pending' && isInviteExpired(invite, nowIso)) return 'expired'
  return invite.status
}

export function formatInviteExpiry(iso: string): string {
  return new Intl.DateTimeFormat('pt-BR', { dateStyle: 'short', timeStyle: 'short' }).format(
    new Date(iso),
  )
}

export function buildInviteEmailDraft(input: {
  teamName: string
  inviterName: string | null
  inviteeEmail: string
  url: string
}): { subject: string; body: string } {
  const who = input.inviterName?.trim() || 'Um administrador'
  return {
    subject: `Convite para a equipe ${input.teamName} no Ber CRM`,
    body: [
      `Olá!`,
      ``,
      `${who} convidou ${input.inviteeEmail} para participar da equipe "${input.teamName}" no Ber CRM.`,
      `Abra o link abaixo, crie sua conta (ou entre) e aceite o convite:`,
      ``,
      input.url,
      ``,
      `O convite expira em ${TEAM_INVITE_TTL_DAYS} dias e só pode ser usado uma vez.`,
      `O convite é enviado manualmente por quem administra a equipe — o sistema não envia e-mails.`,
    ].join('\n'),
  }
}
```

- [ ] **Step 5: Rodar o teste e o gate da task**

Run: `npm test src/lib/teams.test.ts` → Expected: PASS (5 testes).
Run: `npm test` → Expected: suíte completa verde (inclusive WP3).
Run: `npm run build && npm run lint` → Expected: exit 0, zero erros.

- [ ] **Step 6: Commit local de checkpoint (somente após autorização explícita do usuário; nunca push)**

```bash
git add src/types/team.ts src/lib/teams.ts src/lib/teams.test.ts
git commit -m "feat: adicionar tipos e helpers de equipe"
```

---

### Task 2: Re-numeração das migrations nos planos e specs posteriores

**Files:**
- Modify: `docs/superpowers/plans/2026-11-26-etapa3-configuracoes-backup.md`
- Modify: `docs/superpowers/plans/2026-11-26-etapa3-seguranca-finalizacao.md`
- Modify: `docs/superpowers/specs/2026-11-26-etapa3-finalizacao-design.md`

**Interfaces:**
- Consumes: numeração decidida na spec (`0011` = equipe, `0012` = settings/backup, `0013` = auditoria, `0014` = hardening final).
- Produces: nenhum contrato de código; desbloqueia a Task 3 ao reservar `0011_etapa3_teams.sql` sem colisão documental.

- [ ] **Step 1: Medir a superfície antes de editar**

```bash
grep -rno "001[123][^\` )]*" docs/superpowers/plans docs/superpowers/specs | sort | uniq -c | sort -rn | head -30
```
Expected: as três listas de `0011`, `0012`, `0013` aparecem apenas nos dois planos + spec de finalização. Se aparecer em outro lugar, incluir o arquivo na renumeração e anotar no relatório.

- [ ] **Step 2: Aplicar a renumeração (incrementar em 1, do maior para o menor)**

```bash
cd docs/superpowers
sed -i 's/0013_etapa3/0014_etapa3/g; s/0012_etapa3/0013_etapa3/g; s/0011_etapa3/0012_etapa3/g' \
  plans/2026-11-26-etapa3-configuracoes-backup.md \
  plans/2026-11-26-etapa3-seguranca-finalizacao.md \
  specs/2026-11-26-etapa3-finalizacao-design.md
cd ../..
```
Ordem obrigatória (0013→0014 antes de 0012→0013 antes de 0011→0012) para não colapsar numerações.

O `sed` acima só pega referências com sufixo `_etapa3`. A maioria das menções reais nos documentos antigos é
**nua** ("a migration `0013`", "ordem `0012` → `0013` → `0014`", listas de dependência), então depois do `sed`
é obrigatório caçar as menções nuas uma a uma e ajustá-las com critério — inclusive as listas de "ordem
canônica de aplicação", que precisam passar a citar `0011_etapa3_teams.sql` para não ficarem não contíguas.
Também existem **iscas numéricas** que não são migrations (datas, contagens, `0010` de Relatórios): confirme
cada `001[123]` restante no diff antes de aceitar.

- [ ] **Step 3: Verificar a ausência de resíduos**

```bash
grep -rn "0011_etapa3_settings\|0011_etapa3_backup\|0012_etapa3_security\|0013_etapa3_security" \
  docs/superpowers/plans/2026-11-26-etapa3-configuracoes-backup.md \
  docs/superpowers/plans/2026-11-26-etapa3-seguranca-finalizacao.md \
  docs/superpowers/specs/2026-11-26-etapa3-finalizacao-design.md | wc -l
```
Expected: `0`. Varra **somente** os três arquivos renumerados: este plano cita o próprio padrão de busca, então
um `grep -r ... docs` devolve sempre `1` e não é um gate utilizável.

- [ ] **Step 4: Registrar o impacto do WP4 nos dois planos**

Acrescentar no fim do bloco de preâmbulo de cada plano (depois da linha `**Spec:**`; se a linha `**Spec:**`
for um bloco multilinha, vai depois do bloco inteiro):

```markdown
> **Impacto do WP4 (Equipe):** a partir de `0011_etapa3_teams.sql` o isolamento passou de `owner_id = auth.uid()` para `team_id` validado por `public.team_members`, e as FKs compostas `(owner_id, …)` das 16 tabelas de negócio passaram a ser `(team_id, …)`. `owner_id` continua o autor da linha. Toda policy, RPC e backup criado por este plano deve escopar por `team_id` (+ `updated_by`) e nunca assumir que `owner_id` é o usuário logado. `user_settings` permanece escopado por `owner_id` (preferência pessoal).
```

Depois do bloco acima, acrescentar em cada um dos dois planos uma linha **Rótulos de pacote neste plano**
desfazendo a colisão de nomes criada pela inserção da Equipe: nesses dois documentos `WP4` ainda significa
Configurações/Backup, `WP5` = Segurança e `WP6` = Jornada, enquanto a sequência canônica atual é
Relatórios (WP3) → Equipe (WP4) → Configurações/Backup (WP5) → Segurança (WP6) → Jornada (WP7). A legenda
encerra a ambiguidade dizendo que **os números de migration são a referência canônica**; a seção 13 da spec
`2026-11-26-etapa3-finalizacao-design.md` recebe a sequência completa. Renomear todos os rótulos `WP*` dos
planos antigos está deliberadamente fora de escopo (são dezenas de referências cruzadas com risco de mudar
sentido; a legenda e as migrations bastam).

- [ ] **Step 5: Verificar que nada além de docs mudou**

Run: `git status --short`
Expected: somente os 3 arquivos `docs/superpowers/**`.
Run: `npm test` → Expected: verde (invariante de regressão documental).

- [ ] **Step 6: Commit local de checkpoint (após autorização)**

```bash
git add docs/superpowers
git commit -m "docs: renumerar migrations para abrir espaco do pacote de equipe"
```

---

### Task 3: Migration 0011 — núcleo de equipe (tabelas, helpers, policies, RPCs de equipe e convites)

**Files:**
- Create: `supabase/migrations/0011_etapa3_teams.sql` (Seções 1 a 4)
- Test: `supabase/tests/etapa3_teams.sql` (casos 1 a 6c)

**Interfaces:**
- Consumes: `public.set_updated_at()` (`0001:52`), `public.profiles` (`0001`), `auth.users.email`, `gen_random_uuid()` (já usado em `0002`), `sha256(bytea)` nativo do PostgreSQL ≥ 11.
- Produces: tabelas `public.teams`, `public.team_members` (coluna interna `invited_by`), `public.team_invites` (coluna interna `accepted_user_id`); funções `public.current_user_team_id() returns uuid`, `public.is_team_member(uuid) returns boolean`; RPCs `create_own_team(text) returns uuid`, `rename_team(text) returns void`, `list_team_snapshot() returns jsonb`, `create_team_invite(text) returns jsonb`, `revoke_team_invite(uuid) returns void`, `preview_team_invite(text) returns jsonb`, `accept_team_invite(text) returns uuid`. Tasks 4, 5, 6, 7 consomem. As colunas internas `invited_by` / `accepted_user_id` são procedência e **não** entram no JSON serializado dos RPCs.

- [ ] **Step 1: Pré-voo de ambiente (sem Docker, sem escrever nada)**

```bash
ls supabase/migrations/
```
Expected: `0001`…`0010` presentes, **sem** `0011`.
Confirmar no SQL Editor do projeto `nuzjlizqdldhygsliwwc` (com autorização do usuário):

```sql
select pg_catalog.version();
select pg_catalog.proname
from pg_catalog.pg_proc p
join pg_catalog.pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'pg_catalog' and p.proname in ('sha256', 'gen_random_uuid');
```
Expected: versão ≥ 13 e as duas funções listadas. Se `sha256` faltar, **parar** e reportar — não introduzir pgcrypto sem autorização.

- [ ] **Step 2: Escrever o teste SQL (RED)**

Criar `supabase/tests/etapa3_teams.sql` seguindo exatamente o harness de `supabase/tests/etapa3_reports.sql` (`begin;` + savepoints + donos sintéticos em `auth.users` + `set local role authenticated` + `set_config('request.jwt.claim.sub', …)` + `reset role; rollback;`):

```sql
-- Testes do WP4 Equipe. Executar no SQL Editor do projeto alvo.
-- Encerra com rollback: nada persiste.
--
-- ===========================================================================
-- O QUE E ESPERADO PASSAR AGORA (so as Secoes 1 a 4 de 0011 existem) versus
-- DEPOIS da Secao 7 (policies por team_id, anexadas nas Tasks 4 a 6).
--
-- Enquanto o isolamento de leads/clientes/financeiro for por owner_id
-- (0002_etapa2.sql:72-77), o resultado desta bateria NAO diz nada sobre
-- isolamento de equipe. Caso a caso:
--
--   t1   GREEN hoje  - conta sem equipe: current_user_team_id() null e zero leads.
--   t2   GREEN hoje  - create_own_team e a unicidade "uma pessoa, uma equipe" sao
--                      garantias da Secao 4 + indice da Secao 2.
--   t3   RED  hoje   - unicos pontos que dependem de team_id: "membro 2 enxerga o
--                      lead do membro 1" e a leitura de team_invites pelo membro 2.
--                      Este caso SO fica verde quando as policies por team_id da
--                      Secao 7 existirem. Falhar hoje e o comportamento esperado.
--   t4   GREEN hoje  - exercita create_own_team + list_team_snapshot (RPCs definer
--                      da Secao 4), nenhuma dependencia de policy de negocio.
--   t4b  VERDE VACUO hoje - a assercao "equipe B nao ve leads da equipe A" passa
--                      porque o lead e do membro 1 (owner_id), NAO porque exista
--                      isolamento por equipe. So passa a significar o que o nome
--                      diz depois da Secao 7. Manter como anti-regressao.
--   t5   GREEN hoje  - expiracao (comparacao <=) e conferencia de e-mail vivem no
--                      corpo de accept_team_invite (Secao 4).
--   t6   GREEN hoje  - revogacao tambem e so a Secao 4.
--   t6b  GREEN hoje  - aceite duplicado idem.
--   t6c  GREEN hoje  - preview_team_invite e as grants anon/authenticated sao da
--                      Secao 4; a funcao e definer e nao depende de policy de negocio.
--
-- Regra de leitura: "todos os casos passaram" so prova isolamento de equipe quando
-- t3 estiver verde. Ate a Secao 7 aterrissar, t3 deve falhar e t4b deve ser tratado
-- como vacuo - nao como evidencia de que a equipe B ficou de fora.
-- ===========================================================================
begin;

-- ---------------------------------------------------------------------------
-- Fixture: 2 membros da equipe A, 1 forasteiro e 1 dono da equipe B
-- ---------------------------------------------------------------------------
insert into auth.users (id, email, instance_id, aud, role)
values
  ('a0000000-0000-4000-8000-000000000001', 'membro1@test.ber', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated'),
  ('a0000000-0000-4000-8000-000000000002', 'membro2@test.ber', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated'),
  ('a0000000-0000-4000-8000-000000000003', 'forasteiro@test.ber', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated'),
  ('b0000000-0000-4000-8000-000000000001', 'outraequipe@test.ber', '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated');

-- Caso 1: conta nova não tem equipe nem dados
savepoint t1;
set local role authenticated;
select set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000003', true);
do $$
begin
  if public.current_user_team_id() is not null then
    raise exception 'Caso 1 falhou: usuario sem equipe retornou team_id';
  end if;
  if (select count(*) from public.leads) <> 0 then
    raise exception 'Caso 1 falhou: usuario sem equipe enxerga leads';
  end if;
end $$;
reset role;
rollback to savepoint t1;

-- Caso 2: criar equipe é idempotente e única por usuário
savepoint t2;
set local role authenticated;
select set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000001', true);
do $$
declare v_team uuid;
begin
  v_team := public.create_own_team('Ber Studio');
  if v_team is null then raise exception 'Caso 2 falhou: create_own_team retornou null'; end if;
  if public.current_user_team_id() is distinct from v_team then
    raise exception 'Caso 2 falhou: current_user_team_id nao bate com a equipe criada';
  end if;
  begin
    perform public.create_own_team('Ber Studio 2');
    raise exception 'Caso 2 falhou: permitiu segunda equipe para o mesmo usuario';
  exception when unique_violation then null; -- esperado
  end;
end $$;
reset role;
rollback to savepoint t2;

-- Casos 3 a 6c (membro 2 via convite, bloqueio de leitura entre equipes, convite
-- expirado/usado, revogação, aceite duplicado e preview anônimo) são adicionados no Step 5.
```

- [ ] **Step 3: Implementar as Seções 1 a 3 da migration**

Criar `supabase/migrations/0011_etapa3_teams.sql`:

```sql
-- WP4 — Equipe e colaboracao.
-- Aditiva em relacao a 0010. Altera policies/RPCs das tabelas de negocio.
-- Aplicar SOMENTE com backup logico previo e confirmacao explicita do usuario.
--
-- NAO APLICAR ISOLADO: este arquivo abre `begin;` (abaixo) e o `commit;` correspondente
-- so e escrito ao final da Seção 8 (Task 6). As Seções 1 a 4, sozinhas, nunca formam uma
-- migration aplicavel em isolamento.
-- O harness supabase/tests/etapa3_teams.sql termina em `rollback;`. Rodar a migration e o
-- harness na MESMA sessao/do SQL Editor faz o `rollback;` do teste descartar a migration
-- inteira. Sao duas execucoes (duas sessoes) separadas.

begin;

-- ===========================================================================
-- Seção 1 — Pre-voos de ambiente
-- ===========================================================================
do $$
begin
  if not exists (
    select 1 from pg_catalog.pg_proc p
    join pg_catalog.pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'pg_catalog' and p.proname = 'sha256'
  ) then
    raise exception 'Funcao nativa sha256(bytea) indisponivel (requer PostgreSQL 11+). Abortando 0011.'
      using errcode = 'P0001';
  end if;
end $$;

-- ===========================================================================
-- Seção 2 — Tabelas de equipe
-- ===========================================================================
create table if not exists public.teams (
  id uuid primary key default gen_random_uuid(),
  name text not null check (pg_catalog.char_length(pg_catalog.btrim(name)) between 2 and 60),
  founder_user_id uuid not null references auth.users (id) on delete restrict,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.team_members (
  team_id uuid not null references public.teams (id) on delete cascade,
  user_id uuid not null references auth.users (id) on delete cascade,
  role text not null default 'admin' check (role in ('admin')),
  joined_at timestamptz not null default now(),
  invited_by uuid null references auth.users (id) on delete set null,
  primary key (team_id, user_id)
);

-- Uma pessoa, uma equipe: a PK composta impede duplicata do par e este indice
-- unico impede que o mesmo usuario entre em uma segunda equipe.
create unique index if not exists team_members_one_team_idx on public.team_members (user_id);

create table if not exists public.team_invites (
  id uuid primary key default gen_random_uuid(),
  team_id uuid not null references public.teams (id) on delete cascade,
  email text not null,
  role text not null default 'admin' check (role in ('admin')),
  token_hash text not null unique,
  status text not null default 'pending' check (status in ('pending', 'accepted', 'revoked')),
  invited_by uuid not null references auth.users (id) on delete cascade,
  created_at timestamptz not null default now(),
  expires_at timestamptz not null,
  accepted_user_id uuid null references auth.users (id) on delete set null,
  accepted_at timestamptz
);

create index if not exists team_invites_team_idx on public.team_invites (team_id);
create index if not exists team_invites_email_idx on public.team_invites (email);
-- O indice unico parcial substitui um constraint. A expiracao nao pode entrar no
-- predicado: now() e STABLE e um CREATE INDEX exige predicado IMMUTABLE, entao o
-- indice garante "um convite pendente por (equipe, email)". O reenvio de convite
-- antigo continua possivel porque create_team_invite (Seção 4) revoga antes o
-- convite vencido que ainda consta como pendente.
create unique index if not exists team_invites_pending_email_idx
  on public.team_invites (team_id, email)
  where status = 'pending';

drop trigger if exists teams_set_updated_at on public.teams;
create trigger teams_set_updated_at
  before update on public.teams
  for each row execute function public.set_updated_at();

-- ===========================================================================
-- Seção 3 — RLS, grants e helpers de membership
-- ===========================================================================
alter table public.teams enable row level security;
alter table public.team_members enable row level security;
alter table public.team_invites enable row level security;

-- Os três revokes nomeiam `public`, como `0009:150-154` e como as funções da própria 0011 (126, 144,
-- 181, 531 revogam `from public, anon`): se o default privileges do schema vier TO public, a ACL traz a
-- linha `=/` e o privilégio vale para todo papel — revoke só de anon e authenticated é no-op contra ela,
-- a linha `=/` continua lá e o anon segue podendo escrever na tabela, segurado só pela RLS. Retirar
-- `public` é o que dá fundo na frase de baixo na ACL, e não só no policy.
revoke all on public.teams from public, anon, authenticated;
revoke all on public.team_members from public, anon, authenticated;
revoke all on public.team_invites from public, anon, authenticated;
grant select on public.teams to authenticated;
grant select on public.team_members to authenticated;
grant select on public.team_invites to authenticated;
-- Escrita exclusivamente via RPCs security definer (Seção 4).

create or replace function public.current_user_team_id()
returns uuid
language sql
stable
security definer
set search_path = ''
as $$
  select member.team_id
  from public.team_members as member
  where member.user_id = (select auth.uid())
$$;

revoke all on function public.current_user_team_id() from public, anon;
grant execute on function public.current_user_team_id() to authenticated;

create or replace function public.is_team_member(p_team_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select p_team_id is not null and exists (
    select 1
    from public.team_members as member
    where member.team_id = p_team_id
      and member.user_id = (select auth.uid())
  )
$$;

revoke all on function public.is_team_member(uuid) from public, anon;
grant execute on function public.is_team_member(uuid) to authenticated;

-- `is_team_member_of` é a garantia de AUTORIA que a Seção 7.2 exige no INSERT. As 6 policies legadas
-- de insert traziam `with check (auth.uid() = owner_id)` (`0002:75/129/211/239`, `0008:61/66`) e o loop
-- de 7.1 derruba todas sem repor a fórmula. A fórmula antiga não pode voltar: `log_lead_status_change`
-- (`0002:138-182`) e `log_followup_completion` (`0004:75-96`) inserem `lead_activities` com o
-- `owner_id` do pai e são `security invoker`, então o membro B que muda o status do lead de A grava
-- linha com `owner_id = A != auth.uid() = B` e o WCO antigo quebraria o audit trail. A regra que fecha
-- a falsificação de autoria sem quebrar esses inserts é "o autor tem de ser membro da equipe da
-- linha". Null em qualquer lado é falso, então o ramo insert nunca passa por uma cláusula vazia.
-- O `and public.is_team_member(p_team_id)` do meio não repete a policy à toa: a função é
-- `security definer` e executável por `authenticated`, então `POST /rpc/is_team_member_of` responderia
-- a sonda de associação de qualquer par (equipe, usuário) — um oráculo de quem está em qual equipe, que
-- o `is_team_member(team_id)` de um argumento nunca foi porque só fala do próprio chamador. Com o guard
-- a função segue respondendo para a equipe do chamador (único caso que o WCO de 7.2 exercita, já que a
-- primeira cláusula exige a mesma condição) e passa a responder `false` para equipe alheia.
create or replace function public.is_team_member_of(p_team_id uuid, p_user_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select p_team_id is not null and p_user_id is not null
    and public.is_team_member(p_team_id)
    and exists (
    select 1
    from public.team_members as member
    where member.team_id = p_team_id
      and member.user_id = p_user_id
  )
$$;

revoke all on function public.is_team_member_of(uuid, uuid) from public, anon;
grant execute on function public.is_team_member_of(uuid, uuid) to authenticated;

drop policy if exists teams_team_select on public.teams;
create policy teams_team_select on public.teams
  for select to authenticated using (public.is_team_member(id));

drop policy if exists team_members_team_select on public.team_members;
create policy team_members_team_select on public.team_members
  for select to authenticated using (public.is_team_member(team_id));

drop policy if exists team_invites_team_select on public.team_invites;
create policy team_invites_team_select on public.team_invites
  for select to authenticated using (public.is_team_member(team_id));
```

Não existem policies de escrita para `teams`, `team_members` e `team_invites`: a escrita é
exclusiva das RPCs `security definer` da Seção 4, e `authenticated` só tem `select`.
`team_members_one_team_idx` é a invariante "uma pessoa, uma equipe" no banco — as RPCs dão
mensagem amigável, mas o índice é a garantia real contra corrida.

- [ ] **Step 4: Implementar a Seção 4 — RPCs de equipe e convites**

Anexar ao mesmo arquivo:

```sql
-- ===========================================================================
-- Seção 4 — RPCs de equipe e convites
-- ===========================================================================
create or replace function public.create_own_team(p_name text)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user uuid := auth.uid();
  v_team uuid;
begin
  if v_user is null then
    raise exception 'Sessão autenticada necessária.' using errcode = '42501';
  end if;
  if p_name is null or pg_catalog.char_length(pg_catalog.btrim(p_name)) < 2 then
    raise exception 'Informe um nome de equipe com pelo menos 2 caracteres.' using errcode = '22023';
  end if;
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_user::text || ':create_team', 0)
  );
  if exists (select 1 from public.team_members as m where m.user_id = v_user) then
    raise exception 'Esta conta já pertence a uma equipe.' using errcode = '23505';
  end if;
  insert into public.teams (name, founder_user_id)
    values (pg_catalog.btrim(p_name), v_user)
    returning id into v_team;
  insert into public.team_members (team_id, user_id, role)
    values (v_team, v_user, 'admin');
  return v_team;
end;
$$;

create or replace function public.rename_team(p_name text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_team uuid := public.current_user_team_id();
begin
  if v_team is null then
    raise exception 'Nenhuma equipe ativa para esta conta.' using errcode = 'P0001';
  end if;
  if p_name is null or pg_catalog.char_length(pg_catalog.btrim(p_name)) < 2 then
    raise exception 'Informe um nome de equipe com pelo menos 2 caracteres.' using errcode = '22023';
  end if;
  update public.teams set name = pg_catalog.btrim(p_name) where id = v_team;
end;
$$;

create or replace function public.list_team_snapshot()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_user uuid := auth.uid();
  v_team uuid;
begin
  if v_user is null then
    raise exception 'Sessão autenticada necessária.' using errcode = '42501';
  end if;
  select m.team_id into v_team from public.team_members as m where m.user_id = v_user;
  if v_team is null then
    return pg_catalog.jsonb_build_object(
      'team', null, 'members', '[]'::jsonb, 'invites', '[]'::jsonb,
      'generated_at', pg_catalog.now()
    );
  end if;
  return pg_catalog.jsonb_build_object(
    'team', (
      select pg_catalog.jsonb_build_object(
        'id', t.id, 'name', t.name, 'founder_user_id', t.founder_user_id,
        'created_at', t.created_at, 'updated_at', t.updated_at
      )
      from public.teams as t where t.id = v_team
    ),
    'members', (
      select pg_catalog.coalesce(
        pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
          'user_id', m.user_id,
          'email', pg_catalog.lower(u.email),
          'full_name', nullif(pg_catalog.btrim(pf.full_name), ''),
          'role', m.role,
          'joined_at', m.joined_at
        ) order by m.joined_at),
        '[]'::jsonb
      )
      from public.team_members as m
      left join auth.users as u on u.id = m.user_id
      left join public.profiles as pf on pf.id = m.user_id
      where m.team_id = v_team
    ),
    'invites', (
      select pg_catalog.coalesce(
        pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
          'id', i.id,
          'email', i.email,
          'role', i.role,
          'status', case
            when i.status = 'pending' and i.expires_at <= pg_catalog.now() then 'expired'
            else i.status
          end,
          'created_at', i.created_at,
          'accepted_at', i.accepted_at,
          'invited_by_name', nullif(pg_catalog.btrim(pf.full_name), ''),
          'expires_at', i.expires_at
        ) order by i.created_at desc),
        '[]'::jsonb
      )
      from public.team_invites as i
      left join public.profiles as pf on pf.id = i.invited_by
      where i.team_id = v_team
    ),
    'generated_at', pg_catalog.now()
  );
end;
$$;

create or replace function public.create_team_invite(p_email text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user uuid := auth.uid();
  v_team uuid;
  v_email text;
  v_token text;
  v_expires timestamptz;
  v_invite_id uuid;
begin
  if v_user is null then
    raise exception 'Sessão autenticada necessária.' using errcode = '42501';
  end if;
  v_team := public.current_user_team_id();
  if v_team is null then
    raise exception 'Ative sua equipe antes de convidar pessoas.' using errcode = 'P0001';
  end if;

  v_email := pg_catalog.lower(pg_catalog.btrim(coalesce(p_email, '')));
  if v_email = ''
     or v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then
    raise exception 'Informe um e-mail válido para o convite.' using errcode = '22023';
  end if;

  if exists (
    select 1
    from public.team_members as m
    join auth.users as u on u.id = m.user_id
    where m.team_id = v_team and pg_catalog.lower(u.email) = v_email
  ) then
    raise exception 'Essa pessoa já é membro da equipe.' using errcode = '23505';
  end if;

  if exists (
    select 1
    from public.team_members as m
    join auth.users as u on u.id = m.user_id
    where pg_catalog.lower(u.email) = v_email
  ) then
    raise exception 'Esta conta já pertence a outra equipe.' using errcode = '23505';
  end if;

  if exists (
    select 1 from public.team_invites as i
    where i.team_id = v_team and i.email = v_email
      and i.status = 'pending' and i.expires_at > pg_catalog.now()
  ) then
    raise exception 'Já existe um convite pendente para esse e-mail.' using errcode = '23505';
  end if;

  -- Convite vencido que ainda consta como pendente ocuparia a vaga do indice
  -- parcial unico (Seção 2), que nao pode filtrar expiracao no predicado.
  -- Revoga-o para que o reenvio de convite antigo continue funcionando.
  update public.team_invites
    set status = 'revoked'
    where team_id = v_team and email = v_email
      and status = 'pending' and expires_at <= pg_catalog.now();

  -- Token de 64 caracteres hex: dois gen_random_uuid() concatenados sem tracos, ou seja,
  -- ~244 bits aleatorios. Somente funcoes nativas (nenhum pgcrypto).
  v_token := pg_catalog.replace(pg_catalog.gen_random_uuid()::text, '-', '')
          || pg_catalog.replace(pg_catalog.gen_random_uuid()::text, '-', '');
  v_expires := pg_catalog.now() + interval '7 days';

  insert into public.team_invites (team_id, email, role, token_hash, invited_by, expires_at)
    values (
      v_team,
      v_email,
      'admin',
      pg_catalog.encode(
        pg_catalog.sha256(pg_catalog.convert_to(v_token, 'utf8')),
        'hex'
      ),
      v_user,
      v_expires
    )
    returning id into v_invite_id;

  return pg_catalog.jsonb_build_object(
    'invite_id', v_invite_id,
    'token', v_token,
    'email', v_email,
    'expires_at', v_expires
  );
end;
$$;

create or replace function public.revoke_team_invite(p_invite_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_team uuid := public.current_user_team_id();
begin
  if v_team is null then
    raise exception 'Nenhuma equipe ativa para esta conta.' using errcode = 'P0001';
  end if;
  update public.team_invites
    set status = 'revoked'
    where id = p_invite_id and team_id = v_team and status = 'pending';
  if not found then
    raise exception 'Convite não encontrado ou não está mais pendente.' using errcode = 'P0001';
  end if;
end;
$$;

create or replace function public.preview_team_invite(p_token text)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_user uuid := auth.uid();
  v_email text;
  v_invite record;
begin
  if p_token is null or pg_catalog.char_length(p_token) < 32 then
    raise exception 'Convite inválido.' using errcode = '22023';
  end if;
  select i.team_id, i.email, i.status, i.expires_at, i.invited_by, t.name as team_name,
         nullif(pg_catalog.btrim(pf.full_name), '') as invited_by_name
    into v_invite
    from public.team_invites as i
    join public.teams as t on t.id = i.team_id
    left join public.profiles as pf on pf.id = i.invited_by
    where i.token_hash = pg_catalog.encode(
            pg_catalog.sha256(pg_catalog.convert_to(p_token, 'utf8')), 'hex');
  if not found then
    raise exception 'Convite inválido.' using errcode = 'P0001';
  end if;

  if v_user is not null then
    select pg_catalog.lower(u.email) into v_email from auth.users as u where u.id = v_user;
  end if;

  return pg_catalog.jsonb_build_object(
    'team_name', v_invite.team_name,
    'invited_by_name', v_invite.invited_by_name,
    'email', v_invite.email,
    'status', case
      when v_invite.status = 'pending' and v_invite.expires_at <= pg_catalog.now() then 'expired'
      else v_invite.status
    end,
    'expires_at', v_invite.expires_at,
    'is_mine', v_email is not null and v_email = v_invite.email
  );
end;
$$;

create or replace function public.accept_team_invite(p_token text)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user uuid := auth.uid();
  v_email text;
  v_invite record;
begin
  if v_user is null then
    raise exception 'Sessão autenticada necessária.' using errcode = '42501';
  end if;
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(coalesce(p_token, 'none'), 0)
  );
  -- Corrida do team_members_one_team_idx: o lock por token nao serializa duas abas da mesma conta com convites diferentes; trava por usuario no mesmo namespace de create_own_team.
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_user::text || ':accept', 0)
  );

  select i.id, i.team_id, i.email, i.status, i.expires_at, i.invited_by
    into v_invite
    from public.team_invites as i
    where i.token_hash = pg_catalog.encode(
            pg_catalog.sha256(pg_catalog.convert_to(coalesce(p_token, ''), 'utf8')), 'hex');
  if not found then
    raise exception 'Convite inválido.' using errcode = 'P0001';
  end if;
  if v_invite.status <> 'pending' then
    raise exception 'Este convite já foi utilizado ou revogado.' using errcode = '23505';
  end if;
  if v_invite.expires_at <= pg_catalog.now() then
    raise exception 'Este convite expirou. Peça um novo ao administrador.' using errcode = 'P0001';
  end if;

  select pg_catalog.lower(u.email) into v_email from auth.users as u where u.id = v_user;
  if v_email is distinct from v_invite.email then
    raise exception 'Este convite foi emitido para outro e-mail.' using errcode = '42501';
  end if;
  if exists (select 1 from public.team_members as m where m.user_id = v_user) then
    raise exception 'Esta conta já pertence a uma equipe.' using errcode = '23505';
  end if;

  insert into public.team_members (team_id, user_id, role, invited_by)
    values (v_invite.team_id, v_user, 'admin', v_invite.invited_by);
  update public.team_invites
    set status = 'accepted', accepted_user_id = (select auth.uid()), accepted_at = pg_catalog.now()
    where id = v_invite.id;
  return v_invite.team_id;
end;
$$;

revoke all on function
  public.create_own_team(text), public.rename_team(text), public.list_team_snapshot(),
  public.create_team_invite(text), public.revoke_team_invite(uuid),
  public.preview_team_invite(text), public.accept_team_invite(text)
from public, anon;
grant execute on function
  public.create_own_team(text), public.rename_team(text), public.list_team_snapshot(),
  public.create_team_invite(text), public.revoke_team_invite(uuid),
  public.accept_team_invite(text)
to authenticated;
-- preview_team_invite permanece EXECUTABLE por anon: a página de convite é pública.
grant execute on function public.preview_team_invite(text) to anon, authenticated;

-- ===========================================================================
-- Continuação contratual (Tasks 4, 5 e 6 anexam abaixo, na mesma transacao):
--   Seção 5 — team_id/updated_by nas tabelas de negocio
--   Seção 6 — backfill de equipes e owner_id
--   Seção 7 — policies de equipe substituindo as de dono
--   Seção 8 — triggers de imutabilidade (obrigatoriamente depois do backfill)
-- O commit; desta migration e escrito ao final da ultima secao: as Seções 1 a 4
-- ainda nao formam um arquivo aplicavel isoladamente (deixa o isolamento em
-- owner_id ativo enquanto team_id nao existe).
-- ===========================================================================
```

Ordem das seções é contratual: o backfill (Seção 6) precisa rodar **antes** dos triggers de
imutabilidade (Seção 8), porque a normalização de `owner_id` para o dono da equipe reescreve a
coluna. As policies da Seção 7 substituem as de dono na mesma transação.

Os dois `pg_advisory_xact_lock` de `accept_team_invite` (token e usuário) não são redundância: o lock por
token serializa duas abas no *mesmo* convite, e nada mais. Duas abas da mesma conta aceitando convites
**diferentes** pegam locks diferentes, passam as duas pelo guard `if exists (select 1 from team_members …)`
e a segunda morre no índice único `team_members_one_team_idx` com 23505 cru, que nenhum mapper de `src/`
conhece. O lock por usuário fecha isso no mesmo namespace usado por `create_own_team` acima
(`:create_team`/`:accept`). Medido na migration: token lock `0011:491-493`, nota `0011:494`, usuário lock
`0011:495-497`; o lock de `create_own_team` está em `0011:215-217`, e a nota de `0011:494` já cita esse
par — os "+5" que defasaram as duas referências internas vinham da própria nota de cinco linhas que o
fix inseriu logo acima, e foram reapontados em `b8f4499` (comentário, linha neutro).

- [ ] **Step 5: Completar os casos 3 a 6c do teste SQL**

Anexar a `supabase/tests/etapa3_teams.sql`:

```sql
-- Caso 3: membro 2 entra pelo convite e passa a enxergar os leads do membro 1
savepoint t3;
set local role authenticated;
select set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000001', true);
do $$
declare v_team uuid; v_invite jsonb;
begin
  v_team := public.create_own_team('Ber Studio');
  insert into public.leads (name, phone) values ('Barbearia Teste', '55 21 99999-0000');
  v_invite := public.create_team_invite('membro2@test.ber');
  -- membro 2 aceita
  perform set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000002', true);
  perform public.accept_team_invite(v_invite ->> 'token');
  if (select count(*) from public.leads) <> 1 then
    raise exception 'Caso 3 falhou: membro 2 não enxerga o lead do membro 1';
  end if;
  if exists (select 1 from public.team_invites where status = 'pending') then
    raise exception 'Caso 3 falhou: convite aceito permaneceu pendente';
  end if;
end $$;
reset role;
rollback to savepoint t3;

-- Caso 4: forasteiro e outra equipe não enxergam nada da equipe A
savepoint t4;
set local role authenticated;
select set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000001', true);
do $$
declare v_snapshot jsonb;
begin
  perform public.create_own_team('Ber Studio');
  insert into public.leads (name, phone) values ('Barbearia Teste', '55 21 99999-0000');
  -- cria_own_team falharia se o membro já tivesse equipe; por isso a outra equipe
  -- é simulada pelo usuário B abaixo.
  select public.list_team_snapshot() into v_snapshot;
  if (v_snapshot ->> 'team') is null then
    raise exception 'Caso 4 falhou: snapshot vazio para membro ativo';
  end if;
end $$;
reset role;
rollback to savepoint t4;

savepoint t4b;
insert into public.teams (id, name, founder_user_id)
values ('b0000000-0000-4000-8000-000000000010', 'Equipe B', 'b0000000-0000-4000-8000-000000000001');
insert into public.team_members (team_id, user_id, role)
values ('b0000000-0000-4000-8000-000000000010', 'b0000000-0000-4000-8000-000000000001', 'admin');
set local role authenticated;
select set_config('request.jwt.claim.sub', 'b0000000-0000-4000-8000-000000000001', true);
do $$
begin
  if (select count(*) from public.leads) <> 0 then
    raise exception 'Caso 4b falhou: equipe B enxerga leads da equipe A';
  end if;
end $$;
reset role;
rollback to savepoint t4b;

-- Caso 5: convite expirado e convite para outro e-mail são rejeitados
savepoint t5;
set local role authenticated;
select set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000001', true);
do $$
declare v_invite jsonb;
begin
  perform public.create_own_team('Ber Studio');
  v_invite := public.create_team_invite('membro2@test.ber');
  -- Envelhece o convite no papel do dono da migration: a Seção 3 deixa apenas SELECT
  -- para authenticated, entao o proprio papel nao pode gravar em team_invites. SET LOCAL
  -- ROLE e transacional e o reset role; + rollback to savepoint t5; abaixo devolvem o
  -- papel ao final do caso (mesmo padrao de etapa3_reports.sql:772-778).
  set local role postgres;
  update public.team_invites
     set expires_at = pg_catalog.now() - interval '1 minute'
     where id = (v_invite ->> 'invite_id')::uuid;
  set local role authenticated;
  perform set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000002', true);
  begin
    perform public.accept_team_invite(v_invite ->> 'token');
    raise exception 'Caso 5 falhou: convite expirado foi aceito';
  exception when raise_exception then
    if sqlerrm not like '%expirou%' then raise; end if;
  end;
  -- convite válido, mas aceito por outro e-mail
  perform set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000001', true);
  v_invite := public.create_team_invite('forasteiro@test.ber');
  perform set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000002', true);
  begin
    perform public.accept_team_invite(v_invite ->> 'token');
    raise exception 'Caso 5 falhou: convite aceito por e-mail errado';
  exception when insufficient_privilege then null; -- esperado (42501)
  end;
end $$;
reset role;
rollback to savepoint t5;

-- Caso 6: revogação impede uso posterior
savepoint t6;
set local role authenticated;
select set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000001', true);
do $$
declare v_invite jsonb;
begin
  perform public.create_own_team('Ber Studio');
  v_invite := public.create_team_invite('membro2@test.ber');
  perform public.revoke_team_invite((v_invite ->> 'invite_id')::uuid);
  perform set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000002', true);
  begin
    perform public.accept_team_invite(v_invite ->> 'token');
    raise exception 'Caso 6 falhou: convite revogado foi aceito';
  exception when unique_violation then null; -- esperado (23505)
  end;
end $$;
reset role;
rollback to savepoint t6;

-- Caso 6b: token ja aceito nao autoriza uma segunda entrada (spec 11.2 "token duplicado")
savepoint t6b;
set local role authenticated;
select set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000001', true);
do $$
declare v_invite jsonb;
begin
  perform public.create_own_team('Ber Studio');
  v_invite := public.create_team_invite('membro2@test.ber');
  perform set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000002', true);
  perform public.accept_team_invite(v_invite ->> 'token');
  begin
    perform public.accept_team_invite(v_invite ->> 'token');
    raise exception 'Caso 6b falhou: convite aceito duas vezes';
  exception when unique_violation then
    if sqlerrm not like '%já foi utilizado%' then raise; end if;
  end;
  if (select count(*) from public.team_members) <> 2 then
    raise exception 'Caso 6b falhou: aceite duplicado criou segundo vinculo';
  end if;
end $$;
reset role;
rollback to savepoint t6b;

-- Caso 6c: preview_team_invite, a unica RPC executavel por anon (grant no fim da Secao 4).
-- O token existe apenas em claro no JSON devolvido por create_team_invite (a tabela guarda
-- so o hash), entao os tres papeis rodam dentro do mesmo bloco, alternando com SET LOCAL
-- ROLE (padrao de etapa3_reports.sql:772-778). Sem as grants da Secao 4 o caso aborta com
-- permission denied, nunca fica verde por vacuidade.
savepoint t6c;
set local role authenticated;
select set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000001', true);
do $$
declare v_invite jsonb; v_prev jsonb;
begin
  perform public.create_own_team('Ber Studio');
  v_invite := public.create_team_invite('membro2@test.ber');

  -- (a) anonimato real: sem sub claim, auth.uid() e null e a pagina publica ve o convite.
  set local role anon;
  perform set_config('request.jwt.claim.sub', '', true);
  v_prev := public.preview_team_invite(v_invite ->> 'token');
  if v_prev is null then
    raise exception 'Caso 6c falhou: preview anonimo retornou null';
  end if;
  if (v_prev ->> 'team_name') is distinct from 'Ber Studio' then
    raise exception 'Caso 6c falhou: preview anonimo com team_name errado: ' || v_prev::text;
  end if;
  if (v_prev ->> 'email') is distinct from 'membro2@test.ber' then
    raise exception 'Caso 6c falhou: preview anonimo com email errado: ' || v_prev::text;
  end if;
  if (v_prev ->> 'status') is distinct from 'pending' then
    raise exception 'Caso 6c falhou: preview anonimo com status errado: ' || v_prev::text;
  end if;
  if (v_prev -> 'is_mine') is distinct from 'false'::jsonb then
    raise exception 'Caso 6c falhou: is_mine verdadeiro para chamada anonima: ' || v_prev::text;
  end if;

  -- (b) o convidado correto ve is_mine true.
  set local role authenticated;
  perform set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000002', true);
  v_prev := public.preview_team_invite(v_invite ->> 'token');
  if (v_prev -> 'is_mine') is distinct from 'true'::jsonb then
    raise exception 'Caso 6c falhou: is_mine falso para o e-mail convidado: ' || v_prev::text;
  end if;
  if (v_prev ->> 'status') is distinct from 'pending' then
    raise exception 'Caso 6c falhou: preview autenticado com status errado: ' || v_prev::text;
  end if;

  -- (c) token valido no formato, inexistente no banco: o corpo da funcao RAISE
  -- 'Convite inválido.' com errcode P0001 (classe raise_exception), nao devolve null.
  begin
    perform public.preview_team_invite('0000000000000000000000000000000000000000');
    raise exception 'Caso 6c falhou: preview de token desconhecido nao abortou';
  exception when raise_exception then
    if sqlerrm not like '%Convite inv%' then raise; end if; -- esperado
  end;
end $$;
reset role;
rollback to savepoint t6c;

-- Caso 6d: os dois unicos pontos que a re-visao da Task 3 cobrou e que o resto do
-- arquivo nunca afirmou. (a) 'expired' E DERIVADO em SQL (status='pending' AND
-- expires_at <= now()) e nunca gravado -- sem envelhecer o convite nem ler a derivacao,
-- nenhuma assercao exercita esse case. (b) is_mine = false so estava provado para anon
-- (t6c); um autenticado que nao e o convidado tem de receber false igualmente.
-- Envelhecer o convite exige trocar de papel: a Seção 3 deixa so SELECT para
-- authenticated (mesmo padrao de t5 e de etapa3_reports.sql:772-778).
savepoint t6d;
set local role authenticated;
select set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000001', true);
do $$
declare v_invite jsonb; v_prev jsonb; v_snap jsonb;
begin
  perform public.create_own_team('Ber Studio');
  v_invite := public.create_team_invite('membro2@test.ber');

  -- (b) autenticado logado, e-mail diferente do convidado: is_mine false e pending.
  perform set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000003', true);
  v_prev := public.preview_team_invite(v_invite ->> 'token');
  if (v_prev -> 'is_mine') is distinct from 'false'::jsonb then
    raise exception 'Caso 6d falhou: is_mine verdadeiro para autenticado nao convidado: ' || v_prev::text;
  end if;
  if (v_prev ->> 'status') is distinct from 'pending' then
    raise exception 'Caso 6d falhou: preview deveria dizer pending: ' || v_prev::text;
  end if;

  -- (a) vencido no papel de dono da migration; a derivacao tem de aparecer no preview.
  set local role postgres;
  update public.team_invites
     set expires_at = pg_catalog.now() - interval '1 minute'
     where id = (v_invite ->> 'invite_id')::uuid;
  if (select status from public.team_invites
       where id = (v_invite ->> 'invite_id')::uuid) is distinct from 'pending' then
    raise exception 'Caso 6d falhou: gravar expired em vez de derivar (storage mudou)';
  end if;
  set local role authenticated;
  perform set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000003', true);
  v_prev := public.preview_team_invite(v_invite ->> 'token');
  if (v_prev ->> 'status') is distinct from 'expired' then
    raise exception 'Caso 6d falhou: preview nao derivou expired: ' || v_prev::text;
  end if;
  if (v_prev -> 'is_mine') is distinct from 'false'::jsonb then
    raise exception 'Caso 6d falhou: is_mine verdadeiro apos expiracao: ' || v_prev::text;
  end if;

  -- (c) a mesma derivacao vale para o admin no snapshot da pagina de equipe.
  perform set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000001', true);
  v_snap := public.list_team_snapshot();
  if (v_snap -> 'invites' -> 0 ->> 'status') is distinct from 'expired' then
    raise exception 'Caso 6d falhou: snapshot nao derivou expired: ' || v_snap::text;
  end if;
end $$;
reset role;
rollback to savepoint t6d;

reset role;
rollback;
```

- [ ] **Step 6: Verificação estática da migration**

```bash
grep -n "security definer" supabase/migrations/0011_etapa3_teams.sql | wc -l
grep -n "set search_path = ''" supabase/migrations/0011_etapa3_teams.sql | wc -l
grep -n "placeholder" supabase/migrations/0011_etapa3_teams.sql
```
Expected: as duas primeiras contagens coincidem para toda função `security definer`; a terceira não retorna nada.

- [ ] **Step 7: Aplicação no remoto (somente com autorização explícita, sem Docker)**

Antes de aplicar, fazer o snapshot de dados e schema dentro do próprio banco, pelo SQL Editor (o plano Free não tem backup automático e a máquina não tem `pg_dump` — o procedimento está no Step 1 da Task 16). Aplicar pelo SQL Editor na ordem das seções, rodando em seguida `supabase/tests/etapa3_teams.sql`. Nenhuma linha pode persistir (o teste termina em `rollback`).

Expected: cada `do $$ ... $$` conclui sem `raise exception`. Anotar no relatório quais casos foram efetivamente executados — não marcar como testado o que não rodou.

- [ ] **Step 8: Gate de task e commit (após autorização)**

```bash
npm test && npm run build && npm run lint
git add supabase/migrations/0011_etapa3_teams.sql supabase/tests/etapa3_teams.sql
git commit -m "feat: adicionar nucleo de equipe, membros e convites"
```

---

### Task 4: Migration 0011 — `team_id`, autoria, backfill e policies de negócio

**Files:**
- Modify: `supabase/migrations/0011_etapa3_teams.sql` (Seções 5 a 9)
- Test: `supabase/tests/etapa3_teams.sql` (casos 7 a 13 — o 13 é o fechamento do C1)

**Interfaces:**
- Consumes: `public.current_user_team_id()`, `public.is_team_member(uuid)` (Task 3); as 16 tabelas de negócio existentes, suas **33** policies `*_own` e as **22** FKs da tabela da "Regra central" (19 compostas `(owner_id, …)` + 3 simples de filho de lead). O número de policies é 33, não 37: as 4 de `user_settings` (`0002:258-261`) ficam deliberadamente fora do swap, porque preferência continua pessoal — é o que o comentário de escopo em `0011` (Seção 7.1) declara.
- Produces: colunas `team_id uuid not null default public.current_user_team_id() references public.teams(id) on delete restrict` e `updated_by uuid` em todas as 16 tabelas; as 10 chaves `unique (team_id, …)` espelhando as de `owner_id` (`(team_id, id)` em leads/clients/lead_client_links/contracts/projects/expense_categories, `(team_id, client_id, id)` em contracts/projects, `(team_id, contract_id, id)` em contract_installments/financial_payments); as 22 FKs re-keyadas para `team_id` (19 compostas de 6.5.3 + 3 simples de filho de lead de 6.5.4); policies `<tabela>_team_select/insert/update/delete`; triggers `<tabela>_00_stamp_team` e `<tabela>_01_guard_team`; índices `*_team_*`. Task 5 depende de `team_id` existir em todas elas.

**Matriz de operações (fechada — vem do inventário real de policies):**

| Tabela | Prefixo da policy legada | Operações com `team_id` |
| --- | --- | --- |
| `leads` | `leads` | select, insert, update, delete |
| `lead_activities` | `activities` | select, insert, update, delete |
| `lead_followups` | `followups` | select, insert, update, delete |
| `lead_digital_checks` | `checks` | select, insert, update, delete |
| `clients` | `clients` | select |
| `lead_client_links` | `lead_client_links` | select |
| `contracts` | `contracts` | select |
| `projects` | `projects` | select |
| `client_activities` | `client_activities` | select |
| `project_tasks` | `project_tasks` | select, insert, update, delete |
| `project_revisions` | `project_revisions` | select, insert, update |
| `expense_categories` | `expense_categories` | select |
| `contract_installments` | `contract_installments` | select |
| `financial_payments` | `financial_payments` | select |
| `financial_payment_allocations` | `financial_payment_allocations` | select |
| `financial_expenses` | `financial_expenses` | select |

`user_settings` (prefixo `settings`, 4 policies) **não entra**: preferência pessoal continua `owner_id = auth.uid()`.

- [ ] **Step 1: Escrever os casos 7 a 13 do teste SQL (RED)**

Anexar a `supabase/tests/etapa3_teams.sql`, antes do `reset role; rollback;` final:

```sql
-- Caso 7: inserção sem equipe ativa é bloqueada
savepoint t7;
set local role authenticated;
select set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000003', true);
do $$
begin
  begin
    insert into public.leads (name) values ('Sem equipe');
    raise exception 'Caso 7 falhou: insert sem equipe foi aceito';
  exception
    -- Duas portas recusam a linha e nenhuma delas grava nada: a policy de insert
    -- (42501) e o not null de team_id (23502), que o default current_user_team_id()
    -- devolve nulo para quem nao tem equipe. A ordem relativa das duas nao e
    -- documentada pelo PostgreSQL, entao as duas sao aceitas aqui; a assercao de
    -- ausencia de linha abaixo e o que realmente fecha o caso.
    when insufficient_privilege then null; -- esperado (42501)
    when not_null_violation then null;     -- esperado (23502)
  end;
end $$;
-- Confirma na tabela, pelo papel dono e portanto imune ao RLS, que nenhuma linha entrou:
-- como authenticated sem equipe nao enxerga nada, a mesma checagem seria verde por vacuidade.
set local role postgres;
do $$
begin
  if exists (select 1 from public.leads where name = 'Sem equipe') then
    raise exception 'Caso 7 falhou: a linha sem equipe foi gravada';
  end if;
end $$;
reset role;
rollback to savepoint t7;

-- Caso 8: membros compartilham a linha, a autoria fica em owner_id/updated_by e o audit trail
-- de status (trigger com owner_id do pai) sobrevive às policies novas
savepoint t8;
set local role authenticated;
select set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000001', true);
do $$
declare v_lead uuid; v_team uuid; v_invite jsonb;
begin
  v_team := public.create_own_team('Ber Studio');
  -- updated_at entra com carimbo sentinel de proposito. leads_set_updated_at (0002:79) e
  -- `before update`, entao o insert preserva o valor escrito e o update do caso tem de troca-lo.
  -- Sem sentinel a assercao seria vacua: now() e o timestamp da transacao e a bateria inteira
  -- roda dentro de uma unica transacao, entao "antes" e "depois" seriam o mesmo instante.
  insert into public.leads (name, phone, updated_at)
    values ('Barbearia Teste', '5521999990000', '2000-01-01T00:00:00+00')
    returning id into v_lead;
  if (select updated_at from public.leads where id = v_lead)
     is distinct from '2000-01-01T00:00:00+00'::timestamptz then
    raise exception 'Caso 8 falhou: updated_at nao veio preenchido no insert';
  end if;
  if (select team_id from public.leads where id = v_lead) is distinct from v_team then
    raise exception 'Caso 8 falhou: team_id nao preenchido pelo default ou pelo trigger de carimbo (a SQL nao distingue as origens)';
  end if;
  if (select owner_id from public.leads where id = v_lead)
     is distinct from 'a0000000-0000-4000-8000-000000000001'::uuid then
    raise exception 'Caso 8 falhou: owner_id nao e o autor da linha';
  end if;
  v_invite := public.create_team_invite('membro2@test.ber');
  perform set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000002', true);
  perform public.accept_team_invite(v_invite ->> 'token');
  if (select count(*) from public.leads) <> 1 then
    raise exception 'Caso 8 falhou: membro 2 nao enxerga o lead do membro 1';
  end if;
  -- `status` entra no update de proposito: leads_log_status_change (0002:183) e `after update of
  -- status`, entao so esta coluna faz o audit trail rodar. O trigger (security invoker) insere
  -- lead_activities com owner_id = new.owner_id = membro 1 sendo auth.uid() = membro 2, que e
  -- exatamente a linha que o `with check (auth.uid() = owner_id)` legado de 7.1 barraria. Se o
  -- WCO de insert do 7.2 fosse demasiado estreito, o 42501 viria daqui, nao tratado, e o caso
  -- aborta; a assercao abaixo e o outro lado -- o trigger escreveu com o autor do pai.
  update public.leads
     set notes = 'contatado', status = 'interessado'
   where id = v_lead;
  if (select updated_by from public.leads where id = v_lead)
     is distinct from 'a0000000-0000-4000-8000-000000000002'::uuid then
    raise exception 'Caso 8 falhou: updated_by nao registra quem editou (default ou trigger de carimbo; a SQL nao distingue as origens)';
  end if;
  if (select updated_at from public.leads where id = v_lead)
     is not distinct from '2000-01-01T00:00:00+00'::timestamptz then
    raise exception 'Caso 8 falhou: o update nao reescreveu updated_at, ou seja, leads_set_updated_at (0002:79) nao disparou';
  end if;
  if (select owner_id from public.leads where id = v_lead)
     is distinct from 'a0000000-0000-4000-8000-000000000001'::uuid then
    raise exception 'Caso 8 falhou: edicao de outro membro mudou owner_id';
  end if;
  if not exists (select 1 from public.lead_activities
                  where lead_id = v_lead
                    and type = 'mudanca_status'
                    and owner_id = 'a0000000-0000-4000-8000-000000000001'::uuid
                    and user_id = 'a0000000-0000-4000-8000-000000000002'::uuid) then
    raise exception 'Caso 8 falhou: o audit trail de status nao gravou (trigger sumiu, ou o WCO de insert do 7.2 barrou a linha do outro membro)';
  end if;
end $$;
reset role;
rollback to savepoint t8;

-- Caso 9: owner_id e team_id são imutáveis após a criação
savepoint t9;
set local role authenticated;
select set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000001', true);
do $$
declare v_lead uuid; v_owner uuid; v_team uuid;
begin
  perform public.create_own_team('Ber Studio');
  insert into public.leads (name) values ('Barbearia Teste') returning id into v_lead;
  select owner_id, team_id into v_owner, v_team from public.leads where id = v_lead;
  begin
    update public.leads set team_id = v_team where id = v_lead;
    raise exception 'Caso 9 falhou: team_id reescrito';
  exception when insufficient_privilege then null;
  end;
  begin
    update public.leads set owner_id = v_owner where id = v_lead;
    raise exception 'Caso 9 falhou: owner_id reescrito';
  exception when insufficient_privilege then null;
  end;
end $$;
reset role;
rollback to savepoint t9;

-- Caso 10: FK composta re-keyada permite derivar registro de outro membro
savepoint t10;
set local role authenticated;
select set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000001', true);
do $$
declare v_invite jsonb; v_lead uuid; v_result jsonb; v_client uuid;
begin
  perform public.create_own_team('Ber Studio');
  v_invite := public.create_team_invite('membro2@test.ber');
  insert into public.leads (name, phone) values ('Barbearia Teste', '5521999990000')
    returning id into v_lead;
  perform set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000002', true);
  perform public.accept_team_invite(v_invite ->> 'token');
  -- membro 2 converte o lead do membro 1. Antes do re-key isto violava
  -- lead_client_links(owner_id, lead_id) -> leads(owner_id, id).
  v_result := public.convert_lead_to_client(
    v_lead, 'Identidade visual', 1500, current_date
  );
  v_client := (v_result ->> 'client_id')::uuid;
  if v_client is null then
    raise exception 'Caso 10 falhou: conversao nao retornou client_id';
  end if;
  if (select owner_id from public.lead_client_links where lead_id = v_lead)
     is distinct from 'a0000000-0000-4000-8000-000000000002'::uuid then
    raise exception 'Caso 10 falhou: o link nao registrou quem converteu como owner_id';
  end if;
  if (select team_id from public.lead_client_links where lead_id = v_lead)
     is distinct from (select team_id from public.leads where id = v_lead) then
    raise exception 'Caso 10 falhou: team_id divergente entre lead e link';
  end if;
  if (select count(*) from public.clients c
        join public.contracts k on k.client_id = c.id
       where c.id = v_client) <> 1 then
    raise exception 'Caso 10 falhou: contrato nao foi criado junto do cliente';
  end if;
end $$;
reset role;
rollback to savepoint t10;

-- Caso 12: gasto do membro 2 sobre contrato do membro 1 com categoria do membro 2
-- (o caso que derrubou a regra de linhagem da spec)
savepoint t12;
set local role authenticated;
select set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000001', true);
do $$
declare v_invite jsonb; v_lead uuid; v_contract uuid; v_category uuid; v_expense uuid;
begin
  perform public.create_own_team('Ber Studio');
  v_invite := public.create_team_invite('membro2@test.ber');
  insert into public.leads (name, phone) values ('Barbearia Teste', '5521999990000')
    returning id into v_lead;
  v_contract := (public.convert_lead_to_client(v_lead, 'Site', 2000, current_date)
                 ->> 'contract_id')::uuid;
  perform set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000002', true);
  perform public.accept_team_invite(v_invite ->> 'token');
  -- create_expense_category(text) e create_expense(jsonb) retornam to_jsonb(linha),
  -- portanto a chave do identificador e 'id' (verificado em 0009:1007-1033 e 0009:1060-1145).
  v_category := (public.create_expense_category('Hospedagem') ->> 'id')::uuid;
  v_expense := (public.create_expense(jsonb_build_object(
    'description', 'Hospedagem do site',
    'amount', 60,
    'occurred_on', current_date,
    'category_id', v_category,
    'contract_id', v_contract,
    'status', 'pending'
  )) ->> 'id')::uuid;
  if v_expense is null then
    raise exception 'Caso 12 falhou: gasto com pai de dono diferente foi rejeitado';
  end if;
end $$;
reset role;
rollback to savepoint t12;

-- Caso 11: leitura de outra equipe permanece vazia depois das policies de time
savepoint t11;
insert into public.teams (id, name, founder_user_id)
values ('c0000000-0000-4000-8000-000000000010', 'Equipe C', 'b0000000-0000-4000-8000-000000000001');
insert into public.team_members (team_id, user_id, role)
values ('c0000000-0000-4000-8000-000000000010', 'b0000000-0000-4000-8000-000000000001', 'admin');
set local role authenticated;
select set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000001', true);
do $$
begin
  if exists (
    select 1 from public.leads
    where team_id = 'c0000000-0000-4000-8000-000000000010'
  ) then
    raise exception 'Caso 11 falhou: vazamento entre equipes';
  end if;
end $$;
reset role;
rollback to savepoint t11;

-- [plano] Ordem fisica no arquivo: os casos VERDES com as Secoes 5 a 8.5 (7, 8, 9, 11, 13) vem
-- [plano] antes dos RED que dependem das RPCs da Task 5 (10, 12), porque num arquivo que roda em
-- [plano] transacao unica um raise nao tratado pode custar o resto da bateria.

-- Caso 13: filho de lead cross-team e barrado pela FK composta de 6.5.4 (fechamento do C1)
-- GREEN com a Seção 6.5.4 deste arquivo (mesmo instante das demais Seções 5-8.5). Sem 6.5.4 a
-- assercao 1 e o proprio ataque do C1: a policy de insert de 7.2 deixa passar, porque so olha
-- is_team_member(team_id) da linha nova -- e team_id vem do default/trigger, sempre a equipe do
-- chamador. Barreira 23503, nao 42501: aceitar 42501 aqui seria falso verde sobre o fix.
-- Cada handler de 23503 qualifica o constraint_name: o caso prova que a FK que barrou e a
-- lead_digital_checks_lead_team_fk criada em 6.5.4, nao "uma FK qualquer".
-- Criterio das assercoes: so ficam as que podem falhar por motivo proprio. Um `if not
-- v_barrado` logo abaixo de um handler e inalcancavel -- o unico caminho que nao passa pelo
-- handler e o raise interno, que ja encerra o caso -- e um `if exists` sobre linha que nunca foi
-- gravada e vacuo pela mesma razao. O que resta sao os dois bloqueios qualificados; o controle
-- positivo (insert legitimo) e assercao por si, porque qualquer erro seu nao e tratado e encerra o
-- caso, e as colunas que ele preenche vem de defaults que o caso nao varia.
savepoint t13;
-- Fixture em uuids literais (mesmo padrao dos teams de t9 e t11, criados no papel dono da
-- migration): equipe A com o seu lead, equipe B com o seu, e um check legitimo da equipe B para
-- a assercao 2 ter o que repointar. O item 'website' do fixture e o 'instagram' dos ataques vem
-- do check de itens de 0002:226; unique (lead_id, item) de 0002:230 fica intacto de proposito.
set local role postgres;
insert into public.teams (id, name, founder_user_id)
values ('d0000000-0000-4000-8000-000000000010', 'Equipe A do caso 13', 'a0000000-0000-4000-8000-000000000001'),
       ('d0000000-0000-4000-8000-000000000020', 'Equipe B do caso 13', 'b0000000-0000-4000-8000-000000000001');
insert into public.team_members (team_id, user_id, role)
values ('d0000000-0000-4000-8000-000000000010', 'a0000000-0000-4000-8000-000000000001', 'admin'),
       ('d0000000-0000-4000-8000-000000000020', 'b0000000-0000-4000-8000-000000000001', 'admin');
insert into public.leads (id, owner_id, team_id, name)
values ('d0000000-0000-4000-8000-000000000101', 'a0000000-0000-4000-8000-000000000001', 'd0000000-0000-4000-8000-000000000010', 'Lead da equipe A (caso 13)'),
       ('d0000000-0000-4000-8000-000000000201', 'b0000000-0000-4000-8000-000000000001', 'd0000000-0000-4000-8000-000000000020', 'Lead da equipe B (caso 13)');
insert into public.lead_digital_checks (id, owner_id, team_id, lead_id, item)
values ('d0000000-0000-4000-8000-000000000901', 'b0000000-0000-4000-8000-000000000001', 'd0000000-0000-4000-8000-000000000020', 'd0000000-0000-4000-8000-000000000201', 'website');
set local role authenticated;
select set_config('request.jwt.claim.sub', 'b0000000-0000-4000-8000-000000000001', true);
do $$
declare
  v_con text;
begin
  -- 1) Ataque: membro da equipe B cria check sobre lead da equipe A. owner_id (default
  -- auth.uid()) e team_id (default current_user_team_id()) sao os dois do atacante, entao as
  -- duas clauses da policy de insert de 7.2 sao satisfeitas: quem barra e a FK de 6.5.4.
  begin
    insert into public.lead_digital_checks (lead_id, item)
      values ('d0000000-0000-4000-8000-000000000101', 'instagram');
    raise exception 'Caso 13 falhou: insert cross-team de filho de lead foi aceito (C1 aberto)';
  exception when foreign_key_violation then
    get stacked diagnostics v_con = constraint_name;
    if v_con is distinct from 'lead_digital_checks_lead_team_fk' then
      raise exception 'Caso 13 falhou: o 23503 do ataque veio da FK errada (%)', v_con;
    end if;
  end;
  -- 2) Repoint: mover o check legitimo da equipe B para o lead da equipe A.
  begin
    update public.lead_digital_checks
       set lead_id = 'd0000000-0000-4000-8000-000000000101'
     where id = 'd0000000-0000-4000-8000-000000000901';
    raise exception 'Caso 13 falhou: repoint cross-team de filho de lead foi aceito';
  exception when foreign_key_violation then
    get stacked diagnostics v_con = constraint_name;
    if v_con is distinct from 'lead_digital_checks_lead_team_fk' then
      raise exception 'Caso 13 falhou: o 23503 do repoint veio da FK errada (%)', v_con;
    end if;
  end;
  -- 3) Controle positivo: o mesmo insert mirando lead da PROPRIA equipe tem de gravar. Nao ha
  -- assercao aqui de proposito -- o sinal e o erro nao tratado: um 23503 (FK de 6.5.4 escrita com o
  -- par trocado) ou um 42501 (clausula de autoria do 7.2 demasiado estreita) aborta o bloco antes do
  -- `reset role` e a bateria grita. Checar team_id/owner_id da linha gravada seria vacuo: os dois
  -- valores vem de defaults da propria tabela (current_user_team_id() e auth.uid()) que este caso nao
  -- varia, entao nenhuma mudanca de fix os faria falhar por motivo proprio.
  insert into public.lead_digital_checks (lead_id, item)
    values ('d0000000-0000-4000-8000-000000000201', 'instagram');
end $$;
reset role;
rollback to savepoint t13;
```

- [ ] **Step 2: Seção 5 — colunas de equipe e autoria**

`created_by` **não** é criado aqui: `owner_id` já é o autor da linha e uma coluna idêntica seria
código morto. As duas tabelas que já tinham `created_by` próprio (`client_activities`,
`financial_payments`) mantêm a coluna e o check existentes.

```sql
-- ===========================================================================
-- Seção 5 — team_id e ultima alteração nas 16 tabelas de negocio
-- ===========================================================================
do $$
declare
  v_tbl text;
begin
  foreach v_tbl in array array[
    'leads', 'lead_activities', 'lead_followups', 'lead_digital_checks',
    'clients', 'lead_client_links', 'contracts', 'projects', 'client_activities',
    'project_tasks', 'project_revisions',
    'expense_categories', 'contract_installments',
    'financial_payments', 'financial_payment_allocations', 'financial_expenses'
  ] loop
    execute format('alter table public.%I add column if not exists team_id uuid', v_tbl);
    execute format('alter table public.%I add column if not exists updated_by uuid', v_tbl);
  end loop;
end $$;
```

- [ ] **Step 3: Seção 6 — criação da equipe de cada dono existente e backfill**

```sql
-- ===========================================================================
-- Seção 6 — Migracao dos dados existentes: uma equipe por owner_id
-- ===========================================================================
do $$
declare
  v_owner record;
  v_team uuid;
begin
  for v_owner in
    select distinct owner_id from (
      select owner_id from public.leads
      union all select owner_id from public.lead_activities
      union all select owner_id from public.lead_followups
      union all select owner_id from public.lead_digital_checks
      union all select owner_id from public.clients
      union all select owner_id from public.lead_client_links
      union all select owner_id from public.contracts
      union all select owner_id from public.projects
      union all select owner_id from public.client_activities
      union all select owner_id from public.project_tasks
      union all select owner_id from public.project_revisions
      union all select owner_id from public.expense_categories
      union all select owner_id from public.contract_installments
      union all select owner_id from public.financial_payments
      union all select owner_id from public.financial_payment_allocations
      union all select owner_id from public.financial_expenses
    ) as owners
    where owner_id is not null
  loop
    if exists (select 1 from public.team_members as m where m.user_id = v_owner.owner_id) then
      continue;
    end if;
    insert into public.teams (name, founder_user_id)
    values (
      pg_catalog.coalesce(
        nullif(pg_catalog.btrim(pf.full_name), ''),
        pg_catalog.split_part(pg_catalog.lower(u.email), '@', 1),
        'Equipe'
      ) || ' — Equipe',
      v_owner.owner_id
    )
    returning id into v_team;
    insert into public.team_members (team_id, user_id, role)
      values (v_team, v_owner.owner_id, 'admin');
  end loop;
end $$;

do $$
declare
  v_tbl text;
begin
  foreach v_tbl in array array[
    'leads', 'lead_activities', 'lead_followups', 'lead_digital_checks',
    'clients', 'lead_client_links', 'contracts', 'projects', 'client_activities',
    'project_tasks', 'project_revisions',
    'expense_categories', 'contract_installments',
    'financial_payments', 'financial_payment_allocations', 'financial_expenses'
  ] loop
    execute format(
      'update public.%I as row set team_id = m.team_id '
      'from public.team_members as m where m.user_id = row.owner_id and row.team_id is null',
      v_tbl
    );
    execute format('create index if not exists %I on public.%I using btree (team_id)',
                   v_tbl || '_team_id_idx', v_tbl);
  end loop;
end $$;

-- Nenhum registro de negocio pode ficar fora de uma equipe.
do $$
declare
  v_tbl text;
  v_orphans bigint;
begin
  foreach v_tbl in array array[
    'leads', 'lead_activities', 'lead_followups', 'lead_digital_checks',
    'clients', 'lead_client_links', 'contracts', 'projects', 'client_activities',
    'project_tasks', 'project_revisions',
    'expense_categories', 'contract_installments',
    'financial_payments', 'financial_payment_allocations', 'financial_expenses'
  ] loop
    execute format('select count(*) from public.%I where team_id is null', v_tbl) into v_orphans;
    if v_orphans > 0 then
      raise exception 'Backfill incompleto: % rows sem team_id em public.%', v_orphans, v_tbl
        using errcode = 'P0001';
    end if;
    execute format('alter table public.%I alter column team_id set not null', v_tbl);
    execute format('alter table public.%I alter column team_id set default public.current_user_team_id()', v_tbl);
  end loop;
end $$;
```

`updated_by` fica **nulo** em todo dado anterior à equipe e não é backfillado: a UI resolve nulo
como "Autor anterior" (`UNKNOWN_AUTHOR_LABEL`, Task 1). Preencher com `owner_id` afirmaria uma
alteração que nunca aconteceu.

- [ ] **Step 3b: Seção 6.5 — re-keying das 22 FKs para `team_id` (19 compostas + 3 simples)**

Esta é a seção que a "regra de linhagem" da spec não permitia escrever e que o caso 12 do teste
comprova ser necessária. Ordem obrigatória: primeiro as chaves únicas de pai em `team_id` (6.5.1),
depois a FK da própria coluna de fronteira (6.5.2), depois o re-key das 19 FKs **compostas**
legadas (6.5.3) e das 3 FKs **simples** de filho de lead, que passam a compostas (6.5.4) — as 22
FKs da seção —, por último as duas auditorias: nenhuma composta pode continuar keyed por
`owner_id` (6.5.5) e nenhuma simples pode ligar duas tabelas de negócio (6.5.6). As chaves
`(owner_id, …)` existentes **permanecem** — os `insert`s das RPCs ainda listam `owner_id` e os
índices históricos continuam válidos.

```sql
-- ===========================================================================
-- Seção 6.5 — Integridade referencial composta passa a ser keyed por equipe
-- ===========================================================================
-- 6.5.1 Chaves únicas de pai em (team_id, ...) exigidas pelas 19 FKs.
-- [plano] As 19 sao as FKs COMPOSTAS legadas; as 3 FKs simples de filho de lead passam a
-- compostas em 6.5.4 (blocos abaixo), totalizando as 22 FKs da Seção 6.5.
alter table public.leads
  add constraint leads_team_id_id_key unique (team_id, id);
alter table public.clients
  add constraint clients_team_id_id_key unique (team_id, id);
alter table public.lead_client_links
  add constraint lead_client_links_team_id_id_key unique (team_id, id);
alter table public.contracts
  add constraint contracts_team_id_id_key unique (team_id, id),
  add constraint contracts_team_client_id_key unique (team_id, client_id, id);
alter table public.projects
  add constraint projects_team_id_id_key unique (team_id, id),
  add constraint projects_team_client_id_key unique (team_id, client_id, id);
alter table public.expense_categories
  add constraint expense_categories_team_id_id_key unique (team_id, id);
alter table public.contract_installments
  add constraint contract_installments_team_contract_id_key unique (team_id, contract_id, id);
alter table public.financial_payments
  add constraint financial_payments_team_contract_id_key unique (team_id, contract_id, id);

-- 6.5.2 FK da própria coluna de fronteira: equipe com dado não é apagável.
alter table public.leads
  add constraint leads_team_id_fk foreign key (team_id)
  references public.teams (id) on delete restrict;
alter table public.lead_activities
  add constraint lead_activities_team_id_fk foreign key (team_id)
  references public.teams (id) on delete restrict;
alter table public.lead_followups
  add constraint lead_followups_team_id_fk foreign key (team_id)
  references public.teams (id) on delete restrict;
alter table public.lead_digital_checks
  add constraint lead_digital_checks_team_id_fk foreign key (team_id)
  references public.teams (id) on delete restrict;
alter table public.clients
  add constraint clients_team_id_fk foreign key (team_id)
  references public.teams (id) on delete restrict;
alter table public.lead_client_links
  add constraint lead_client_links_team_id_fk foreign key (team_id)
  references public.teams (id) on delete restrict;
alter table public.contracts
  add constraint contracts_team_id_fk foreign key (team_id)
  references public.teams (id) on delete restrict;
alter table public.projects
  add constraint projects_team_id_fk foreign key (team_id)
  references public.teams (id) on delete restrict;
alter table public.client_activities
  add constraint client_activities_team_id_fk foreign key (team_id)
  references public.teams (id) on delete restrict;
alter table public.project_tasks
  add constraint project_tasks_team_id_fk foreign key (team_id)
  references public.teams (id) on delete restrict;
alter table public.project_revisions
  add constraint project_revisions_team_id_fk foreign key (team_id)
  references public.teams (id) on delete restrict;
alter table public.expense_categories
  add constraint expense_categories_team_id_fk foreign key (team_id)
  references public.teams (id) on delete restrict;
alter table public.contract_installments
  add constraint contract_installments_team_id_fk foreign key (team_id)
  references public.teams (id) on delete restrict;
alter table public.financial_payments
  add constraint financial_payments_team_id_fk foreign key (team_id)
  references public.teams (id) on delete restrict;
alter table public.financial_payment_allocations
  add constraint financial_payment_allocations_team_id_fk foreign key (team_id)
  references public.teams (id) on delete restrict;
alter table public.financial_expenses
  add constraint financial_expenses_team_id_fk foreign key (team_id)
  references public.teams (id) on delete restrict;

-- 6.5.3 Drop das 19 FKs keyed por owner e recriação keyed por equipe.
-- [plano] Sao as 19 compostas. As 3 simples (0002:106/190/224) nao caem neste loop e recebem
-- re-key proprio em 6.5.4; sem ele o C1 da revisao continua aberto (ver t13 do harness).
-- Casade igual à original em cada par (mantida de 0006/0008/0009):
-- cascade = lead_client_links.lead_id, client_activities.client_id,
--           project_tasks.project_id, project_revisions.project_id,
--           contract_installments.contract_id. Todo o resto é restrict.
alter table public.lead_client_links
  drop constraint lead_client_links_lead_owner_fk,
  add constraint lead_client_links_lead_team_fk foreign key (team_id, lead_id)
    references public.leads (team_id, id) on delete cascade;
alter table public.lead_client_links
  drop constraint lead_client_links_client_owner_fk,
  add constraint lead_client_links_client_team_fk foreign key (team_id, client_id)
    references public.clients (team_id, id) on delete restrict;
alter table public.contracts
  drop constraint contracts_client_owner_fk,
  add constraint contracts_client_team_fk foreign key (team_id, client_id)
    references public.clients (team_id, id) on delete restrict;
alter table public.contracts
  drop constraint contracts_source_link_owner_fk,
  add constraint contracts_source_link_team_fk foreign key (team_id, source_link_id)
    references public.lead_client_links (team_id, id) on delete restrict;
alter table public.projects
  drop constraint projects_contract_owner_fk,
  add constraint projects_contract_team_fk foreign key (team_id, client_id, contract_id)
    references public.contracts (team_id, client_id, id) on delete restrict;
alter table public.projects
  drop constraint projects_source_link_owner_fk,
  add constraint projects_source_link_team_fk foreign key (team_id, source_link_id)
    references public.lead_client_links (team_id, id) on delete restrict;
alter table public.client_activities
  drop constraint client_activities_client_owner_fk,
  add constraint client_activities_client_team_fk foreign key (team_id, client_id)
    references public.clients (team_id, id) on delete cascade;
alter table public.client_activities
  drop constraint client_activities_project_owner_fk,
  add constraint client_activities_project_team_fk foreign key (team_id, client_id, project_id)
    references public.projects (team_id, client_id, id) on delete restrict;
alter table public.client_activities
  drop constraint client_activities_contract_owner_fk,
  add constraint client_activities_contract_team_fk foreign key (team_id, client_id, contract_id)
    references public.contracts (team_id, client_id, id) on delete restrict;
alter table public.project_tasks
  drop constraint project_tasks_project_owner_fk,
  add constraint project_tasks_project_team_fk foreign key (team_id, project_id)
    references public.projects (team_id, id) on delete cascade;
alter table public.project_revisions
  drop constraint project_revisions_project_owner_fk,
  add constraint project_revisions_project_team_fk foreign key (team_id, project_id)
    references public.projects (team_id, id) on delete cascade;
alter table public.contract_installments
  drop constraint contract_installments_contract_owner_fk,
  add constraint contract_installments_contract_team_fk foreign key (team_id, contract_id)
    references public.contracts (team_id, id) on delete cascade;
alter table public.financial_payments
  drop constraint financial_payments_contract_owner_fk,
  add constraint financial_payments_contract_team_fk foreign key (team_id, contract_id)
    references public.contracts (team_id, id) on delete restrict;
alter table public.financial_payments
  drop constraint financial_payments_related_owner_fk,
  add constraint financial_payments_related_team_fk foreign key (team_id, contract_id, related_payment_id)
    references public.financial_payments (team_id, contract_id, id) on delete restrict;
alter table public.financial_payment_allocations
  drop constraint financial_payment_allocations_payment_owner_fk,
  add constraint financial_payment_allocations_payment_team_fk foreign key (team_id, contract_id, payment_id)
    references public.financial_payments (team_id, contract_id, id) on delete restrict;
alter table public.financial_payment_allocations
  drop constraint financial_payment_allocations_installment_owner_fk,
  add constraint financial_payment_allocations_installment_team_fk foreign key (team_id, contract_id, installment_id)
    references public.contract_installments (team_id, contract_id, id) on delete restrict;
alter table public.financial_expenses
  drop constraint financial_expenses_category_owner_fk,
  add constraint financial_expenses_category_team_fk foreign key (team_id, category_id)
    references public.expense_categories (team_id, id) on delete restrict;
alter table public.financial_expenses
  drop constraint financial_expenses_project_owner_fk,
  add constraint financial_expenses_project_team_fk foreign key (team_id, project_id)
    references public.projects (team_id, id) on delete restrict;
alter table public.financial_expenses
  drop constraint financial_expenses_contract_owner_fk,
  add constraint financial_expenses_contract_team_fk foreign key (team_id, contract_id)
    references public.contracts (team_id, id) on delete restrict;

-- 6.5.4 As tres FKs simples de filho de lead passam a compostas.
-- Estas sao as unicas tres FKs simples entre tabelas de negocio do repo (0002:106, 0002:190,
-- 0002:224). Antes da Seção 7 a garantia de que o filho apontava para um lead do chamador era
-- a policy `with check (... and public.owns_lead(lead_id))` (0002:127-134, 209-216, 237-244).
-- A Seção 7 derruba essas 12 policies (15 clauses de owns_lead: 0002:127,129,131,132,134 e as
-- mesmas cinco em 209-216 e 237-244) e repoe apenas is_team_member(team_id) sobre a propria
-- linha, que e sempre a equipe do chamador (default/trigger). Sem este re-key, um membro da
-- equipe B grava `lead_digital_checks (team_id = B, lead_id = lead da equipe A)`; a linha fica
-- invisivel para A e, como a tabela tem unique (lead_id, item) (0002:230), um membro legitimo
-- de A passa a receber 23505 ao salvar o proprio check. O cascade de 0002 esta preservado.
-- Os nomes das constraints sao os automaticos do inline references de 0002; nenhum migration
-- posterior as renomeou ou derrubou (grep de drop constraint / rename constraint em 0001-0010
-- so devolve lead_activities_type_check, em 0006:37).
-- NAO "corrigir" o unique: o unique (lead_id, item) de 0002:230 fica como esta. leads.id e
-- globalmente unico, entao unique (lead_id, item) ja e mais estrito que um hipotetico
-- unique (team_id, lead_id, item); trocar para a forma com team_id afrouxaria a garantia.
alter table public.lead_activities
  drop constraint lead_activities_lead_id_fkey,
  add constraint lead_activities_lead_team_fk foreign key (team_id, lead_id)
    references public.leads (team_id, id) on delete cascade;
alter table public.lead_followups
  drop constraint lead_followups_lead_id_fkey,
  add constraint lead_followups_lead_team_fk foreign key (team_id, lead_id)
    references public.leads (team_id, id) on delete cascade;
alter table public.lead_digital_checks
  drop constraint lead_digital_checks_lead_id_fkey,
  add constraint lead_digital_checks_lead_team_fk foreign key (team_id, lead_id)
    references public.leads (team_id, id) on delete cascade;

-- 6.5.5 Auditoria: nenhuma FK composta pode continuar keyed por owner_id.
do $$
declare
  v_row record;
begin
  for v_row in
    select con.conname, cls.relname as tablename,
           pg_catalog.pg_get_constraintdef(con.oid) as def
    from pg_catalog.pg_constraint as con
      join pg_catalog.pg_class as cls on cls.oid = con.conrelid
      join pg_catalog.pg_namespace as ns on ns.oid = cls.relnamespace
    where ns.nspname = 'public' and con.contype = 'f'
      and pg_catalog.pg_get_constraintdef(con.oid) ilike '%(owner_id,%'
  loop
    raise exception 'FK composta ainda keyed por owner: %.%', v_row.tablename, v_row.conname
      using errcode = 'P0001';
  end loop;
end $$;

-- 6.5.6 Auditoria: nenhuma FK entre tabelas de negocio pode continuar simples.
-- A auditoria acima so ve FKs compostas keyed por (owner_id, ...). Uma FK simples como
-- lead_activities_lead_id -> leads(id) nao e vista por ela, e era exatamente o C1 desta task.
-- FKs para public.teams (a coluna de fronteira) e para auth.users/public.profiles ficam fora
-- por definicao: seus pais nao estao na lista de tabelas de negocio.
-- O predicado array_length(conkey, 1) = 1 nao captura nenhuma das 22 FKs compostas re-keyadas
-- em 6.5.3 e 6.5.4 -- incluidas as duas de financial_payment_allocations (payment_id e
-- installment_id, cada uma com tres colunas em conkey) -- entao qualquer hit aqui e uma FK
-- simples entre tabela de negocio e tabela de negocio, ou seja: tenant ainda garantido so por
-- policy. A lista de 16 tabelas replica os arrays da Seção 6: a uniao de owner_ids
-- (0011:602-617), o do backfill (0011:650-654) e o do gate de orfaos (0011:686-690); o array
-- desta propria auditoria nao e um array nomeado -- esta inline nos dois `cls.relname in (...)`
-- abaixo.
do $$
declare
  v_row record;
begin
  for v_row in
    select cls.relname as tablename, con.conname,
           pg_catalog.pg_get_constraintdef(con.oid) as def
    from pg_catalog.pg_constraint as con
      join pg_catalog.pg_class as cls on cls.oid = con.conrelid
      join pg_catalog.pg_class as pcls on pcls.oid = con.confrelid
      join pg_catalog.pg_namespace as ns on ns.oid = cls.relnamespace
      join pg_catalog.pg_namespace as pns on pns.oid = pcls.relnamespace
    where ns.nspname = 'public' and pns.nspname = 'public'
      and con.contype = 'f'
      and array_length(con.conkey, 1) = 1
      and cls.relname in ('leads','lead_activities','lead_followups','lead_digital_checks',
        'clients','lead_client_links','contracts','projects','client_activities',
        'project_tasks','project_revisions','expense_categories','contract_installments',
        'financial_payments','financial_payment_allocations','financial_expenses')
      and pcls.relname in ('leads','lead_activities','lead_followups','lead_digital_checks',
        'clients','lead_client_links','contracts','projects','client_activities',
        'project_tasks','project_revisions','expense_categories','contract_installments',
        'financial_payments','financial_payment_allocations','financial_expenses')
  loop
    raise exception 'FK simples entre tabelas de negocio continua sem team_id: %.% (%)',
      v_row.tablename, v_row.conname, v_row.def
      using errcode = 'P0001';
  end loop;
end $$;
```

Por que o re-key nunca quebra os dados existentes: cada `owner_id` legado recebe uma equipe
própria na Seção 6, e toda FK composta `(owner_id, …)` já garantia pai e filho com o mesmo
`owner_id`. Logo pai e filho caem sempre na mesma `team_id`, e o `add constraint` de 6.5.3 valida
sem exceções. Se a asserção de 6.5.5 falhar em produção, a causa é dado órfão anterior — a
migration aborta e nada fica meio migrado (toda a Seção 5–8 roda na mesma transação da
aplicação).

Para as três FKs simples de 6.5.4 o argumento é diferente e precisa ficar explícito: a FK simples
`(lead_id) → leads(id)` **nunca** garantiu o mesmo dono — quem garantia era a policy
`owns_lead(lead_id)`, derrubada na Seção 7. Por isso o `add constraint (team_id, lead_id) →
leads (team_id, id)` de 6.5.4 é o primeiro ponto em que essa igualdade vira integridade do banco.
Se existir linha histórica com `team_id` de filho diferente do pai (só possível para escrita feita
como `postgres`/service role, porque o `owns_lead` impedia pelo RLS), o `add constraint` falha com
violação de FK e a migration aborta inteira — o conserto é corrigir o dado antes de reaplicar, não
remover o re-key. A auditoria de 6.5.6 existe para que nenhuma FK simples entre tabelas de negócio
sobreviva a esse swap: as três de filho de lead são as únicas candidatas, e depois de 6.5.4 o loop
de 6.5.6 não encontra nada.

- [ ] **Step 4: Seção 7 — swap de policies (owner → equipe) com auditoria de segurança**

```sql
-- ===========================================================================
-- Seção 7 — Policies por equipe nas tabelas de negocio
-- ===========================================================================
-- 7.1 Audita antes de derrubar: nenhuma policy fora do padrao owner pode existir.
do $$
declare
  v_row record;
begin
  for v_row in
    select tablename, policyname, qual, with_check, cmd
    from pg_catalog.pg_policies
    where schemaname = 'public'
      and tablename in (
        'leads', 'lead_activities', 'lead_followups', 'lead_digital_checks',
        'clients', 'lead_client_links', 'contracts', 'projects', 'client_activities',
        'project_tasks', 'project_revisions',
        'expense_categories', 'contract_installments',
        'financial_payments', 'financial_payment_allocations', 'financial_expenses'
      )
  loop
    if coalesce(v_row.qual, '') || coalesce(v_row.with_check, '')
       not ilike '%owner_id%'
       and coalesce(v_row.qual, '') || coalesce(v_row.with_check, '')
           not ilike '%owns_lead%'
       and coalesce(v_row.qual, '') || coalesce(v_row.with_check, '')
           not ilike '%team_id%' then
      raise exception 'Policy inesperada % on %: "%". Auditar manualmente antes de aplicar 0011.',
        v_row.policyname, v_row.tablename, coalesce(v_row.qual, v_row.with_check, '')
        using errcode = 'P0001';
    end if;
    execute format('drop policy %I on public.%I', v_row.policyname, v_row.tablename);
  end loop;
end $$;

-- 7.2 Recria as policies pelo critério de equipe.
do $$
declare
  v_row record;
begin
  for v_row in
    select * from (values
      ('leads', 'select,insert,update,delete'),
      ('lead_activities', 'select,insert,update,delete'),
      ('lead_followups', 'select,insert,update,delete'),
      ('lead_digital_checks', 'select,insert,update,delete'),
      ('clients', 'select'),
      ('lead_client_links', 'select'),
      ('contracts', 'select'),
      ('projects', 'select'),
      ('client_activities', 'select'),
      ('project_tasks', 'select,insert,update,delete'),
      ('project_revisions', 'select,insert,update'),
      ('expense_categories', 'select'),
      ('contract_installments', 'select'),
      ('financial_payments', 'select'),
      ('financial_payment_allocations', 'select'),
      ('financial_expenses', 'select')
    ) as t(tbl, ops)
  loop
    if pg_catalog.position('select' in v_row.ops) > 0 then
      execute format(
        'drop policy if exists %I on public.%I', v_row.tbl || '_team_select', v_row.tbl);
      execute format(
        'create policy %I on public.%I for select to authenticated '
        'using (public.is_team_member(team_id))',
        v_row.tbl || '_team_select', v_row.tbl);
    end if;
    if pg_catalog.position('insert' in v_row.ops) > 0 then
      execute format(
        'drop policy if exists %I on public.%I', v_row.tbl || '_team_insert', v_row.tbl);
      execute format(
        'create policy %I on public.%I for insert to authenticated '
        'with check (public.is_team_member(team_id) and public.is_team_member_of(team_id, owner_id))',
        v_row.tbl || '_team_insert', v_row.tbl);
    end if;
    if pg_catalog.position('update' in v_row.ops) > 0 then
      execute format(
        'drop policy if exists %I on public.%I', v_row.tbl || '_team_update', v_row.tbl);
      execute format(
        'create policy %I on public.%I for update to authenticated '
        'using (public.is_team_member(team_id)) '
        'with check (public.is_team_member(team_id))',
        v_row.tbl || '_team_update', v_row.tbl);
    end if;
    if pg_catalog.position('delete' in v_row.ops) > 0 then
      execute format(
        'drop policy if exists %I on public.%I', v_row.tbl || '_team_delete', v_row.tbl);
      execute format(
        'create policy %I on public.%I for delete to authenticated '
        'using (public.is_team_member(team_id))',
        v_row.tbl || '_team_delete', v_row.tbl);
    end if;
  end loop;
end $$;

-- 7.3 `public.owns_lead` deixa de ser porta de entrada: revogar execução.
revoke all on function public.owns_lead(uuid) from public, anon, authenticated;
```

A segunda cláusula existe **só no ramo INSERT**: é nela que `owner_id` é valor de entrada que ninguém
conferiria. No UPDATE o `owner_id` testado é sempre o da própria linha — ou já passou por este WCO, ou
veio do backfill da Seção 6, que carimba `team_id = m.team_id where m.user_id = row.owner_id` — e o
`guard_team_immutable` da Seção 8 impede trocar de autor. Acrescentar a cláusula ao update custaria um
lookup em `team_members` por escrita **sem barrar nada de novo**, e teria dois efeitos ruins: passaria a
impedir a edição de linhas cujo autor não é mais da equipe (hipótese que não existe neste WP — remover
membro não está implementado; ver `0011:1003-1015`) e tiraria do `t9` a assinatura dele, já que o mesmo
42501 poderia vir do guard ou da policy. Não confundir com o audit trail: `with check` de UPDATE vale
para a linha nova da tabela que está sendo atualizada, então o insert de `lead_activities` que
`log_lead_status_change` faz é governado pelo WCO de **INSERT** daquela tabela, não pelo de UPDATE em
`leads` — é por isso que o `t8` asserta a linha de auditoria e não uma cláusula de update.
O ponto único de entrada é o insert: quem entra, entra com autor da equipe; quem edita, não troca de autor.

- [ ] **Step 5: Seção 8 — triggers de carimbo e imutabilidade**

Nomes com prefixo ordinal porque o PostgreSQL dispara triggers `BEFORE` do mesmo momento em **ordem alfabética**; o carimbo precisa rodar antes de qualquer validação que dependa de `team_id`.

O segundo `if` do carimbo (o `raise` com `42501`) é o que decide o contrato de erro da escrita direta sem
equipe, e não um chute sobre o plano de execução: um trigger `BEFORE` roda **antes** do check de `NOT NULL` e
**antes** do `WITH CHECK` da policy (ordem documentada do PostgreSQL), então quem grava sem equipe passa a
receber a frase humana em vez de um 23502 cru ou do genérico de RLS — a ordem saiu do contrato porque deixou
de depender de qual porta fecha primeiro. A frase é byte-idêntica às levantadas na Seção 9 e `src/lib/db.ts`
já tem `'Equipe não ativa'` em `PASSTHROUGH_MARKERS`, então nenhuma mudança em `src/` é necessária. O ramo só
é alcançável depois da Seção 6 (`set not null` + `default current_user_team_id()`) para quem realmente não
tem equipe. Medido na migration: corpo com o raise em `0011:1152-1163` (o segundo `if` em `0011:1157-1159`,
nota do contrato em `0011:1141-1146`).

```sql
-- ===========================================================================
-- Seção 8 — Carimbo de equipe, última alteração e imutabilidade
-- ===========================================================================
create or replace function public.stamp_team_columns()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.team_id is null then
    new.team_id := public.current_user_team_id();
  end if;
  if new.team_id is null then
    raise exception 'Equipe não ativa: crie sua equipe ou aceite um convite.' using errcode = '42501';
  end if;
  new.updated_by := auth.uid();
  return new;
end;
$$;

create or replace function public.guard_team_immutable()
returns trigger
language plpgsql
security invoker
set search_path = ''
as $$
begin
  if new.team_id is distinct from old.team_id then
    raise exception 'Equipe não pode ser alterada.' using errcode = '42501';
  end if;
  if new.owner_id is distinct from old.owner_id then
    raise exception 'O autor da linha não pode ser alterado.' using errcode = '42501';
  end if;
  return new;
end;
$$;

revoke all on function public.stamp_team_columns() from public, anon;
revoke all on function public.guard_team_immutable() from public, anon;

do $$
declare
  v_tbl text;
begin
  foreach v_tbl in array array[
    'leads', 'lead_activities', 'lead_followups', 'lead_digital_checks',
    'clients', 'lead_client_links', 'contracts', 'projects', 'client_activities',
    'project_tasks', 'project_revisions',
    'expense_categories', 'contract_installments',
    'financial_payments', 'financial_payment_allocations', 'financial_expenses'
  ] loop
    execute format('drop trigger if exists %I on public.%I', v_tbl || '_00_stamp_team', v_tbl);
    execute format(
      'create trigger %I before insert or update on public.%I '
      'for each row execute function public.stamp_team_columns()',
      v_tbl || '_00_stamp_team', v_tbl);
    execute format('drop trigger if exists %I on public.%I', v_tbl || '_01_guard_team', v_tbl);
    execute format(
      'create trigger %I before update on public.%I '
      'for each row execute function public.guard_team_immutable()',
      v_tbl || '_01_guard_team', v_tbl);
  end loop;
end $$;
```

- [ ] **Step 6: Índices de consulta por equipe (espelhos dos índices de dono)**

```sql
create index if not exists leads_team_status_idx on public.leads (team_id, status);
create index if not exists leads_team_created_idx on public.leads (team_id, created_at desc);
create index if not exists leads_team_next_contact_idx on public.leads (team_id, next_contact_at);
create index if not exists lead_activities_team_lead_idx on public.lead_activities (team_id, lead_id, created_at desc);
create index if not exists lead_followups_team_lead_idx on public.lead_followups (team_id, lead_id);
create index if not exists lead_followups_team_due_idx on public.lead_followups (team_id, status, due_at);
create index if not exists clients_team_name_idx on public.clients (team_id, pg_catalog.lower(name));
create index if not exists contracts_team_client_idx on public.contracts (team_id, client_id);
create index if not exists contracts_team_status_idx on public.contracts (team_id, status);
create index if not exists projects_team_client_idx on public.projects (team_id, client_id);
create index if not exists projects_team_status_idx on public.projects (team_id, status);
create index if not exists project_tasks_team_project_idx on public.project_tasks (team_id, project_id);
create index if not exists client_activities_team_client_idx on public.client_activities (team_id, client_id, created_at desc);
create index if not exists financial_expenses_team_date_idx on public.financial_expenses (team_id, expense_date);
create index if not exists financial_payments_team_date_idx on public.financial_payments (team_id, received_at desc);
create index if not exists expense_categories_team_active_idx on public.expense_categories (team_id, lower(name)) where archived_at is null;
```

Nomes de coluna verificados nas migrations de origem: `financial_expenses.expense_date`
(0009:101), `financial_payments.received_at` (0009:48) e `expense_categories.archived_at`
(usado em 0009:1120) — os índices acima espelham `financial_expenses_owner_due_idx`,
`financial_payments_owner_*` e `expense_categories_owner_name_key` no critério de equipe.

- [ ] **Step 7: Rodar o gate documental e commit (após autorização + aplicação remota da Seção 5-8)**

```bash
grep -c "create policy %I on public.%I" supabase/migrations/0011_etapa3_teams.sql
awk '/from \(values/,/as t\(tbl, ops\)/' supabase/migrations/0011_etapa3_teams.sql | grep "^      ('" | grep -o "select\|insert\|update\|delete" | wc -l
grep -n "create policy" supabase/migrations/0002_etapa2.sql supabase/migrations/0006_etapa3_clients.sql supabase/migrations/0008_etapa3_projects.sql supabase/migrations/0009_etapa3_finance.sql | grep -vc "settings_"
grep -c "_team_select\|_team_insert\|_team_update\|_team_delete" supabase/migrations/0011_etapa3_teams.sql
npm test && npm run build && npm run lint
git add supabase/migrations/0011_etapa3_teams.sql supabase/tests/etapa3_teams.sql
git commit -m "feat: migrar isolamento de dados para equipe no schema"
```

Expected: **4** ramos de `create policy` no loop de 7.2; matriz de **33** operações
(select 16 + insert 6 + update 6 + delete 5); **33** policies legadas nas tabelas de negócio.
Paridade 33↔33 contra o inventário `0002:74-77,126-133,208-215,236-243` (16), `0006:227-231` (5),
`0008:60-67` (7), `0009:162-170` (5). O último grep devolve **14** e está aqui só como registro da
contagem que este gate costumava exigir.

**Por que o `Expected: contagem ≥ 39` foi abandonado.** O gate antigo contava ocorrências literais
de `_team_select|_team_insert|_team_update|_team_delete` e exigia ≥ 39, presumindo quatro nomes por
tabela escritos à mão. A Seção 7.2 gera as policies por loop sobre a matriz `(tbl, ops)`: cada nome
aparece uma única vez dentro do ramo correspondente (`format('%I', v_row.tbl || '_team_select')`),
8 ocorrências no loop + 6 das tabelas de equipe da Seção 3 = **14** no arquivo. A contagem era
incompatível com a implementação por construção — e a implementação é a desejada (menos repetição,
mesma matriz). A evidência passa a ser a paridade 33↔33 acima, verificável nas duas pontas: o
inventário legado e os tokens de operação da matriz geradora. A auditoria de que **nenhuma** policy
com `owner_id` sobrevive ao fim da migration é da **Task 6** (dona do `commit;` e do gate final):
7.1 audita só no instante em que roda, e as Tasks 5 e 6 ainda criam policies depois dele.

---

---

### Task 5: Seção 9, 9.1 e 10 — reescrita das 26 RPCs de negócio, das 3 triggers de 0008 e dos joins de relatório

**Files:**
- Modify: `supabase/migrations/0011_etapa3_teams.sql` (acrescentar Seção 9, Seção 9.1 e Seção 10)
- Modify: `supabase/tests/etapa3_teams.sql` (acrescentar casos 14 a 18 — a numeração original
  13-17 subiu uma casa porque o `savepoint t13` do harness é o caso de fechamento do C1, anexado
  pela Task 4; os blocos abaixo já estão renumerados)

**Interfaces:**
- Consumes: `team_id uuid not null default public.current_user_team_id()` nas 16 tabelas (Task 4).
- Produces: as 26 RPCs de `0006`/`0008`/`0009` com fronteira de equipe, com **assinatura inalterada**
  (exceto `resolve_expense_client_id`), e as 5 views + os joins de `0010` re-keyados. A UI não muda
  nenhum nome de RPC. Mensagem de erro nova: `Equipe não ativa: crie sua equipe ou aceite um convite.`
  (SQLSTATE `42501`) — a Task 7 a traduz.

**Por que essa task existe.** As RPCs são `security definer`, então a RLS não as protege: cada uma
filtra com `owner_id = v_owner`. Sem a reescrita, o membro 2 vê `0 registros` em todas as telas e a
conversão de um lead do irmão falha com "Lead não encontrado".

**Inventário verificado (obtido por `grep -c` em 2026-11-30):**

| Forma no SQL | Arquivos inteiros | Só o código vivo (26 funções) | Regra |
| --- | --- | --- | --- |
| `owner_id = v_owner` | 103 | **91** | → `team_id = v_team` |
| `v_owner::text` (todos dentro de `hashtextextended(`) | 24 | **21** | → `v_team::text` |
| `<a>.owner_id = <b>.owner_id` (join entre tabelas) | 3 | 3 | → `<a>.team_id = <b>.team_id` |
| `owner_id = old.owner_id` / `owner_id = new.owner_id` | 2 / 3 | 2 / 3 | → `team_id = old.team_id` / `new.team_id` |
| `p_owner` em `resolve_expense_client_id` | 2 usos + assinatura | idem | → `p_team` (exige `drop function`) |
| `on conflict (owner_id, …)` | **0** | **0** | nada a fazer — os conflitos são `(creation_key)` (`0006:338`, `0009:242`), `(idempotency_key)` (`0009:921`) e um `on conflict do nothing` **sem cláusula de inferência** (`0009:1024`, dentro de `create_expense_category`), que nenhuma re-key afeta |

A coluna "arquivos inteiros" e a "só o código vivo" diferem por 12 predicados e 3 hashes por um
motivo que o gate precisa conhecer: `update_client` é redefinido três vezes (`0006:523`,
`0008:296`, `0009:533`) e **só a versão de `0009` é a vigente**. Os corpos mortos carregam
6 `owner_id = v_owner` + 1 `v_owner::text` em `0006:523-638` e 6 + 2 em `0008:296-417` — 12 e 3,
respectivamente. A extração do Step 3 é feita por nome dentro de um arquivo específico
(`extract 0006_etapa3_clients.sql …` só puxa as quatro funções listadas, e `update_client` é pedido
a `0009`), então os dois corpos mortos **não** entram no bruto: 103 − 12 = 91 e 24 − 3 = 21 são os
alvos reais do arquivo derivado. Usar 103/24 como Expected é pedir um número inatingível — e um
implementador que "fechar" a diferença re-keyando algo a mais está introduzindo predicado de
equipe em código morto, não corrigindo a task. Quem contar o arquivo de destino (`0011`) tem ainda
de somar os 6 `team_id = v_team` que já vinham das RPCs de equipe da Task 3 (`0011:288`, `309`,
`348`, `364`, `375`, `421`): **91 + 6 = 97**, e `v_team::text` continua 21 (as Seções 9.1 e 10 não
têm `hashtextextended`).

Fonte autorizada por RPC (26 funções; `update_client` é redefinido 3× ao longo das migrations e a
versão de `0009` é a vigente):

| Arquivo | Funções |
| --- | --- |
| `0006_etapa3_clients.sql` | `guard_converted_lead_financials`, `convert_lead_to_client`, `create_client`, `archive_client` |
| `0008_etapa3_projects.sql` | `create_project`, `update_project`, `set_project_status`, `deliver_project`, `lock_project_task_mutations`, `reorder_project_tasks` |
| `0009_etapa3_finance.sql` | `update_client`, `create_contract`, `replace_contract_installments`, `adjust_contract`, `cancel_contract`, `record_payment`, `resolve_expense_client_id`, `create_expense_category`, `archive_expense_category`, `create_expense`, `update_expense`, `pay_expense`, `cancel_expense`, `get_financial_summary`, `get_cash_flow`, `get_expense_category_totals` |

- [ ] **Step 1: Escrever os testes RED (casos 14 a 18)**

Acrescentar ao fim de `supabase/tests/etapa3_teams.sql`, antes do `rollback;` final, seguindo o
padrão de savepoint dos casos 7-13 da Task 4 (o `t13` já existe no arquivo e fica antes dos
casos vermelhos `t10`/`t12`).

```sql
-- Caso 14: membro 2 edita cliente do membro 1 (update_client é definer e filtrava por owner)
savepoint t14;
set local role authenticated;
select set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000001', true);
do $$
declare v_invite jsonb; v_lead uuid; v_res jsonb; v_client uuid;
begin
  perform public.create_own_team('Ber Studio');
  v_invite := public.create_team_invite('membro2@test.ber');
  insert into public.leads (name, phone) values ('Barbearia Norte', '5521988880000')
    returning id into v_lead;
  v_res := public.convert_lead_to_client(v_lead, 'Site institucional', 1800, current_date);
  v_client := (v_res ->> 'client_id')::uuid;
  perform set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000002', true);
  perform public.accept_team_invite(v_invite ->> 'token');
  v_res := public.update_client(v_client, jsonb_build_object('notes', 'Negociado pelo irmão'));
  -- update_client devolve jsonb_build_object('client', …, 'contract', …) (0009:698)
  if (v_res -> 'client' ->> 'notes') is distinct from 'Negociado pelo irmão' then
    raise exception 'Caso 14 falhou: update_client do membro 2 não persistiu';
  end if;
  if (select owner_id from public.clients where id = v_client)
     is distinct from 'a0000000-0000-4000-8000-000000000001'::uuid then
    raise exception 'Caso 14 falhou: update_client reatribuiu o autor da linha';
  end if;
  if (select updated_by from public.clients where id = v_client)
     is distinct from 'a0000000-0000-4000-8000-000000000002'::uuid then
    raise exception 'Caso 14 falhou: updated_by não registrou o membro 2';
  end if;
end $$;
reset role;
rollback to savepoint t14;

-- Caso 15: membro 2 grava recebimento no contrato do membro 1 e a view financeira vê o dinheiro.
-- Antes do re-key, report_financial_entries fazia
--   join contracts ct on ct.id = p.contract_id and ct.owner_id = p.owner_id
-- com INNER JOIN: o recibo do membro 2 simplesmente desaparecia do relatório.
savepoint t15;
set local role authenticated;
select set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000001', true);
do $$
declare v_invite jsonb; v_lead uuid; v_res jsonb; v_client uuid; v_contract uuid; v_payment jsonb;
begin
  perform public.create_own_team('Ber Studio');
  v_invite := public.create_team_invite('membro2@test.ber');
  insert into public.leads (name, phone, niche, city)
    values ('Barbearia Sul', '5521977770000', 'barbearia', 'Rio de Janeiro')
    returning id into v_lead;
  v_res := public.convert_lead_to_client(v_lead, 'Landing page', 900, current_date);
  v_client := (v_res ->> 'client_id')::uuid;
  v_contract := (v_res ->> 'contract_id')::uuid;
  perform set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000002', true);
  perform public.accept_team_invite(v_invite ->> 'token');
  v_payment := public.record_payment(jsonb_build_object(
    'contract_id', v_contract, 'type', 'receipt', 'amount', '900.00',
    'received_at', to_char(now(), 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
    'idempotency_key', gen_random_uuid()
  ));
  if not exists (
    select 1 from public.report_financial_entries f
    where f.kind = 'receipt' and f.entry_id = (v_payment ->> 'id')::uuid and f.amount = 900
  ) then
    raise exception 'Caso 15 falhou: recibo de outro autor sumiu do relatório por join em owner_id';
  end if;
  if (select cd.niche from public.report_client_dimensions cd where cd.client_id = v_client)
     is distinct from 'barbearia' then
    raise exception 'Caso 15 falhou: dimensions do cliente de autor diferente se perdeu';
  end if;
end $$;
reset role;
rollback to savepoint t15;

-- Caso 16: RPC financeira do membro 2 sobre pai do membro 1 (o cenário que derrubou a linhagem)
savepoint t16;
set local role authenticated;
select set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000001', true);
do $$
declare v_invite jsonb; v_lead uuid; v_res jsonb; v_contract uuid; v_category uuid; v_expense jsonb;
begin
  perform public.create_own_team('Ber Studio');
  v_invite := public.create_team_invite('membro2@test.ber');
  insert into public.leads (name, phone) values ('Petshop Leste', '5521966660000')
    returning id into v_lead;
  v_contract := (public.convert_lead_to_client(v_lead, 'Sistema', 3000, current_date)
                 ->> 'contract_id')::uuid;
  perform set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000002', true);
  perform public.accept_team_invite(v_invite ->> 'token');
  v_category := (public.create_expense_category('Hospedagem') ->> 'id')::uuid;
  v_expense := public.create_expense(jsonb_build_object(
    'description', 'Hospedagem do site do petshop', 'amount', '60.00',
    'expense_date', current_date, 'category_id', v_category, 'contract_id', v_contract
  ));
  if not exists (
    select 1 from public.report_financial_entries f
    where f.kind = 'expense' and f.entry_id = (v_expense ->> 'id')::uuid
      and f.contract_id = v_contract and f.category_name = 'Hospedagem'
  ) then
    raise exception 'Caso 16 falhou: despesa de outro autor não chegou ao consolidado';
  end if;
end $$;
reset role;
rollback to savepoint t16;

-- Caso 17: membro 2 cria tarefa no projeto do membro 1. Tasks não têm RPC: o caminho
-- é INSERT direto pela RLS + o trigger de statement lock_project_task_mutations (0008:722).
savepoint t17;
set local role authenticated;
select set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000001', true);
do $$
declare v_invite jsonb; v_lead uuid; v_res jsonb; v_project uuid; v_task uuid;
begin
  perform public.create_own_team('Ber Studio');
  v_invite := public.create_team_invite('membro2@test.ber');
  insert into public.leads (name, phone) values ('Clinica Oeste', '5521955550000')
    returning id into v_lead;
  v_res := public.convert_lead_to_client(v_lead, 'Site + SEO', 4200, current_date);
  v_project := (v_res ->> 'project_id')::uuid;
  perform set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000002', true);
  perform public.accept_team_invite(v_invite ->> 'token');
  insert into public.project_tasks (project_id, title)
    values (v_project, 'Entregar cores finais')
    returning id into v_task;
  if (select team_id from public.project_tasks where id = v_task)
     is distinct from (select team_id from public.projects where id = v_project) then
    raise exception 'Caso 17 falhou: tarefa nasceu em outra equipe';
  end if;
  if (select owner_id from public.project_tasks where id = v_task)
     is distinct from 'a0000000-0000-4000-8000-000000000002'::uuid then
    raise exception 'Caso 17 falhou: o autor da tarefa não é quem inseriu';
  end if;
  perform public.reorder_project_tasks(v_project, array[v_task]);
end $$;
reset role;
rollback to savepoint t17;

-- Caso 18: usuário autenticado sem equipe recebe a mensagem de equipe inativa, não um erro opaco
savepoint t18;
insert into public.auth_users_seed_probe (id) values ('a0000000-0000-4000-8000-000000000009');
set local role authenticated;
select set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000009', true);
do $$
begin
  begin
    perform public.create_client(jsonb_build_object('name', 'Cliente sem equipe'));
    raise exception 'Caso 18 falhou: create_client deveria ter bloqueado sem equipe';
  exception when insufficient_privilege then
    if sqlerrm not like 'Equipe não ativa%' then
      raise exception 'Caso 18 falhou: mensagem inesperada "%"', sqlerrm;
    end if;
  end;
end $$;
reset role;
rollback to savepoint t18;
```

O `insert into public.auth_users_seed_probe` reutiliza o mesmo truque dos casos 1-6: o harness da
Task 3 já cria um `auth_users` sintético para os três UUIDs; reutilize essa helper para o nono
UUID em vez de inserir em `auth.users` diretamente. Se a Task 3 nomeou a helper de outra forma,
ajuste este caso para o nome real — o requisito é só existir um usuário sem `team_members`.

- [ ] **Step 2: Rodar o harness e confirmar que os casos 14-18 falham**

```bash
psql "$SUPABASE_DB_URL" -f supabase/tests/etapa3_teams.sql > .superpowers/sdd/2026-11-30-etapa3-equipe-colaboracao/t5-harness.log 2>&1; echo "harness exit=$?"
grep -a "ERROR" .superpowers/sdd/2026-11-30-etapa3-equipe-colaboracao/t5-harness.log
```

Não pipe o `psql` para `tail`: num pipe o `echo "exit=$?"` devolve o código do `tail`, não o do
`psql`, e as 30 últimas linhas cortam justamente o primeiro erro — que é o único que o caso RED
precisa mostrar. Redirecione para log e leia com `grep -a`.

Expected: `ERROR: Caso 14 falhou: update_client do membro 2 não persistiu` (e 15/16/17/18
falham na mesma razão). Se o ambiente local não tem PostgreSQL sem Docker, registre a
execução como pendente do gate remoto autorizado — como nas Tasks 3 e 4 — mas **não**
marque a task como verificada.

- [ ] **Step 3: Gerar o esqueleto da Seção 9 por derivação mecânica**

Não reescrever 1.450 linhas à mão. Extrair cada função do arquivo autorizado, aplicar as 6
transformações e revisar o resultado. O script é descartável (`/tmp`), o que entra na migration é
a saída revisada.

```bash
: > /tmp/wp4_rpcs_raw.sql
extract() { sed -n "/^create or replace function public\.$2(/,/^\$\$;$/p" "supabase/migrations/${1%.sql}.sql" >> /tmp/wp4_rpcs_raw.sql; }
for fn in guard_converted_lead_financials convert_lead_to_client create_client archive_client; do
  extract 0006_etapa3_clients.sql "$fn"; done
for fn in create_project update_project set_project_status deliver_project lock_project_task_mutations reorder_project_tasks; do
  extract 0008_etapa3_projects.sql "$fn"; done
for fn in update_client create_contract replace_contract_installments adjust_contract cancel_contract \
          record_payment resolve_expense_client_id create_expense_category archive_expense_category \
          create_expense update_expense pay_expense cancel_expense \
          get_financial_summary get_cash_flow get_expense_category_totals; do
  extract 0009_etapa3_finance.sql "$fn"; done
grep -c '^create or replace function public\.' /tmp/wp4_rpcs_raw.sql
```

Expected: `26`. Qualquer outro número significa que um nome de função está errado — corrigir a
lista antes de continuar. O `${1%.sql}` existe porque as chamadas abaixo passam o nome **com** a
extensão (`extract 0006_etapa3_clients.sql "$fn"`); um segundo `.sql` montaria um caminho
inexistente e o `sed` devolveria zero linhas sem erro — `raw_functions=0` é esse bug, não uma
lista errada. Conferir também `wc -l /tmp/wp4_rpcs_raw.sql` ≈ 2.069 linhas.

```bash
sed -E \
  -e 's/\b([a-z_]+)\.owner_id = ([a-z_]+)\.owner_id\b/\1.team_id = \2.team_id/g' \
  -e 's/\bowner_id = (old|new)\.owner_id\b/team_id = \1.team_id/g' \
  -e 's/\bowner_id = v_owner\b/team_id = v_team/g' \
  -e 's/\bv_owner::text\b/v_team::text/g' \
  -e 's/(  v_owner uuid := auth\.uid\(\);)/\1\n  v_team uuid := public.current_user_team_id();/' \
  -e "s/(  if v_owner is null then raise exception 'Sessão autenticada necessária.' using errcode = '42501'; end if;)/\1\n  if v_team is null then raise exception 'Equipe não ativa: crie sua equipe ou aceite um convite.' using errcode = '42501'; end if;/" \
  /tmp/wp4_rpcs_raw.sql > /tmp/wp4_rpcs_team.sql

grep -c 'team_id = v_team' /tmp/wp4_rpcs_team.sql
grep -c 'v_team::text' /tmp/wp4_rpcs_team.sql
grep -c 'Equipe não ativa' /tmp/wp4_rpcs_team.sql
grep -n 'owner_id = v_owner\|v_owner::text' /tmp/wp4_rpcs_team.sql
```

Expected: `91`, `21`, `18`, e a última busca **vazia**. Os dois primeiros números vêm da subtração
dos corpos mortos do inventário acima (103 − 12 e 24 − 3); `18` são os guards de sessão que
ganharam o guard de equipe, e os 8 restantes não declaram `v_owner` no padrão exato (trigger,
guard multi-linha, ou `return null`) e são tratados no Step 4. As regras têm essa ordem porque
`p.owner_id = old.owner_id` precisa casar na regra de join (com alias dos dois lados) antes da
regra de trigger; invertê-las produziria `p.owner_id = old.team_id`.

- [ ] **Step 4: Corrigir à mão as 6 exceções que o sed não cobre**

1. **`guard_converted_lead_financials`** não declara `v_owner` (é trigger `security definer`), então o
   sed só trocou os joins. Conferir linha a linha: `where lead_id = old.id and owner_id = old.owner_id`
   deve virar `where lead_id = old.id and team_id = old.team_id`, e o mesmo para cada `clients`,
   `contracts`, `projects` consultado. É a guarda que impede desfazer a conversão de um lead já
   convertido por outro membro.
2. **`resolve_expense_client_id`** muda de assinatura (`p_owner uuid` → `p_team uuid`), e
   `create or replace function` não permite mudar argumentos. Acrescentar **antes** da definição:

```sql
drop function if exists public.resolve_expense_client_id(uuid, uuid, uuid);
create function public.resolve_expense_client_id(p_team uuid, p_project_id uuid, p_contract_id uuid)
```

   e no corpo, `where ... owner_id = p_owner` → `where ... team_id = p_team` (são **dois** usos no
   corpo: `0009:990` o contrato e `0009:996` o projeto). Os chamadores são **quatro funções, quatro
   call sites**: `create_expense` (`0009:1093`), `update_expense` (`0009:1193`), `pay_expense`
   (`0009:1325`) e `cancel_expense` (`0009:1366`). A linha `0009:1384` **não** é chamada — é o
   `revoke all on function public.resolve_expense_client_id(uuid, uuid, uuid)` que vem logo depois
   de `cancel_expense`; contá-la como call site produziria um gate de `5` inatingível. O sed **não**
   troca o argumento (ele só toca `owner_id = v_owner`), então trocar
   `resolve_expense_client_id(v_owner, …)` por `(v_team, …)` é manual nos quatro:

```bash
grep -n 'resolve_expense_client_id(v_owner' /tmp/wp4_rpcs_team.sql
```

Expected: **4** linhas, e zero depois da troca (`grep -c 'resolve_expense_client_id(v_team' ` = `4`).
   Reaplicar o controle de acesso com o par de novos argumentos:

```sql
revoke all on function public.resolve_expense_client_id(uuid, uuid, uuid) from public, anon, authenticated;
```

   (é função auxiliar chamada por outras `security definer`; não deve ser executável do cliente, e por isso o
   `revoke` acima fica **sem re-grant de propósito**. Os quatro chamadores — `create_expense` (`0009:1093`),
   `update_expense` (`0009:1193`), `pay_expense` (`0009:1325`) e `cancel_expense` (`0009:1366`) — são `security
   definer` e resolvem o EXECUTE pelo papel do definer, não pelo do cliente: sem grant nenhum dos quatro perde
   acesso. Re-grant reabriria oráculo de pertinência, porque a função é `security definer` e lê
   `contracts`/`projects` furando a RLS, filtrada apenas pelo `p_team` recebido e sem conferir `p_team` contra
   `current_user_team_id()` — nas mãos de um membro viraria vazamento de `client_id` de equipe alheia.
   Precedente: `0009:1384` revoga `public, anon, authenticated` e não re-grant, e assim os mesmos quatro
   chamadores funcionam desde o WP3. Espelho exato de `0011:2768-2780`.)
3. **Os 5 guards multi-linha** e o **1 `return null`** não são tocados pelo sed. São exatamente:
   `0006:268` (`convert_lead_to_client`), `0006:428` (`create_client`), `0006:651`
   (`archive_client`), `0009:558` (`update_client`), `0009:1638` (`get_expense_category_totals`) e
   `0008:713` (`lock_project_task_mutations`). Inserir manualmente o `if v_team is null …` logo após
   o `end if;` do guard de sessão nos cinco primeiros; no último (`lock_project_task_mutations`, que
   retorna `null` sem equipe), trocar por `if v_owner is null or v_team is null then return null;
   end if;` — `v_team` já está declarado e inicializado no bloco `declare` dessa função, então a
   forma curta evita a segunda chamada e não deixa as duas fontes divergirem na mesma frase. Sem
   equipe não há lock a tomar, e o `null` já é o sinal de "nada
   travável" para o chamador. A contagem fecha em `18 + 5 = 23` mensagens: as 26 funções menos
   `guard_converted_lead_financials` (trigger, sem sessão), `resolve_expense_client_id` (auxiliar,
   chamada por outras definer) e `lock_project_task_mutations` (o `return null`). Duas linhas que
   uma versão anterior deste plano listava — `0006:543` e `0008:316` — **não** entram: são o guard de
   sessão das duas redefinições mortas de `update_client`, o mesmo corpo morto que explica o
   91/103 e o 21/24 acima.
4. **`hashtextextended`**: os 21 `v_owner::text` vivos são todos chaves de advisory lock, então a
   substituição por `v_team::text` está correta, mas a semântica muda de "serialize por autor" para
   "serialize por equipe". Isso é **intencional** e desejável: parcelas de um contrato da equipe
   precisam de serialização independente de quem clicou. Registrar no comentário do cabeçalho da
   Seção 9.
5. **`client_activities.created_by`** e **`financial_payments.created_by`** não aparecem como
   predicado `owner_id = v_owner`; permanecem `default auth.uid()` e o check continua válido. Se
   alguma RPC do inventário inserir `created_by` explicitamente com `v_owner`, deixar como está —
   é o autor, não a fronteira.
6. **As três funções de trigger de `0008` que carregam os outros 4 predicados `old`/`new` do
   inventário e 1 join entre tabelas** não estão na lista das 26 RPCs, porque não são chamáveis pelo
   cliente — moram em `before`/`after` trigger. Se ficarem de fora, o re-key das policies da Task 4
   mais a reescrita da Seção 9 produz um CRM onde dois membros existem mas o histórico do projeto é
   decidido por autor. Acrescentar uma **Seção 9.1** depois da Seção 9, com as três funções
   reexecutadas por `create or replace` e apenas as igualdades de autor trocadas:

| Função | Local original | De | Para |
| --- | --- | --- | --- |
| `log_project_task_event` | `0008:136` | `where p.id = old.project_id and p.owner_id = old.owner_id` | `… and p.team_id = old.team_id` |
| `log_project_task_event` (join `clients`) | `0008:135` | `join public.clients c on c.owner_id = p.owner_id and c.id = p.client_id` | `on c.team_id = p.team_id and c.id = p.client_id` |
| `log_project_task_event` | `0008:142` | `where id = new.project_id and owner_id = new.owner_id` | `… and team_id = new.team_id` |
| `log_project_revision_event` | `0008:243` | `where id = new.project_id and owner_id = new.owner_id` | `… and team_id = new.team_id` |
| `enforce_contract_project_allocation` | `0008:277` | `where owner_id = new.owner_id and contract_id = new.id and status <> 'cancelled'` | `where team_id = new.team_id and contract_id = new.id and status <> 'cancelled'` |

   Autoria não se toca: os `insert into public.client_activities (…) values (v_project.owner_id, …)`
   continuam carimbando o autor do projeto pai — é a regra central (o `owner_id` só é garantido no
   INSERT), e estas funções são `security definer`, portanto o INSERT escapa da RLS e não precisa
   passar em nenhum `with check`. O que a troca conserta é o caminho de dados: com o autor do filho
   diferente do autor do projeto, `v_project` ficava nulo e (a) o ramo `DELETE` silenciava o log e
   (b) o ramo `UPDATE` caía em `client_activities.client_id not null` com **23502** — completar a
   tarefa do irmão daria erro de constraint, não erro de equipe. `enforce_contract_project_allocation`
   sem a troca somaria só os projetos do mesmo autor, ou seja, a trava de alocação do contrato
   deixaria de ver os projetos do outro membro e permitiria alocar acima do valor contratado.
   Grants: as três já são revogadas de `public`/`anon`/`authenticated` em `0008:290-294` e
   `create or replace` preserva a entrada do catálogo, então nada a reaplicar. A quarta ocorrência de
   `owner_id = old.owner_id` (`0006:25`, em `guard_converted_lead_financials`) **já** está na lista das
   26 e é coberta pelo item 1 — não duplicar.

Depois das correções:

```bash
grep -n 'owner_id' /tmp/wp4_rpcs_team.sql | grep -v 'owner_id,$\|owner_id =\s*v_owner\|(owner_id\|owner_id text\|owner_id uuid' | head -40
```

Expected: as sobras são inserções de autoria (`insert … (owner_id, …) values (v_owner, …)`) e
seleções de exibição. Nenhuma delas pode ser predicado de isolamento.

- [ ] **Step 5: Colar a Seção 9 na migration com cabeçalho e grants**

```sql
-- ===========================================================================
-- Seção 9 — Reescrita das 26 RPCs de negocio: fronteira passa a ser a equipe
-- ---------------------------------------------------------------------------
-- Derivada mecanicamente de 0006/0008/0009 (sed, Task 5) com as 6 excecoes
-- corrigidas a mao. Regras aplicadas:
--   owner_id contra v_owner          -> team_id contra v_team     (91x)
--   v_owner em hashtextextended      -> v_team                    (21x, serializa por equipe)
--   owner_id dos dois lados do join  -> team_id dos dois lados    (1x + 1x na 9.1)
--   owner_id igual a old/new da linha-> team_id igual a old/new   (1x + 4x na 9.1)
-- Os dois baldes nao se sobrepoe: 0008:136, o predicado do projeto contra a
-- propria linha, tem aparencia de join entre aliases mas e a forma old/new —
-- portanto conta so no segundo balde.
-- As 247 linhas de INSERT continuam usando v_owner := auth.uid() como autor da
-- linha; o que mudou e apenas o criterio de alcance. guard_team_immutable (Seção 8)
-- e a forca que impede reatribuir o autor depois do INSERT.
--
-- Contagem vs inventario (nao e ajuste de regra, e diferenca de universo): o
-- inventario da task mede os arquivos 0006+0008+0009 inteiros (103 / 24 / 3 / 2+3).
-- As 26 RPCs vigentes contem 91 / 21 / 1 / 1. Os 12 + 3 que faltam sao as duas
-- redefinicoes mortas de update_client (0006:523 e 0008:296), substituidas pela de
-- 0009:533 — codigo que esta secao NAO reescreve porque a extracao e por nome e a
-- versao vigente ja era a de 0009. Os 4 predicados old/new e o join que moram em
-- triggers de 0008 (0008:135, 136, 142, 243, 277) vao na subsecao 9.1 abaixo: sem
-- eles restariam predicados de isolamento por autor vivos, e a Regra 4 da task
-- pede zero.
--
-- Semantica dos advisory locks: os 21 hashtextextended sobre a equipe sao chaves de
-- pg_advisory_xact_lock, nao predicados de alcance. A serializacao passa de "por
-- autor" para "por equipe" — intencional e desejavel: parcelas de um contrato da
-- equipe precisam de serializacao independentemente de quem clicou. Consequencia
-- aceita: dois membros que gravam ao mesmo tempo competem pela mesma lock (mais
-- espera, nunca menos correcao).
--
-- Autoria preservada (regra do WP): owner_id continua auth.uid() em todo INSERT e
-- updated_by / created_by seguem o mesmo. So isolamento, hashes de idempotencia e
-- joins entre tabelas mudaram para team_id.
--
-- Guards de equipe: 18 inseridos pelo sed (forma de linha unica), 5 inseridos a mao
-- (forma multi-linha: convert_lead_to_client, create_client, archive_client,
-- update_client, get_expense_category_totals) e 1 em lock_project_task_mutations,
-- que nao levanta excecao: sem equipe nao ha lock a tomar, entao o return null ja e
-- o sinal de "nada travavel" para o chamador.
-- Mensagem unica: 'Equipe não ativa: crie sua equipe ou aceite um convite.' com
-- SQLSTATE 42501 — a Task 7 traduz este texto exato, paraphrase quebra o binding.
-- ===========================================================================
```

Em seguida o conteúdo de `/tmp/wp4_rpcs_team.sql`. **Não** reexecutar `grant`/`revoke` para as 25
funções cuja assinatura não mudou — os grants de `0006`/`0008`/`0009` já valem para `create or
replace`. Só `resolve_expense_client_id` precisa do par novo (item 2 acima).

- [ ] **Step 6: Seção 10 — re-key dos joins de `0010` (Relatórios)**

`0010` não tem nenhuma função `security definer` (0 ocorrências) e 5 views
`with (security_invoker = true)`. O isolamento dos relatórios sempre veio da RLS, então as
policies da Task 4 já bastam para a fronteira. O que **quebra** são os 13 joins `x.owner_id =
y.owner_id` (0010:189, 190, 197, 247, 269, 292, 293, 294, 437, 449, 461, 472, 1109): com dois
autores na equipe, um `INNER JOIN` desses **descarta dinheiro** (caso 15) e um `LEFT JOIN`
silencia o cliente (caso 16).

```sql
-- ===========================================================================
-- Seção 10 — Views e RPCs de relatorio: joins de integridade passam a ser de equipe
-- ===========================================================================
-- Reexecuta, ja re-keyed, as cinco views e as nove funcoes de 0010 que possuem
-- igualdade de autor entre os dois aliases do join, ou dependem delas. Todas as
-- definicoes de 0010 usam "create or replace", entao reexecutar aqui e idempotente.
-- Isolamento nao muda: as funcoes continuam security invoker e dependem das
-- policies _team_* da Seção 7.
--
-- Dos 13 joins do inventario (0010:189, 190, 197, 247, 269, 292, 293, 294, 437,
-- 449, 461, 472, 1109) os 13 viram team_id = team_id e nenhum owner_id sobra nas
-- catorze definicoes reexecutadas. Com dois autores na equipe, um INNER JOIN desses
-- descartava dinheiro (harness t15) e um LEFT JOIN silenciava o cliente (t16).
--
-- 0010:472 (join lead_client_links dentro de cohort_conversions, em
-- get_report_prospecting): conferido — a query agrupa por l.id, l.created_at e nao
-- seleciona owner_id em lugar nenhum, entao o re-key nao converte agrupamento por
-- autor em agrupamento por equipe. Nada a registrar na Task 12 por esse motivo.
--
-- Nao reexecutado de proposito: report_require_session, report_validate_period,
-- report_normalize_niche, report_bucket(s), report_rate(_json) e
-- report_consolidated_groups — nenhum deles tem join por autor (verificado por
-- grep no arquivo inteiro: as 13 ocorrencias estao todas em quatro das catorze
-- reexecutadas — report_client_dimensions 3, report_financial_entries 5,
-- get_report_prospecting 4, get_report_financial 1).
-- ===========================================================================
```

Gerar o corpo com o mesmo processo mecânico:

```bash
: > /tmp/wp4_reports_raw.sql
for fn in report_client_dimensions report_project_dimensions report_financial_entries \
          report_consolidated_facts report_export_detail; do
  sed -n "/^create or replace view public\.$fn$/,/;$/p" supabase/migrations/0010_etapa3_reports.sql >> /tmp/wp4_reports_raw.sql
done
for fn in get_report_prospecting get_report_opportunities get_report_clients get_report_projects \
          get_report_financial get_report_consolidated get_report_export get_report_filter_options \
          report_export_scope; do
  sed -n "/^create or replace function public\.$fn(/,/^\$\$;$/p" supabase/migrations/0010_etapa3_reports.sql >> /tmp/wp4_reports_raw.sql
done
grep -c '\.owner_id = .*\.owner_id' /tmp/wp4_reports_raw.sql

sed -E \
  -e 's/\b([a-z_]+)\.owner_id = ([a-z_]+)\.owner_id\b/\1.team_id = \2.team_id/g' \
  -e 's/\bjoin public\.leads l on l\.id = a\.lead_id and l\.owner_id = a\.owner_id\b/join public.leads l on l.id = a.lead_id and l.team_id = a.team_id/g' \
  /tmp/wp4_reports_raw.sql > /tmp/wp4_reports_team.sql

grep -c '\.team_id = .*\.team_id' /tmp/wp4_reports_team.sql
grep -n '\.owner_id = .*\.owner_id' /tmp/wp4_reports_team.sql
```

O terminator da view é `/;$/`, **não** `/^;$/`: nenhuma linha de `0010` é um `;` sozinho (as views
terminam grudadas no alias do `lateral`, por exemplo `) latest_contract on true;`), e `/^;$/` faria o
`sed` varrer o arquivo até o próximo `$$;` e devolver blocos gigantes ou zero. Contar as definições
extraídas antes de colar:

```bash
echo "views=$(grep -c '^create or replace view public\.' /tmp/wp4_reports_raw.sql) funcs=$(grep -c '^create or replace function public\.' /tmp/wp4_reports_raw.sql) linhas=$(wc -l < /tmp/wp4_reports_raw.sql)"
```

Expected: `views=5 funcs=9` e `linhas` ≈ 1.530. A primeira contagem do bruto é `13`, a do
transformado é `0`, e a contagem de `\.team_id = .*\.team_id` no transformado é `13` — os mesmos 13
casos do inventário, trocados de chave. A segunda regra do `sed` é redundante de propósito (protege
contra alias com `as`); se ela aparecer no diff final, remover. Nem todas as 14 definições carregam o predicado: só
`report_client_dimensions` (3), `report_financial_entries` (5), `get_report_prospecting` (4) e
`get_report_financial` (1) têm `owner_id` em `0010` — os outros dez nomes são reexecutados porque
consultam essas views ou porque a lista foi mantida como superconjunto conservador; como todos os
`create or replace` de `0010` são idempotentes e `security invoker`, reexecutar não muda
comportamento nem grants.

Cole o resultado na Seção 10.


- [ ] **Step 7: Gate estático da reescrita**

```bash
grep -c 'team_id = v_team' supabase/migrations/0011_etapa3_teams.sql
grep -c 'owner_id = v_owner' supabase/migrations/0011_etapa3_teams.sql
grep -c 'Equipe não ativa' supabase/migrations/0011_etapa3_teams.sql
grep -c 'v_team::text' supabase/migrations/0011_etapa3_teams.sql
grep -c '^create or replace function public\.' supabase/migrations/0011_etapa3_teams.sql
grep -cE '\b[a-z_]+\.owner_id = [a-z_]+\.owner_id\b' supabase/migrations/0011_etapa3_teams.sql
grep -cE 'owner_id = (old|new)\.owner_id' supabase/migrations/0011_etapa3_teams.sql
grep -c 'p_owner' supabase/migrations/0011_etapa3_teams.sql
```

Expected: **`97`, `0`, `25`, `21`, `50`, `0`, `1` (comentário), `0`**. Cada número é
o fechado, não um piso — a aritmética está no inventário acima:

- `97` = 91 da Seção 9 + os 6 `team_id = v_team` que já vinham das RPCs de equipe da Task 3
  (`0011:288`, `309`, `348`, `364`, `375`, `421`). As Seções 9.1 e 10 contribuem **zero** para este
  contador porque re-keyam `= old.team_id` / `= new.team_id` / join entre aliases, não `= v_team`.
  Um Expected de `≥ 103` aqui é inatingível por construção: os 12 a mais vivem nas duas redefinições
  mortas de `update_client`.
- `0` em `owner_id = v_owner`: qualquer resíduo é predicado de isolamento antigo vivo.
- `25` = 23 mensagens `Equipe não ativa` lançadas de fato (18 do sed + 5 à mão) + 2 citações em
  comentário (`0011:552` e `0011:1285`). As RPCs de equipe da Seção 5 usam outra mensagem.
- `21` = os 21 `v_team::text`; nada em 9.1/10 usa `hashtextextended`.
- `50` = 12 funções das Seções 1-8.5 + 26 da Seção 9 + 3 da Seção 9.1 + 9 da Seção 10. É o total ao fim
  desta task: a Seção 11 da Task 6 acrescenta `canonical_email`, `canonical_instagram`,
  `team_author_label`, `block_lead_duplicate` e `find_lead_conflict`, e leva o arquivo a 55. As 5 views da
  Seção 10 não contam (são `create or replace view`).
- `0` igualdade de autor entre aliases e `0` `p_owner`: resíduo puro. O `1` de
  `owner_id = (old|new)\.owner_id` é a linha `0011:147`, que é prosa sobre o audit trail legado — se
  aparecer em código, a Seção 9.1 ficou incompleta.

Se `owner_id = v_owner` for diferente de zero, existe predicado de isolamento antigo vivo — corrigir
antes de aplicar.

- [ ] **Step 8: Rodar o harness completo e o gate do projeto**

Nenhum gate sai para o terminal sem log: redirecionar, registrar o exit e só então filtrar o log
(com `grep -a`, porque o Vitest emite ANSI).

```bash
psql "$SUPABASE_DB_URL" -f supabase/tests/etapa3_teams.sql > .superpowers/sdd/2026-11-30-etapa3-equipe-colaboracao/t5-harness-green.log 2>&1; echo "harness exit=$?"
grep -a -n "ERROR" .superpowers/sdd/2026-11-30-etapa3-equipe-colaboracao/t5-harness-green.log
npm test > .superpowers/sdd/2026-11-30-etapa3-equipe-colaboracao/t5-suite.log 2>&1; echo "suite exit=$?"
npm run build > .superpowers/sdd/2026-11-30-etapa3-equipe-colaboracao/t5-build.log 2>&1; echo "build exit=$?"
```

Expected: `harness exit=0` e `grep` sem `ERROR` nos casos 1-18; `suite exit=0` e `build exit=0`
(a reescrita é SQL, nenhum teste unitário muda). Ler os logs por `Read`, não por `tail`.

- [ ] **Step 9: Commit (commit local após o gate estático; aplicação remota fica na Task 16)**

Ruling do controlador: o usuário autorizou commit/push contínuos e proibiu Docker, e `psql` não está
no PATH — portanto a aplicação remota das Seções 9-10 **não** é pré-requisito deste commit (é o gate
único autorizado da Task 16). O relatório da task deve dizer "harness pendente do gate remoto", nunca
"passou".

```bash
git add supabase/migrations/0011_etapa3_teams.sql supabase/tests/etapa3_teams.sql
git -c user.name=carboniber-bit -c user.email=carboniber@gmail.com commit -m "feat: reescrever RPCs e relatórios para a fronteira de equipe"
git push origin main 2>&1 | tee .superpowers/sdd/2026-11-30-etapa3-equipe-colaboracao/t5-push.log
```

---

### Task 6: Seção 11 — normalização e bloqueio de duplicidade dentro da equipe

**Files:**
- Modify: `supabase/migrations/0011_etapa3_teams.sql` (acrescentar Seção 11)
- Create: `supabase/tests/etapa3_teams.sql` (casos 19 a 23 — acrescentar ao arquivo existente; a
  numeração original 18-22 subiu uma casa com o `t13` da Task 4)
- Create: `src/lib/duplicate-checks.ts`, `src/lib/duplicate-checks.test.ts`

**Interfaces:**
- Consumes: `public.canonical_phone(text)` (`0003:6`, immutable, `security invoker`,
  `set search_path = ''`), as colunas geradas `leads.phone_canonical`, `leads.whatsapp_canonical`,
  `leads.cnpj_digits` (`0003:32-38`), `team_id` das 16 tabelas (Task 4).
- Produces: `public.canonical_email(text)`, `public.canonical_instagram(text)`, as colunas geradas
  `leads.email_canonical` e `leads.instagram_canonical`, o trigger
  `leads_10_block_duplicate`, a função `public.team_author_label(uuid) returns text`, o RPC
  `public.find_lead_conflict(p_phone text, p_whatsapp text, p_email text, p_instagram text) returns jsonb` e os
  índices únicos por equipe `clients_team_cnpj_idx` e `expense_categories_team_name_key`. O formato
  do erro do trigger é literal e a Task 7 faz o parse:

```
Lead duplicado na equipe: phone já cadastrado como "Barbearia Norte" por Carlos.
```

- [ ] **Step 1: Escrever o teste RED de normalização e duplicidade**

```ts
// src/lib/duplicate-checks.test.ts
import { describe, expect, it } from 'vitest'
import { DUPLICATE_FIELD_LABELS, duplicateErrorMessage, parseDuplicateError } from './duplicate-checks'

describe('parseDuplicateError', () => {
  it('extrai campo, nome e autor da mensagem estruturada do trigger', () => {
    const parsed = parseDuplicateError(
      'Lead duplicado na equipe: phone já cadastrado como "Barbearia Norte" por Carlos.'
    )
    expect(parsed).toEqual({ field: 'phone', leadName: 'Barbearia Norte', ownerName: 'Carlos' })
  })

  it('traduz instagram e email para rótulos pt-BR', () => {
    expect(DUPLICATE_FIELD_LABELS.instagram).toBe('Instagram')
    expect(DUPLICATE_FIELD_LABELS.email).toBe('E-mail')
    expect(DUPLICATE_FIELD_LABELS.phone).toBe('Telefone ou WhatsApp')
  })

  it('retorna null quando a mensagem não é de duplicidade (não engole outros erros)', () => {
    expect(parseDuplicateError('Equipe não ativa: crie sua equipe ou aceite um convite.')).toBeNull()
    expect(parseDuplicateError(null)).toBeNull()
  })

  it('mantém (desconhecido) no parse e troca pelo rótulo amigável na mensagem', () => {
    const parsed = parseDuplicateError(
      'Lead duplicado na equipe: email já cadastrado como "clínica" por (desconhecido).'
    )
    expect(parsed?.ownerName).toBe('(desconhecido)')
    expect(duplicateErrorMessage(parsed!)).toContain('Autor anterior')
  })

  it('monta a mensagem final com campo, nome do lead e autor', () => {
    expect(duplicateErrorMessage({ field: 'instagram', leadName: 'Studio Pilates', ownerName: 'Ana' })).toBe(
      'Já existe um lead com este Instagram: "Studio Pilates" (cadastrado por Ana). ' +
        'Edite o registro existente em vez de criar um novo.'
    )
  })

  // Dois inserts simultâneos passam os dois no lookup do trigger e o segundo morre no índice único.
  // O 23505 cru não tem a frase do trigger nem o autor, então o parse degrada para o sentinel de
  // autor já existente em vez de devolver null e engolir o erro.
  it('reconhece o 23505 cru do índice de telefone e reusa o sentinel de autor', () => {
    const parsed = parseDuplicateError(
      'duplicate key value violates unique constraint "leads_team_phone_key"'
    )
    expect(parsed).toEqual({ field: 'phone', leadName: '', ownerName: '(desconhecido)' })
    expect(duplicateErrorMessage(parsed!)).toContain('Autor anterior')
  })

  it('reconhece o 23505 cru do índice de e-mail', () => {
    expect(parseDuplicateError('duplicate key value violates unique constraint "leads_team_email_key"')).toEqual({
      field: 'email',
      leadName: '',
      ownerName: '(desconhecido)',
    })
  })

  it('reconhece o 23505 cru do índice de Instagram mesmo com texto antes e depois', () => {
    expect(
      parseDuplicateError(
        'error: duplicate key value violates unique constraint "leads_team_instagram_key" ' +
          'Detail: Key (team_id, instagram_canonical)=(4d0..., studio) already exists.'
      )
    ).toEqual({ field: 'instagram', leadName: '', ownerName: '(desconhecido)' })
  })

  it('não casa 23505 de índice que não é de duplicidade de lead', () => {
    expect(parseDuplicateError('duplicate key value violates unique constraint "clients_team_cnpj_idx"')).toBeNull()
  })
})
```

- [ ] **Step 2: Rodar e confirmar o RED**

```bash
npm test src/lib/duplicate-checks.test.ts
```

Expected: `Failed to load '/duplicate-checks'` (módulo ainda não existe).

- [ ] **Step 3: Implementar `src/lib/duplicate-checks.ts`**

```ts
import { UNKNOWN_AUTHOR_LABEL } from './teams'

export type DuplicateField = 'phone' | 'email' | 'instagram'

export interface ParsedDuplicate {
  field: DuplicateField
  leadName: string
  ownerName: string
}

export const DUPLICATE_FIELD_LABELS: Record<DuplicateField, string> = {
  phone: 'Telefone ou WhatsApp',
  email: 'E-mail',
  instagram: 'Instagram',
}

const UNKNOWN_OWNER_SENTINEL = '(desconhecido)'

const DUPLICATE_PATTERN = /^Lead duplicado na equipe: (phone|email|instagram) já cadastrado como "(.*)" por (.*)\.$/

// Caminho de corrida: o lookup do trigger e o insert nao sao atomicos, entao duas sessoes
// simultaneas podem passar as duas na checagem e a segunda morrer no indice unico antes de receber
// a frase estruturada. O que chega ao front ai e o 23505 cru do PostgreSQL, que so traz o nome do
// indice. Os tres nomes abaixo sao exatamente os indices de leads da Secao 11.3 do 0011; um 23505
// de outro indice (CNPJ de cliente, nome de categoria) continua devolvendo null para nao virar
// "lead duplicado" falso. Sem autor no texto, o ownerName vem do mesmo sentinel que o trigger usa
// quando nao resolve o rotulo -- nada de rotulo novo.
const UNIQUE_INDEX_PATTERN = /duplicate key value violates unique constraint "([a-z0-9_]+)"/

const DUPLICATE_INDEX_FIELDS: Record<string, DuplicateField> = {
  leads_team_phone_key: 'phone',
  leads_team_email_key: 'email',
  leads_team_instagram_key: 'instagram',
}

export function parseDuplicateError(message: string | null | undefined): ParsedDuplicate | null {
  if (!message) return null
  const match = DUPLICATE_PATTERN.exec(message)
  if (match) return { field: match[1] as DuplicateField, leadName: match[2], ownerName: match[3] }
  const violated = UNIQUE_INDEX_PATTERN.exec(message)
  if (violated) {
    const field = DUPLICATE_INDEX_FIELDS[violated[1]]
    if (field) return { field, leadName: '', ownerName: UNKNOWN_OWNER_SENTINEL }
  }
  return null
}

export function duplicateErrorMessage(parsed: ParsedDuplicate): string {
  const owner = parsed.ownerName === UNKNOWN_OWNER_SENTINEL ? UNKNOWN_AUTHOR_LABEL : parsed.ownerName
  return `Já existe um lead com este ${DUPLICATE_FIELD_LABELS[parsed.field]}: ` +
    `"${parsed.leadName}" (cadastrado por ${owner}). Edite o registro existente em vez de criar um novo.`
}
```

- [ ] **Step 4: Rodar e confirmar o GREEN**

```bash
npm test src/lib/duplicate-checks.test.ts
```

Expected: 9 testes passando.

- [ ] **Step 5: Seção 11.1 — funções de normalização**

`canonical_phone` já existe, é `immutable` e `security invoker` com `set search_path = ''` — as
novas precisam das mesmas propriedades porque serão usadas em colunas `generated always as …
stored`, que o PostgreSQL só aceita com função `immutable`.

```sql
-- ===========================================================================
-- Seção 11 — Duplicidade dentro da equipe
-- ===========================================================================
-- 11.1 Normalização de e-mail e Instagram no mesmo padrao de canonical_phone (0003).
create or replace function public.canonical_email(raw_email text)
returns text
language sql
immutable
security invoker
set search_path = ''
as $$
  select case
    when raw_email is null or pg_catalog.btrim(raw_email) = '' then null
    else pg_catalog.lower(pg_catalog.btrim(raw_email))
  end;
$$;

create or replace function public.canonical_instagram(raw_handle text)
returns text
language sql
immutable
security invoker
set search_path = ''
as $$
  with trimmed as (
    select pg_catalog.lower(pg_catalog.btrim(pg_catalog.coalesce(raw_handle, ''))) as value
  ),
  stripped as (
    select pg_catalog.regexp_replace(
      pg_catalog.regexp_replace(value, '^https?://(www\.)?instagram\.com/', '', 'i'),
      '/.*$', '', 'g'
    ) as value
    from trimmed
  ),
  nulled as (
    select pg_catalog.ltrim(pg_catalog.btrim(value), '@') as value from stripped
  )
  select case
    when value = '' or value = 'direct' then null
    when value ~ '^[a-z0-9._]{1,30}$' then value
    else null
  end
  from nulled
$$;

revoke all on function public.canonical_email(text) from public, anon;
revoke all on function public.canonical_instagram(text) from public, anon;
grant execute on function public.canonical_email(text) to authenticated;
grant execute on function public.canonical_instagram(text) to authenticated;
```

Não deixar a versão quebrada no arquivo. O motivo de `canonical_instagram` devolver `null` para
formato inválido (em vez do texto cru, como faz `canonical_phone`) é que um handle inválido não
serve como chave de unicidade: ele produziria colisões falsas e travaria o cadastro de leads reais.

- [ ] **Step 6: Seção 11.2 — colunas geradas e a verificação de segurança da volatidade**

```sql
-- 11.2 Colunas geradas espelhando o padrao de 0003:32-38.
alter table public.leads
  add column if not exists email_canonical text
    generated always as (public.canonical_email(email)) stored,
  add column if not exists instagram_canonical text
    generated always as (public.canonical_instagram(instagram)) stored;

-- Guard de volatidade: se a funcao nao estiver IMMUTABLE o ALTER acima falha com
-- mensagem opaca. Este bloco falha cedo com mensagem em pt-BR.
do $$
declare
  v_proname text;
begin
  select p.proname into v_proname
  from pg_catalog.pg_proc as p
    join pg_catalog.pg_namespace as n on n.oid = p.pronamespace
  where n.nspname = 'public'
    and p.proname in ('canonical_email', 'canonical_instagram', 'canonical_phone')
    and p.provolatile <> 'i';
  if found then
    raise exception 'Funcao de normalizacao "%" nao e immutable; coluna gerada nao pode usá-la.', v_proname
      using errcode = 'P0001';
  end if;
end $$;
```

- [ ] **Step 7: Seção 11.3 — índice único condicional com auditoria de colisões**

Antes de criar a uniqueness, é preciso saber se os dados atuais já colidem: um
`create unique index` que falha no meio da migration aborta a transação inteira da Seção 5-11 e o
usuário perde o resto do dia. O DO abaixo reporta os pares em conflito e **não** cria o índice
se existirem — nesse caso a migration falha com dados acionáveis, e a duplicidade continua
bloqueada pelo trigger (11.4), que é a linha de defesa primária.

```sql
-- 11.3 Unicidade por equipe. O indice e condicional: NULL nunca colide, entao
-- lead sem telefone fica livre. phone_canonical e whatsapp_canonical formam um
-- par unico separado para nao impedir que o mesmo numero apareca nos dois campos.
-- Cada tupla da lista abaixo espelha EXATAMENTE a definicao do indice criado logo
-- depois: se a expressao divergir, a auditoria passa e o create unique index falha
-- 23505 no meio da transacao — o custo que este DO existe para evitar.
do $$
declare
  v_spec record;
  v_conflicts bigint;
begin
  for v_spec in
    select * from (values
      ('leads', 'phone_canonical', 'phone_canonical is not null'),
      ('leads', 'email_canonical', 'email_canonical is not null'),
      ('leads', 'instagram_canonical', 'instagram_canonical is not null'),
      ('clients', 'cnpj_digits', 'cnpj_digits is not null'),
      ('expense_categories', 'pg_catalog.lower(pg_catalog.btrim(name))', 'true')
    ) as s(tbl, expr, pred)
  loop
    execute format(
      'select count(*) from (select team_id, %1$s as k from public.%2$s where %3$s '
      || 'group by team_id, %1$s having count(*) > 1) d',
      v_spec.expr, v_spec.tbl, v_spec.pred
    ) into v_conflicts;
    if v_conflicts > 0 then
      -- Porque o texto vai por message = e nao logo apos o RAISE: o formato de um RAISE tem de ser
      -- um literal de texto SIMPLES, e nao uma expressao -- colar pedacos aqui daria erro de
      -- sintaxe do PL/pgSQL na compilacao do bloco, que e imediato num DO, e a migration abortaria
      -- sem exibir a lista de conflitos que este bloco existe para exibir. Um literal so, com %s
      -- para os valores e %I para o nome da tabela, e o mesmo padrao dos guards da Seção 7.1.
      raise exception using errcode = 'P0001', message = pg_catalog.format(
        '%s conflito(s) de duplicidade por equipe em public.%I. Resolver antes de aplicar 0011 com:
select team_id, %s as chave, count(*), array_agg(id) from public.%I
  where %s group by 1, 2 having count(*) > 1;',
        v_conflicts, v_spec.tbl, v_spec.expr, v_spec.tbl, v_spec.pred
      );
    end if;
  end loop;
end $$;

create unique index if not exists leads_team_phone_key
  on public.leads (team_id, phone_canonical) where phone_canonical is not null;
create unique index if not exists leads_team_email_key
  on public.leads (team_id, email_canonical) where email_canonical is not null;
create unique index if not exists leads_team_instagram_key
  on public.leads (team_id, instagram_canonical) where instagram_canonical is not null;
create index if not exists leads_team_whatsapp_idx on public.leads (team_id, whatsapp_canonical);

-- Cliente e categoria de gasto passam a ser unicos por equipe, nao por autor:
-- dois irmaos cadastrando o mesmo CNPJ e a mesma categoria e o bug que a equipe cria.
create unique index if not exists clients_team_cnpj_idx
  on public.clients (team_id, cnpj_digits) where cnpj_digits is not null;
create unique index if not exists expense_categories_team_name_key
  on public.expense_categories (team_id, pg_catalog.lower(pg_catalog.btrim(name)));
```

As cinco tuplas da lista `values` são literais deste arquivo — nenhuma vem de entrada do usuário,
então o `format` não é vetor de injeção. A auditoria cobre os **cinco** índices `unique` (três de
`leads`, um de `clients`, um de `expense_categories`) e deixa fora o
`leads_team_whatsapp_idx`, que não é único. O motivo de não auditar só o telefone: dois irmãos que
cadastraram o mesmo CNPJ em suas equipes pessoais trazem os dois clientes para a mesma equipe na
fusão da Seção 6, e nesse caso o `clients_team_cnpj_idx` estouraria 23505 no meio da transação sem
dizer quais linhas reconciliar — exatamente o cenário que a decisão "Bloquear duplicidade" da spec
prevê. Antes, a migration falha com a lista de `team_id` e `cnpj_digits`; depois, ela falha com um
`index key contains duplicate values` que exige consulta manual para descobrir.

Duas correções de forma que o passo anterior deste plano continha e que não são cosméticas. (1) A
frase do erro vai por `raise exception using errcode = ..., message = pg_catalog.format(...)`: o
formato de um `RAISE` tem de ser um literal de texto simples, e uma expressão concatenada com `||`
ali é erro de sintaxe na compilação do bloco — num `DO` a compilação é imediata, então a migration
abortaria sem nunca exibir a lista de conflitos. O `format` do `execute` acima aceita a concatenação
porque ali o argumento é uma expressão SQL normal; no `RAISE`, não. São cinco marcadores e cinco
argumentos, `%I` para nome de tabela. (2) A tupla de `expense_categories` e a expressão do índice
único carregam as duas funções qualificadas pelo schema do sistema, iguais nos dois lados: a
paridade é o que a auditoria promete, e o prefixo tira do nome qualquer dependência da
`search_path` no momento em que o índice é criado.

Os índices antigos `clients_owner_cnpj_idx` (0006:78) e `expense_categories_owner_name_key`
(0009:14) **permanecem**: são mais restritivos que os de equipe? Não — são mais fracos (escopo por
autor dentro de uma equipe), e por isso não conflitam com os novos. Não dropar: os `ON CONFLICT`
dos testes da WP3 e os índices históricos dependem deles.

- [ ] **Step 8: Seção 11.4 — trigger de bloqueio com mensagem estruturada**

Por que trigger se já existe índice único? O índice devolve `23505` com o nome do índice e as
chaves brutas — impossível de transformar em "já existe o lead X, do Carlos". O trigger resolve o
nome e o autor e produz a frase que a UI mostra. O ordinal
`10` vem depois do `00_stamp_team`/`01_guard_team` (PostgreSQL dispara em ordem alfabética) para
encontrar `team_id` já preenchido.

Duas decisões de forma que o texto anterior deste plano não tinha:

1. **Os candidatos vêm das colunas cruas**, não das colunas geradas. `phone_canonical`,
   `whatsapp_canonical`, `email_canonical` e `instagram_canonical` são `generated always as stored`,
   e o PostgreSQL calcula coluna gerada *stored* **depois** dos triggers `BEFORE`: num `INSERT` o
   `NEW` ainda devolve `null` nelas e num `UPDATE` devolve o valor **antigo**. Ler as geradas calaria
   o bloqueio nos dois caminhos — o insert novo nunca colidiria com nada e a edição denunciaria o
   canônico velho. Por isso o `values` chama `public.canonical_phone(new.phone)`,
   `public.canonical_phone(new.whatsapp)`, `public.canonical_email(new.email)` e
   `public.canonical_instagram(new.instagram)`: as três funções são `immutable` (exigência da própria
   coluna gerada, guardada pelo bloco 11.2), então chamá-las no trigger é legal e devolve exatamente o
   texto que o índice enxerga. Do lado **consultado** a leitura continua sendo da coluna gerada já
   gravada da linha existente.
2. **O DDL é `before insert or update of phone, whatsapp, email, instagram`**, não sobre a linha
   inteira. As colunas geradas só mudam por esses quatro campos e `team_id` é imutável pelo guard da
   Seção 8, então a lista cobre todos os caminhos que podem criar colisão. Restringir o gatilho é o
   que deixa o par legado cruzado (número X no `phone` de um lead e no `whatsapp` de outro, trazido
   pela fusão da Seção 6) continuar vivo até alguém editar um dos quatro campos: um `UPDATE` que só
   muda `status` — caso do `convert_lead_to_client` — tem de passar, e abortar a 0011 inteira por esse
   par residual seria o único motivo para o usuário não conseguir aplicar a migration. Quem editar um
   dos quatro campos passa a ser bloqueado pela frase do trigger, que é a defesa primária.

O trigger é `security invoker` e `profiles` só tem a policy `profiles_select_own`
(`0001_profiles.sql:20-24`), então um `join` direto em `profiles` dentro do trigger devolve `null`
para o autor que é outra pessoa — a mensagem sairia sempre "(desconhecido)". Em vez de abrir a
leitura de `profiles` para a equipe (a spec decide que `profiles` continua pessoal), uma função
`security definer` devolve **somente o rótulo de exibição** de um usuário da mesma equipe: nada de
e-mail completo, nada de linha de outra equipe.

```sql
-- 11.3.1 Rotulo de exibicao do autor, restrito a membros da mesma equipe.
-- Devolve no maximo um texto (nome ou a parte local do e-mail). Nunca devolve
-- dados de quem nao comparte a equipe com auth.uid().
create or replace function public.team_author_label(p_user_id uuid)
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(
    nullif(pg_catalog.btrim(pf.full_name), ''),
    nullif(split_part(pf.email, '@', 1), '')
  )
  from public.profiles as pf
  where pf.id = p_user_id
    and exists (
      select 1
      from public.team_members as mine
      join public.team_members as theirs on theirs.team_id = mine.team_id
      where mine.user_id = auth.uid()
        and theirs.user_id = pf.id
    )
$$;

revoke all on function public.team_author_label(uuid) from public, anon;
grant execute on function public.team_author_label(uuid) to authenticated;
```

```sql
-- 11.4 Trigger de bloqueio (escopo: equipe). Nao usa owner_id como filtro: o irmao precisa
-- ser avisado do lead que o usuario ja cadastrou. A projeção do `for` e o `raise`
-- usam os mesmos aliases (other_id/other_name/other_author), e o nome do autor vem
-- de public.team_author_label, nao de um join em profiles.
create or replace function public.block_lead_duplicate()
returns trigger
language plpgsql
security invoker
set search_path = ''
as $$
declare
  v_found record;
begin
  for v_found in
    select cand.field, other.id as other_id, other.name as other_name,
           other.author as other_author
    from (
      values
        ('phone', public.canonical_phone(new.phone)),
        ('phone', public.canonical_phone(new.whatsapp)),
        ('email', public.canonical_email(new.email)),
        ('instagram', public.canonical_instagram(new.instagram))
    ) as cand(field, value)
    cross join lateral (
      select l.id, l.name, public.team_author_label(l.owner_id) as author
      from public.leads as l
      where cand.value is not null
        and l.team_id = new.team_id
        and l.id is distinct from new.id
        and (
          (cand.field = 'phone'
             and (l.phone_canonical = cand.value or l.whatsapp_canonical = cand.value))
          or (cand.field = 'email' and l.email_canonical = cand.value)
          or (cand.field = 'instagram' and l.instagram_canonical = cand.value)
        )
      order by l.created_at
      limit 1
    ) as other
  loop
    raise exception 'Lead duplicado na equipe: % já cadastrado como "%" por %.',
      v_found.field, v_found.other_name,
      coalesce(nullif(pg_catalog.btrim(v_found.other_author), ''), '(desconhecido)')
      using errcode = '23505';
  end loop;
  return new;
end;
$$;

revoke all on function public.block_lead_duplicate() from public, anon;

drop trigger if exists leads_10_block_duplicate on public.leads;
create trigger leads_10_block_duplicate
  before insert or update of phone, whatsapp, email, instagram on public.leads
  for each row execute function public.block_lead_duplicate();
```

`security invoker` é obrigatório: dentro de uma RPC `security definer` o trigger veria `leads` com
os privilégios do dono da função, mas a RLS continua sendo a do usuário chamador — como o trigger
só consulta `leads` já visíveis pela policy `_team_select` da Task 4, ele enxerga exatamente a
equipe. Um `security definer` aqui leria leads de outras equipes pelo `pg_dump` do autor.

- [ ] **Step 9: Seção 11.5 — pré-checagem para a UI (`find_lead_conflict`)**

A UI precisa avisar **enquanto** o usuário digita, antes de estourar o trigger. Um único RPC
devolve os quatro campos de contato de uma vez para o formulário fazer uma chamada por debounce.

```sql
-- 11.5 Consulta de conflito para a UI, que avisa durante a digitacao e nao pode depender de um
-- erro estourado. security invoker: a RLS de equipe ja limita o resultado, e nao ha motivo para
-- expor autor de outra equipe. Um so RPC para os quatro campos de contato do formulario, para a UI
-- fazer uma chamada por debounce; a saida bate com o tipo LeadConflict de src/types/team.ts:55-62.
-- O telefone dividido em duas entradas nao e redundancia: o lead guarda phone e whatsapp em colunas
-- distintas e o trigger (11.4) trata as duas como a MESMA chave, rotulada 'phone'. Se a consulta so
-- recebisse p_phone, um numero repetido apenas no WhatsApp passaria limpo na pre-checcagem e o save
-- morreria no trigger -- exatamente o falso negativo que o aviso existe para evitar.
-- Diferenca deliberada em relacao ao trigger: o RPC nao recebe o id do lead em edicao, porque o
-- formulario chama uma unica vez e o `l.id is distinct from new.id` do trigger nao tem equivalente sem
-- um quinto parametro. Quem consome descarta o proprio lead_id (Task 11) -- assim editar o proprio
-- telefone continua permitido, exatamente como o trigger permite.
-- O distinct dentro do jsonb_agg nao e enfeite: com p_phone e p_whatsapp iguais, as duas linhas de
-- `values` casam o MESMO lead com o MESMO field='phone', e o consumidor usa `${field}-${lead_id}` como
-- chave de lista no React (src/components/leads/LeadForm.tsx). Sem distinct a chave repetiria.
drop function if exists public.find_lead_conflict(text, text, text);

create or replace function public.find_lead_conflict(
  p_phone text, p_whatsapp text, p_email text, p_instagram text
)
returns jsonb
language sql
stable
security invoker
set search_path = ''
as $$
  select pg_catalog.coalesce(
    pg_catalog.jsonb_agg(distinct pg_catalog.jsonb_build_object(
      'field', c.field,
      'lead_id', l.id,
      'lead_name', l.name,
      'status', l.status,
      'owner_id', l.owner_id,
      'owner_name', public.team_author_label(l.owner_id)
    )),
    '[]'::jsonb
  )
  from (
    values
      ('phone', public.canonical_phone(p_phone)),
      ('phone', public.canonical_phone(p_whatsapp)),
      ('email', public.canonical_email(p_email)),
      ('instagram', public.canonical_instagram(p_instagram))
  ) as c(field, value)
  join public.leads as l
    on (
      c.value is not null
      and (
        (c.field = 'phone' and (l.phone_canonical = c.value or l.whatsapp_canonical = c.value))
        or (c.field = 'email' and l.email_canonical = c.value)
        or (c.field = 'instagram' and l.instagram_canonical = c.value)
      )
    )
  where l.team_id = public.current_user_team_id()
$$;

revoke all on function public.find_lead_conflict(text, text, text, text) from public, anon;
grant execute on function public.find_lead_conflict(text, text, text, text) to authenticated;
```

O retorno bate com o tipo `LeadConflict` da Task 1 (`field`, `lead_id`, `lead_name`, `status`,
`owner_id: string | null`, `owner_name: string | null`).

Diferença deliberada em relação ao trigger: o RPC **não** recebe o id do lead em edição, porque o
formulário chama uma única vez e o `id is distinct from new.id` do trigger não tem equivalente sem um
quinto parâmetro. Quem consome descarta `lead_id === leadId` na Task 11 — assim
editar o próprio telefone continua permitido, exatamente como o trigger permite.

O `join` não leva predicado sobre a chave da linha: `id` é `primary key` (`0001:56`), então uma
condição de não-nulo sobre ela é sempre verdadeira e foi removida do `on` — não era um filtro de
privacidade nem de escopo, só ruído que fazia o leitor procurar uma política onde não há.

- [ ] **Step 10: Testes SQL (casos 19 a 23, anexados ao arquivo como `t19`–`t23`)**

```sql
-- Caso 19: membro 2 cadastra o mesmo telefone (com formatacao diferente) do membro 1
savepoint t19;
set local role authenticated;
select set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000001', true);
do $$
declare v_invite jsonb;
begin
  perform public.create_own_team('Ber Studio');
  v_invite := public.create_team_invite('membro2@test.ber');
  insert into public.leads (name, phone) values ('Barbearia Norte', '5521988880000');
  perform set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000002', true);
  perform public.accept_team_invite(v_invite ->> 'token');
  begin
    insert into public.leads (name, phone) values ('Barbearia Norte Nova', '+55 (21) 98888-0000');
    raise exception 'Caso 19 falhou: duplicidade de telefone nao foi bloqueada';
  exception when unique_violation then
    if sqlerrm not like 'Lead duplicado na equipe: phone%' then
      raise exception 'Caso 19 falhou: mensagem de conflito inesperada "%"', sqlerrm;
    end if;
  end;
end $$;
reset role;
rollback to savepoint t19;

-- Caso 20: mesmo telefone em EQUIPES diferentes continua permitido (isolamento nao virou global)
savepoint t20;
insert into public.teams (id, name, founder_user_id)
values ('c0000000-0000-4000-8000-000000000010', 'Equipe C', 'b0000000-0000-4000-8000-000000000001');
insert into public.team_members (team_id, user_id, role)
values ('c0000000-0000-4000-8000-000000000010', 'b0000000-0000-4000-8000-000000000001', 'admin');
set local role authenticated;
select set_config('request.jwt.claim.sub', 'b0000000-0000-4000-8000-000000000001', true);
do $$
begin
  insert into public.leads (name, phone) values ('Outra Barbearia Norte', '+55 21 98888-0000');
end $$;
reset role;
rollback to savepoint t20;

-- Caso 21: canonical_instagram normaliza @, URL e maiusculas; find_lead_conflict enxerga
-- o instagram, o telefone e o WHATSAPP (mesmo rotulo 'phone' do trigger) e deduplica pelo distinct
savepoint t21;
set local role authenticated;
select set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000001', true);
do $$
declare v_found jsonb;
begin
  perform public.create_own_team('Ber Studio');
  insert into public.leads (name, instagram) values ('Studio Pilates', 'https://instagram.com/StudioPilates/');
  if (select instagram_canonical from public.leads
      where name = 'Studio Pilates') is distinct from 'studiopilates' then
    raise exception 'Caso 21 falhou: canonical_instagram nao normalizou a URL';
  end if;
  v_found := public.find_lead_conflict(null, null, null, '@studiopilates');
  if jsonb_array_length(v_found) <> 1 then
    raise exception 'Caso 21 falhou: find_lead_conflict nao encontrou o handle (got %)', v_found;
  end if;
  if v_found -> 0 ->> 'field' <> 'instagram' then
    raise exception 'Caso 21 falhou: campo reportado errado';
  end if;

  -- Numero repetido apenas no WhatsApp: o trigger bloqueia ('phone', canonical_phone(new.whatsapp)),
  -- entao a consulta precisa enxergar a mesma chave, ou o aviso mente para a UI.
  insert into public.leads (name, whatsapp) values ('Barbearia Sul', '(11) 98888-7777');
  v_found := public.find_lead_conflict(null, '11988887777', null, null);
  if jsonb_array_length(v_found) <> 1 then
    raise exception 'Caso 21 falhou: whatsapp duplicado nao apareceu na consulta (got %)', v_found;
  end if;
  if v_found -> 0 ->> 'field' <> 'phone' then
    raise exception 'Caso 21 falhou: whatsapp foi rotulado como % em vez de phone', v_found -> 0 ->> 'field';
  end if;
  if v_found -> 0 ->> 'lead_name' <> 'Barbearia Sul' then
    raise exception 'Caso 21 falhou: a consulta devolveu outro lead';
  end if;

  -- phone e whatsapp iguais no mesmo lead casam duas linhas de `values`; o distinct e o que impede a
  -- chave de lista do React de repetir no formulario.
  insert into public.leads (name, phone, whatsapp)
    values ('Duplicado Interno', '21 97777-6666', '(21) 97777-6666');
  v_found := public.find_lead_conflict('21977776666', '21 97777-6666', null, null);
  if jsonb_array_length(v_found) <> 1 then
    raise exception 'Caso 21 falhou: distinct nao deduplicou a mesma linha (got %)', v_found;
  end if;
end $$;
reset role;
rollback to savepoint t21;

-- Caso 22: CNPJ e categoria de gasto agora colidem por equipe
savepoint t22;
set local role authenticated;
select set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000001', true);
do $$
declare v_invite jsonb; v_cnpj text := '12345678000199';
begin
  perform public.create_own_team('Ber Studio');
  v_invite := public.create_team_invite('membro2@test.ber');
  perform public.create_client(jsonb_build_object('name', 'Cliente A', 'cnpj', v_cnpj));
  perform public.create_expense_category('Hospedagem');
  perform set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000002', true);
  perform public.accept_team_invite(v_invite ->> 'token');
  -- O segundo cadastro deve falhar (23505 do indice de equipe ou validacao da RPC). O erro e
  -- engolido de proposito: a assercao abaixo e que prova a ausencia da linha, e nao o sqlerrm.
  begin
    perform public.create_client(jsonb_build_object('name', 'Cliente A duplicado', 'cnpj', v_cnpj));
  exception when others then null;
  end;
  if (select count(*) from public.clients where cnpj_digits = v_cnpj) <> 1 then
    raise exception 'Caso 22 falhou: CNPJ repetido na equipe criou % clientes',
      (select count(*) from public.clients where cnpj_digits = v_cnpj);
  end if;
  begin
    perform public.create_expense_category('  hospedagem ');
  exception when others then null;
  end;
  if (select count(*) from public.expense_categories
        where lower(btrim(name)) = 'hospedagem') <> 1 then
    raise exception 'Caso 22 falhou: categoria repetida na equipe foi aceita';
  end if;
end $$;
reset role;
rollback to savepoint t22;

-- Caso 23: editar o proprio lead nao gera falso positivo (spec 11.1)
savepoint t23;
set local role authenticated;
select set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000001', true);
do $$
declare v_lead uuid; v_invite jsonb;
begin
  perform public.create_own_team('Ber Studio');
  v_invite := public.create_team_invite('membro2@test.ber');
  insert into public.leads (name, phone, email)
    values ('Barbearia Norte', '5521988880000', 'ber@exemplo.com')
    returning id into v_lead;
  -- Os canonicos continuam os mesmos: sem `l.id is distinct from new.id` no trigger,
  -- o proprio update se denuncia e a edicao e abortada.
  update public.leads set name = 'Barbearia Norte Ltda' where id = v_lead;
  if (select name from public.leads where id = v_lead) <> 'Barbearia Norte Ltda' then
    raise exception 'Caso 23 falhou: edicao do proprio lead foi bloqueada';
  end if;
  -- A guarda e por linha, nao por autor: outro membro tambem edita o mesmo registro
  -- sem se denunciar (e nao por isso o conflito deixa de existir para uma outra linha).
  perform set_config('request.jwt.claim.sub', 'a0000000-0000-4000-8000-000000000002', true);
  perform public.accept_team_invite(v_invite ->> 'token');
  update public.leads set name = 'Barbearia Norte Ltda ME' where id = v_lead;
  if (select name from public.leads where id = v_lead) <> 'Barbearia Norte Ltda ME' then
    raise exception 'Caso 23 falhou: membro 2 nao conseguiu editar o lead do membro 1';
  end if;
  begin
    insert into public.leads (name, phone) values ('Clone', '5521988880000');
    raise exception 'Caso 23 falhou: a guarda por linha abriu espaco para duplicidade real';
  exception when unique_violation then
    if sqlerrm not like 'Lead duplicado na equipe: phone%' then
      raise exception 'Caso 23 falhou: mensagem de conflito inesperada "%"', sqlerrm;
    end if;
  end;
end $$;
reset role;
rollback to savepoint t23;
```

Os dois `exception when others then null` são deliberados e não deixam o teste mudo: a asserção que
importa vem **depois** deles, contando as linhas. Levantar a exceção dentro do bloco interno a faria
ser capturada pelo próprio handler — por isso nenhum `raise exception 'Caso 22 falhou'` vive dentro
dos `begin ... exception` acima.

O que foi além desse esqueleto na implementação, e por quê:

- **Caso 22 ganhou uma segunda passada, dentro do mesmo `savepoint t22`** (nenhum savepoint novo — o
  harness continua com 27 blocos). O trecho acima não exercita o `clients_team_cnpj_idx` de jeito
  nenhum: o `create_client` levanta o próprio `CLIENT_CNPJ_DUPLICATE:%` antes de chegar ao índice, e o
  handler `when others then null` engole tudo, então a contagem final fica 1 por causa da RPC, não do
  índice. A segunda passada, como dono da tabela, insere duas linhas de `clients` com o mesmo
  `team_id`/`cnpj_digits` e donos diferentes e afere por `get stacked diagnostics` que o erro veio de
  `clients_team_cnpj_idx` com SQLSTATE `23505`. O capturador é `when others` com uma flag, e não
  `when unique_violation`, para que a asserção do SQLSTATE não seja vacuosa; a asserção de "aceito"
  fica fora do bloco protegido para não engolir um `P0001`.
- **Caso 23 ganhou as partes (a) e (b)**, também sem savepoint novo, para provar a lista `of` do
  gatilho: um par legado cruzado (`phone` de um lead = `whatsapp` do outro) é criado pelo dono da
  tabela com o trigger desabilitado pelo nome e reabilitado em seguida — precedente que já existe no
  backfill da Seção 6, e o `alter table` é transacional, então o `rollback to savepoint` restaura.
  Depois disso, como membro, um `update` que só mexe em `status` passa, e cada `update` de um dos
  quatro campos listados é bloqueado com a frase do trigger. Um `update` que resolve o canônico do
  próprio par passa também, o que prova que foi o par que bloqueou, não a coluna.
- **`create_expense_category`**: o `select` de fallback que roda quando o `insert … on conflict do
  nothing` não devolve linha recebeu `order by (archived_at is null) desc, created_at limit 1`. Sem
  ordem o PostgreSQL devolve qualquer uma das linhas que ocupam a chave de equipe, e a resposta da RPC
  mudaria entre execuções; nenhum nome novo de erro, nenhum desarquivamento, nenhuma mudança de
  formato de retorno. Ficou registrada como limitação conhecida para a Task 11/README: se todas as
  linhas do nome na equipe estão arquivadas, a RPC devolve a arquivada. Este bloco não existia no
  texto do plano (a `select` de fallback nunca apareceu aqui), então não havia o que espelhar — a
  anotação acima é o registro.

- [ ] **Step 11: Gate e commit (após autorização)**

Gate primeiro, com log por porta de saída; o commit só depois de ler os logs (nunca encadear
`npm test && npm run build && git commit`, porque um gate sem leitura não é evidência):

```bash
grep -c 'leads_team_phone_key\|leads_team_email_key\|leads_team_instagram_key' supabase/migrations/0011_etapa3_teams.sql
grep -n 'create trigger leads_10_block_duplicate' supabase/migrations/0011_etapa3_teams.sql
psql "$SUPABASE_DB_URL" -v ON_ERROR_STOP=1 -f supabase/tests/etapa3_teams.sql > .superpowers/sdd/2026-11-30-etapa3-equipe-colaboracao/t6-harness.log 2>&1; echo "harness exit=$?"
npm test > .superpowers/sdd/2026-11-30-etapa3-equipe-colaboracao/t6-suite.log 2>&1; echo "suite exit=$?"
npm run build > .superpowers/sdd/2026-11-30-etapa3-equipe-colaboracao/t6-build.log 2>&1; echo "build exit=$?"
npm run lint > .superpowers/sdd/2026-11-30-etapa3-equipe-colaboracao/t6-lint.log 2>&1; echo "lint exit=$?"
```

Expected: contagem `3`, trigger presente, `harness exit=0` com os 27 blocos (`t1`…`t23` + `t4b`,
`t6b`, `t6c`, `t6d`, `t7`) executados, `suite exit=0`, `build exit=0` e `lint exit=0`. Sem `psql`
disponível, o harness fica pendente do gate remoto da Task 16 — dizer isso no relatório em vez de
afirmar que passou. Depois de lidos os logs:

```bash
git add supabase/migrations/0011_etapa3_teams.sql supabase/tests/etapa3_teams.sql src/lib/duplicate-checks.ts src/lib/duplicate-checks.test.ts
git commit -m "feat: bloquear leads duplicados por equipe com mensagem contextualizada"
```

---

### Task 7: Camada de dados de equipe (`teamService` + `TeamProvider`)

**Files:**
- Create: `src/services/teamService.ts`
- Test: `src/services/teamService.test.ts`
- Create: `src/components/teams/teamContext.ts`
- Create: `src/components/teams/TeamProvider.tsx`
- Test: `src/components/teams/TeamProvider.test.tsx`
- Create: `src/hooks/useTeamContext.ts`
- Modify: `src/main.tsx:10-21`

**Interfaces:**
- Consumes: `TeamSnapshot`, `CreatedTeamInvite`, `InvitePreview`, `LeadConflict` (`src/types/team.ts`, Task 1); `requireSupabase`/`throwDbError` (`src/lib/db.ts:7-22`); `useAuth` (`src/hooks/useAuth.ts`).
- Produces: `getTeamSnapshot(): Promise<TeamSnapshot>`, `createOwnTeam(name: string): Promise<string>`, `renameTeam(name: string): Promise<void>`, `createTeamInvite(email: string): Promise<CreatedTeamInvite>`, `revokeTeamInvite(inviteId: string): Promise<void>`, `previewTeamInvite(token: string): Promise<InvitePreview>`, `acceptTeamInvite(token: string): Promise<string>`, `findLeadConflict(input): Promise<LeadConflict[]>`; `TeamContext`, `TeamProvider`, `TeamContextValue`, `useTeamContext()`. As Tasks 8, 9, 10, 11, 12 consomem estes nomes exatos.

Padrão adotado (já usado em `src/services/clientService.ts:235-259`): as RPCs de equipe devolvem frases pt-BR próprias; o serviço reconhece essas frases e as repassa **íntegras**, e delega tudo o mais a `throwDbError`. Sem essa lista, `translateDbError` reduziria "Esta conta já pertence a uma equipe." a "Registro duplicado.".

- [ ] **Step 1: Escrever o teste do serviço (RED)**

Criar `src/services/teamService.test.ts`:

```ts
import { beforeEach, describe, expect, it, vi } from 'vitest'

const db = vi.hoisted(() => ({ rpc: vi.fn() }))
vi.mock('../lib/db', async (importOriginal) => {
  const actual = await importOriginal<typeof import('../lib/db')>()
  return { ...actual, requireSupabase: vi.fn(() => ({ rpc: db.rpc })) }
})

import {
  acceptTeamInvite, createOwnTeam, createTeamInvite, findLeadConflict,
  getTeamSnapshot, previewTeamInvite, renameTeam, revokeTeamInvite,
} from './teamService'
import type { TeamSnapshot } from '../types/team'

const snapshot: TeamSnapshot = {
  team: {
    id: 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
    name: 'Ber Studio',
    founder_user_id: 'uu1',
    created_at: '2026-11-30T12:00:00Z',
    updated_at: '2026-11-30T12:00:00Z',
  },
  members: [{ user_id: 'uu1', email: 'eu@ber.dev', full_name: 'Bernardo', role: 'admin', joined_at: '2026-11-30T12:00:00Z' }],
  invites: [],
  generated_at: '2026-11-30T12:00:00Z',
}

describe('teamService', () => {
  beforeEach(() => {
    db.rpc.mockReset()
  })

  it('carrega o snapshot pela RPC sem filtrar no cliente', async () => {
    db.rpc.mockResolvedValue({ data: snapshot, error: null })
    await expect(getTeamSnapshot()).resolves.toEqual(snapshot)
    expect(db.rpc).toHaveBeenCalledWith('list_team_snapshot', {})
  })

  it('repassa a frase pt-BR da RPC em vez da mensagem genérica', async () => {
    db.rpc.mockResolvedValue({
      data: null,
      error: { message: 'Esta conta já pertence a uma equipe.' },
    })
    await expect(createOwnTeam('Outra')).rejects.toThrow('Esta conta já pertence a uma equipe.')
  })

  it('cria equipe devolvendo o uuid', async () => {
    db.rpc.mockResolvedValue({ data: 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa', error: null })
    await expect(createOwnTeam('  Ber Studio  ')).resolves.toBe('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa')
    expect(db.rpc).toHaveBeenCalledWith('create_own_team', { p_name: 'Ber Studio' })
  })

  it('falha quando a RPC de valor retorna null sem erro', async () => {
    db.rpc.mockResolvedValue({ data: null, error: null })
    await expect(createTeamInvite('irmao@ber.dev')).rejects.toThrow(
      'O servidor retornou uma resposta vazia. Tente novamente.',
    )
  })

  it('aceita convite passando o token cru', async () => {
    db.rpc.mockResolvedValue({ data: 'team-uuid', error: null })
    await expect(acceptTeamInvite('abc123')).resolves.toBe('team-uuid')
    expect(db.rpc).toHaveBeenCalledWith('accept_team_invite', { p_token: 'abc123' })
  })

  it('normaliza os quatro argumentos de find_lead_conflict', async () => {
    db.rpc.mockResolvedValue({ data: [], error: null })
    await expect(findLeadConflict({ phone: '21 99999-0000' })).resolves.toEqual([])
    expect(db.rpc).toHaveBeenCalledWith('find_lead_conflict', {
      p_phone: '21 99999-0000',
      p_whatsapp: null,
      p_email: null,
      p_instagram: null,
    })
  })

  it('revoga convite sem exigir corpo de resposta', async () => {
    db.rpc.mockResolvedValue({ data: null, error: null })
    await expect(revokeTeamInvite('i1')).resolves.toBeUndefined()
    expect(db.rpc).toHaveBeenCalledWith('revoke_team_invite', { p_invite_id: 'i1' })
  })

  it('preview usa a RPC e devolve o jsonb', async () => {
    db.rpc.mockResolvedValue({
      data: { team_name: 'Ber Studio', invited_by_name: null, email: 'x@y.z', status: 'pending', expires_at: 'e', is_mine: false },
      error: null,
    })
    await expect(previewTeamInvite('tok')).resolves.toMatchObject({ team_name: 'Ber Studio' })
  })

  it('rename propaga erro de equipe inativa', async () => {
    db.rpc.mockResolvedValue({ data: null, error: { message: 'Nenhuma equipe ativa para esta conta.' } })
    await expect(renameTeam('Novo')).rejects.toThrow('Nenhuma equipe ativa para esta conta.')
  })
})
```

- [ ] **Step 2: Rodar e confirmar a falha**

Run: `npm test src/services/teamService.test.ts`
Expected: FAIL — `Failed to resolve import "./teamService"`.

- [ ] **Step 3: Implementar o serviço**

Criar `src/services/teamService.ts`:

```ts
import { requireSupabase, throwDbError } from '../lib/db'
import type { CreatedTeamInvite, InvitePreview, LeadConflict, TeamSnapshot } from '../types/team'

// Frases levantadas pelas RPCs de equipe (Seção 4 da 0011). Preservá-las é o que
// faz a UI explicar "esta conta já tem equipe" em vez de "Registro duplicado.".
const TEAM_DOMAIN_ERRORS = [
  'Sessão autenticada necessária.',
  'Esta conta já pertence a uma equipe.',
  'Esta conta já pertence a outra equipe.',
  'Nenhuma equipe ativa para esta conta.',
  'Ative sua equipe antes de convidar pessoas.',
  'Informe um nome de equipe com pelo menos 2 caracteres.',
  'Informe um e-mail válido para o convite.',
  'Essa pessoa já é membro da equipe.',
  'Já existe um convite pendente para esse e-mail.',
  'Convite não encontrado ou não está mais pendente.',
  'Convite inválido.',
  'Este convite já foi utilizado ou revogado.',
  'Este convite expirou. Peça um novo ao administrador.',
  'Este convite foi emitido para outro e-mail.',
] as const

function handleRpcError(error: { message: string } | null): void {
  if (!error) return
  const domain = TEAM_DOMAIN_ERRORS.find((message) => error.message.includes(message))
  if (domain) throw new Error(domain)
  throwDbError(error)
}

async function callRpc<T>(name: string, args: Record<string, unknown>): Promise<T> {
  const { data, error } = await requireSupabase().rpc(name, args)
  handleRpcError(error)
  if (data === null || data === undefined) {
    throw new Error('O servidor retornou uma resposta vazia. Tente novamente.')
  }
  return data as T
}

async function callVoidRpc(name: string, args: Record<string, unknown>): Promise<void> {
  const { error } = await requireSupabase().rpc(name, args)
  handleRpcError(error)
}

export async function getTeamSnapshot(): Promise<TeamSnapshot> {
  return await callRpc<TeamSnapshot>('list_team_snapshot', {})
}

export async function createOwnTeam(name: string): Promise<string> {
  return await callRpc<string>('create_own_team', { p_name: name.trim() })
}

export async function renameTeam(name: string): Promise<void> {
  await callVoidRpc('rename_team', { p_name: name.trim() })
}

export async function createTeamInvite(email: string): Promise<CreatedTeamInvite> {
  return await callRpc<CreatedTeamInvite>('create_team_invite', { p_email: email.trim() })
}

export async function revokeTeamInvite(inviteId: string): Promise<void> {
  await callVoidRpc('revoke_team_invite', { p_invite_id: inviteId })
}

export async function previewTeamInvite(token: string): Promise<InvitePreview> {
  return await callRpc<InvitePreview>('preview_team_invite', { p_token: token })
}

export async function acceptTeamInvite(token: string): Promise<string> {
  return await callRpc<string>('accept_team_invite', { p_token: token })
}

export async function findLeadConflict(input: {
  phone?: string | null
  whatsapp?: string | null
  email?: string | null
  instagram?: string | null
}): Promise<LeadConflict[]> {
  const { data, error } = await requireSupabase().rpc('find_lead_conflict', {
    p_phone: input.phone?.trim() || null,
    p_whatsapp: input.whatsapp?.trim() || null,
    p_email: input.email?.trim() || null,
    p_instagram: input.instagram?.trim() || null,
  })
  handleRpcError(error)
  return (data ?? []) as LeadConflict[]
}
```

`find_lead_conflict` devolve `[]` (nunca null) e o time-out de rede não é tratado aqui — o formulário chama com debounce e descarta respostas velhas na Task 11.

- [ ] **Step 4: Rodar e confirmar GREEN**

Run: `npm test src/services/teamService.test.ts`
Expected: PASS — 9 testes.

- [ ] **Step 5: Escrever o teste do provider (RED)**

Criar `src/components/teams/TeamProvider.test.tsx`:

```tsx
// @vitest-environment jsdom
import type { Session } from '@supabase/supabase-js'
import { cleanup, render, screen, waitFor } from '@testing-library/react'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { AuthContext } from '../auth/authContext'
import { useTeamContext } from '../../hooks/useTeamContext'
import { getTeamSnapshot } from '../../services/teamService'
import type { TeamSnapshot } from '../../types/team'
import { TeamProvider } from './TeamProvider'

vi.mock('../../services/teamService', () => ({ getTeamSnapshot: vi.fn() }))

const snapshot: TeamSnapshot = {
  team: {
    id: 'team-1', name: 'Ber Studio', founder_user_id: 'u1',
    created_at: '2026-11-30T12:00:00Z', updated_at: '2026-11-30T12:00:00Z',
  },
  members: [{ user_id: 'u1', email: 'eu@ber.dev', full_name: 'Bernardo', role: 'admin', joined_at: '2026-11-30T12:00:00Z' }],
  invites: [],
  generated_at: '2026-11-30T12:00:00Z',
}

function Probe() {
  const { team, members, loading, error } = useTeamContext()
  if (loading) return <p>carregando</p>
  if (error) return <p>{error}</p>
  return <p>{`${team?.name ?? 'sem equipe'} / ${members.length}`}</p>
}

function renderWithSession(session: Session | null) {
  return render(
    <AuthContext.Provider value={{ session, user: session?.user ?? null, loading: false, signOut: vi.fn() }}>
      <TeamProvider>
        <Probe />
      </TeamProvider>
    </AuthContext.Provider>,
  )
}

const session = { user: { id: 'u1', email: 'eu@ber.dev' } } as unknown as Session

describe('TeamProvider', () => {
  afterEach(() => cleanup())
  beforeEach(() => {
    vi.mocked(getTeamSnapshot).mockReset()
  })

  it('não consulta o banco sem sessão', async () => {
    renderWithSession(null)
    await waitFor(() => expect(screen.getByText('sem equipe / 0')).toBeTruthy())
    expect(getTeamSnapshot).not.toHaveBeenCalled()
  })

  it('carrega o snapshot uma vez autenticado', async () => {
    vi.mocked(getTeamSnapshot).mockResolvedValue(snapshot)
    renderWithSession(session)
    await waitFor(() => expect(screen.getByText('Ber Studio / 1')).toBeTruthy())
    expect(getTeamSnapshot).toHaveBeenCalledTimes(1)
  })

  it('expõe a mensagem de falha em vez de esconder o erro', async () => {
    vi.mocked(getTeamSnapshot).mockRejectedValue(new Error('Falha de conexão com o Supabase. Verifique sua internet.'))
    renderWithSession(session)
    await waitFor(() => expect(screen.queryByText(/Falha de conexão/)).toBeTruthy())
  })
})
```

O projeto não usa `@testing-library/jest-dom` — as asserções são `getByText(...).toBeTruthy()` / `queryByText(...)` `toBeNull()`, como em `src/layouts/AppLayout.test.tsx`, e cada suíte chama `cleanup()` no `afterEach`.

- [ ] **Step 6: Rodar e confirmar a falha**

Run: `npm test src/components/teams/TeamProvider.test.tsx`
Expected: FAIL — `Failed to resolve import "./TeamProvider"`.

- [ ] **Step 7: Implementar contexto, provider e hook**

Criar `src/components/teams/teamContext.ts`:

```ts
import { createContext } from 'react'
import type { Team, TeamInvite, TeamMember, TeamSnapshot } from '../../types/team'

export interface TeamContextValue {
  snapshot: TeamSnapshot | null
  team: Team | null
  members: TeamMember[]
  invites: TeamInvite[]
  loading: boolean
  error: string | null
  refresh: () => Promise<void>
}

export const TeamContext = createContext<TeamContextValue | null>(null)
```

Criar `src/hooks/useTeamContext.ts`:

```ts
import { useContext } from 'react'
import { TeamContext, type TeamContextValue } from '../components/teams/teamContext'

export function useTeamContext(): TeamContextValue {
  const context = useContext(TeamContext)
  if (!context) throw new Error('useTeamContext deve ser usado dentro de <TeamProvider>.')
  return context
}
```

Criar `src/components/teams/TeamProvider.tsx`:

```tsx
import { useCallback, useEffect, useState, type ReactNode } from 'react'
import { useAuth } from '../../hooks/useAuth'
import { getTeamSnapshot } from '../../services/teamService'
import type { TeamSnapshot } from '../../types/team'
import { TeamContext, type TeamContextValue } from './teamContext'

const FALLBACK_ERROR = 'Não foi possível carregar a equipe.'

export function TeamProvider({ children }: { children: ReactNode }) {
  const { session } = useAuth()
  const userId = session?.user.id ?? null
  const [snapshot, setSnapshot] = useState<TeamSnapshot | null>(null)
  const [loading, setLoading] = useState(false)
  const [error, setError] = useState<string | null>(null)

  const load = useCallback(async () => {
    if (!userId) return
    setLoading(true)
    setError(null)
    try {
      setSnapshot(await getTeamSnapshot())
    } catch (e) {
      setSnapshot(null)
      setError(e instanceof Error ? e.message : FALLBACK_ERROR)
    } finally {
      setLoading(false)
    }
  }, [userId])

  useEffect(() => {
    if (!userId) {
      setSnapshot(null)
      setError(null)
      setLoading(false)
      return
    }
    void load()
  }, [userId, load])

  const value: TeamContextValue = {
    snapshot,
    team: snapshot?.team ?? null,
    members: snapshot?.members ?? [],
    invites: snapshot?.invites ?? [],
    loading,
    error,
    refresh: load,
  }

  return <TeamContext.Provider value={value}>{children}</TeamContext.Provider>
}
```

Depender de `userId` (string) e não do objeto `session` evita re-buscar a cada `onAuthStateChange` com a mesma conta. O provider **não** checa `isSupabaseConfigured`: sem configuração não há sessão, e `getTeamSnapshot` já falha com a mensagem de `requireSupabase`.

- [ ] **Step 8: Montar o provider na árvore**

Em `src/main.tsx`, importar e envolver `ToastProvider` — a ordem fica `AuthProvider → TeamProvider → ToastProvider` para que qualquer filho (inclusive o gate da Task 9) leia equipe e toast juntos:

```tsx
import { TeamProvider } from './components/teams/TeamProvider'
// ...
        <AuthProvider>
          <TeamProvider>
            <ToastProvider>
              <AppRoutes />
            </ToastProvider>
          </TeamProvider>
        </AuthProvider>
```

- [ ] **Step 9: Gate da task**

Run: `npm test && npm run build && npm run lint`
Expected: suíte verde (inclusive WP3), build e lint com exit 0.

- [ ] **Step 10: Commit local de checkpoint (somente após autorização explícita do usuário; nunca push)**

```bash
git add src/services/teamService.ts src/services/teamService.test.ts src/components/teams src/hooks/useTeamContext.ts src/main.tsx
git commit -m "feat: adicionar serviço e contexto de equipe"
```

---

### Task 8: Página `/equipe` (criar equipe, membros, convites)

**Files:**
- Create: `src/pages/TeamPage.tsx`
- Test: `src/pages/TeamPage.test.tsx`
- Modify: `src/layouts/AppLayout.tsx:3-6` (ícone) e `:33-43` (item de navegação)
- Modify: `src/routes/AppRoutes.tsx:24` (import) e `:53` (rota)

**Interfaces:**
- Consumes: `useTeamContext()` → `{ team, members, invites, loading, error, refresh }` (Task 7); `createOwnTeam`, `renameTeam`, `createTeamInvite`, `revokeTeamInvite` (Task 7); `teamInviteUrl`, `buildInviteEmailDraft`, `formatInviteExpiry`, `inviteDisplayStatus`, `TEAM_INVITE_STATUS_LABELS`, `type CreatedTeamInvite`, `type Team`, `type TeamInvite` (Task 1); `useAuth()`, `useToast()`, `Button`, `Card`, `Input`, `Skeleton`.
- Produces: `TeamPage` (componente exportado por nome) e a rota `/equipe`. A Task 9 usa a mesma página como destino pós-aceite; a Task 9 também lê `team`/`members` do contexto para o card de Configurações.

- [ ] **Step 1: Escrever os testes da página (RED)**

Criar `src/pages/TeamPage.test.tsx`:

```tsx
// @vitest-environment jsdom
import { act, cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { TeamContext, type TeamContextValue } from '../components/teams/teamContext'
import { ToastContext } from '../hooks/useToast'
import { createOwnTeam, createTeamInvite, renameTeam, revokeTeamInvite } from '../services/teamService'
import type { Team } from '../types/team'
import { TeamPage } from './TeamPage'

vi.mock('../services/teamService', () => ({
  createOwnTeam: vi.fn(),
  renameTeam: vi.fn(),
  createTeamInvite: vi.fn(),
  revokeTeamInvite: vi.fn(),
}))
vi.mock('../hooks/useAuth', () => ({
  useAuth: () => ({ user: { id: 'u1', email: 'eu@ber.dev' }, session: null, loading: false, signOut: vi.fn() }),
}))

const team: Team = {
  id: 'team-1', name: 'Ber Studio', founder_user_id: 'u1',
  created_at: '2026-11-20T12:00:00Z', updated_at: '2026-11-20T12:00:00Z',
}

function contextValue(overrides: Partial<TeamContextValue> = {}): TeamContextValue {
  return {
    snapshot: { team, members: [], invites: [], generated_at: '2026-11-30T12:00:00Z' },
    team,
    members: [
      { user_id: 'u1', email: 'eu@ber.dev', full_name: 'Bernardo', role: 'admin', joined_at: '2026-11-20T12:00:00Z' },
      { user_id: 'u2', email: 'irmao@ber.dev', full_name: null, role: 'admin', joined_at: '2026-11-21T12:00:00Z' },
    ],
    invites: [
      {
        id: 'i1', email: 'amigo@ber.dev', role: 'admin', status: 'pending',
        created_at: '2026-11-20T12:00:00Z', accepted_at: null, invited_by_name: 'Bernardo',
        expires_at: '2026-12-20T12:00:00Z',
      },
      {
        id: 'i2', email: 'velho@ber.dev', role: 'admin', status: 'pending',
        created_at: '2026-11-01T12:00:00Z', accepted_at: null, invited_by_name: 'Bernardo',
        expires_at: '2026-11-08T12:00:00Z',
      },
    ],
    loading: false,
    error: null,
    refresh: vi.fn().mockResolvedValue(undefined),
    ...overrides,
  }
}

function renderPage(value: TeamContextValue) {
  return render(
    <ToastContext.Provider value={{ toast: vi.fn() }}>
      <TeamContext.Provider value={value}>
        <TeamPage />
      </TeamContext.Provider>
    </ToastContext.Provider>,
  )
}

describe('TeamPage', () => {
  afterEach(() => cleanup())
  beforeEach(() => {
    vi.clearAllMocks()
  })

  it('pede o nome da equipe quando ainda não existe equipe', () => {
    renderPage(contextValue({ team: null, snapshot: null, members: [], invites: [] }))
    expect(screen.getByLabelText('Nome da equipe')).toBeTruthy()
    expect(screen.getByRole('button', { name: 'Criar equipe' }).hasAttribute('disabled')).toBe(true)
  })

  it('cria a equipe com o nome digitado e recarrega o snapshot', async () => {
    const value = contextValue({ team: null, snapshot: null, members: [], invites: [] })
    vi.mocked(createOwnTeam).mockResolvedValue('team-1')
    renderPage(value)
    fireEvent.change(screen.getByLabelText('Nome da equipe'), { target: { value: 'Ber Studio' } })
    await act(async () => {
      fireEvent.click(screen.getByRole('button', { name: 'Criar equipe' }))
    })
    await waitFor(() => expect(createOwnTeam).toHaveBeenCalledWith('Ber Studio'))
    expect(value.refresh).toHaveBeenCalledTimes(1)
  })

  it('mostra membros pelo nome ou e-mail e o status real de cada convite', () => {
    renderPage(contextValue())
    expect(screen.getByText('Bernardo')).toBeTruthy()
    expect(screen.getByText('irmao@ber.dev')).toBeTruthy()
    // i1 expira em dezembro, i2 já passou do expires_at: o rótulo vem de inviteDisplayStatus,
    // não do status cru da tabela.
    expect(screen.getByText(/Pendente · expira em/)).toBeTruthy()
    expect(screen.getByText(/Expirado · expira em/)).toBeTruthy()
    expect(screen.getAllByRole('button', { name: /^Revogar convite para/ }).length).toBe(1)
  })

  it('gera convite e apresenta o link com o token cru', async () => {
    vi.mocked(createTeamInvite).mockResolvedValue({
      invite_id: 'i3', token: 'abc123def456', email: 'amigo@ber.dev',
      expires_at: '2026-12-07T12:00:00Z',
    })
    renderPage(contextValue())
    fireEvent.change(screen.getByLabelText('E-mail para convidar'), { target: { value: ' amigo@ber.dev ' } })
    await act(async () => {
      fireEvent.click(screen.getByRole('button', { name: 'Gerar convite' }))
    })
    await waitFor(() => expect(createTeamInvite).toHaveBeenCalledWith('amigo@ber.dev'))
    const link = screen.getByLabelText('Link do convite') as HTMLInputElement
    expect(link.value).toContain('/convite/abc123def456')
    expect(link.readOnly).toBe(true)
    const mailto = screen.getByRole('link', { name: 'Abrir rascunho de e-mail' })
    expect(mailto.getAttribute('href')?.startsWith('mailto:amigo@ber.dev?subject=')).toBe(true)
  })

  it('renomeia a equipe', async () => {
    vi.mocked(renameTeam).mockResolvedValue(undefined)
    const value = contextValue()
    renderPage(value)
    fireEvent.change(screen.getByLabelText('Nome da equipe'), { target: { value: 'Carboni Studio' } })
    await act(async () => {
      fireEvent.click(screen.getByRole('button', { name: 'Salvar nome' }))
    })
    await waitFor(() => expect(renameTeam).toHaveBeenCalledWith('Carboni Studio'))
    expect(value.refresh).toHaveBeenCalledTimes(1)
  })

  it('revoga o convite pelo id', async () => {
    vi.mocked(revokeTeamInvite).mockResolvedValue(undefined)
    const value = contextValue()
    renderPage(value)
    await act(async () => {
      fireEvent.click(screen.getByRole('button', { name: 'Revogar convite para amigo@ber.dev' }))
    })
    await waitFor(() => expect(revokeTeamInvite).toHaveBeenCalledWith('i1'))
    expect(value.refresh).toHaveBeenCalledTimes(1)
  })
})
```

- [ ] **Step 2: Rodar e confirmar a falha**

Run: `npm test src/pages/TeamPage.test.tsx`
Expected: FAIL — `Failed to resolve import "./TeamPage"`.

- [ ] **Step 3: Implementar a página**

Criar `src/pages/TeamPage.tsx`:

```tsx
import { useEffect, useState, type FormEvent } from 'react'
import { KeyRound, Mail, UsersRound } from 'lucide-react'
import { Button } from '../components/ui/Button'
import { Card } from '../components/ui/Card'
import { Input } from '../components/ui/Input'
import { Skeleton } from '../components/ui/Skeleton'
import { useAuth } from '../hooks/useAuth'
import { useTeamContext } from '../hooks/useTeamContext'
import { useToast } from '../hooks/useToast'
import {
  buildInviteEmailDraft,
  formatInviteExpiry,
  inviteDisplayStatus,
  teamInviteUrl,
} from '../lib/teams'
import {
  createOwnTeam,
  createTeamInvite,
  renameTeam,
  revokeTeamInvite,
} from '../services/teamService'
import { TEAM_INVITE_STATUS_LABELS, type CreatedTeamInvite } from '../types/team'

type BusyAction = 'create' | 'rename' | 'invite' | 'revoke'

export function TeamPage() {
  const { team, members, invites, loading, error, refresh } = useTeamContext()
  const { user } = useAuth()
  const { toast } = useToast()
  const [teamName, setTeamName] = useState('')
  const [renameValue, setRenameValue] = useState('')
  const [inviteEmail, setInviteEmail] = useState('')
  const [lastInvite, setLastInvite] = useState<CreatedTeamInvite | null>(null)
  const [busy, setBusy] = useState<BusyAction | null>(null)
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

  return (
    <div className="flex flex-col gap-5">
      <div>
        <h1 className="font-display text-xl font-bold text-ink">Equipe</h1>
        <p className="mt-1 text-sm text-muted">
          {members.length} {members.length === 1 ? 'pessoa' : 'pessoas'} {members.length === 1 ? 'compartilha' : 'compartilham'} os mesmos cadastros.
        </p>
      </div>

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
                <p className="text-sm text-ink">{member.full_name ?? member.email ?? 'Membro sem nome'}</p>
                {/* Sem full_name o rótulo já é o e-mail; repetir a linha duplicaria o mesmo texto. */}
                {member.full_name ? (
                  <p className="text-xs text-muted">{member.email ?? 'e-mail indisponível'}</p>
                ) : null}
              </div>
              <span className="text-xs text-muted">
                {member.user_id === team.founder_user_id ? 'Fundador · ' : ''}
                {member.user_id === user?.id ? 'você · ' : ''}
                entrou em {formatInviteExpiry(member.joined_at)}
              </span>
            </li>
          ))}
        </ul>
        <p className="mt-3 text-xs text-muted/70">
          Remover um membro não está disponível nesta versão: excluir contas afetaria o histórico das
          linhas que ele criou. Isso entra no pacote de Segurança.
        </p>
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
              Expira em {formatInviteExpiry(lastInvite.expires_at)} e só pode ser usado uma vez, pelo e-mail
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
                      {TEAM_INVITE_STATUS_LABELS[status]} · expira em {formatInviteExpiry(invite.expires_at)}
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
```

Notas de decisão:

- `Button` dentro de `<a>` seria HTML inválido; o rascunho de e-mail é um `<a>` com as mesmas medidas do botão "Sair" do cabeçalho (`src/layouts/AppLayout.tsx:247-253`: `h-9`, `rounded-xl`, `border-line`, `gap-2`, `text-sm`), trocando `bg-elevated` por `bg-surface` porque o link vive dentro de um bloco já colorido.
- Copiar o link é feito pelo `<Input readOnly>` com `onFocus` → `select()`, não por `navigator.clipboard`: a API de clipboard nem sempre existe no jsdom nem em `http://` sem origem segura, e um botão "Copiado!" mentiria quando falhasse.
- Revogar não usa `ConfirmDialog`: a ação fecha um convite pendente e gerar outro custa um clique. Excluir dado é diferente e continua confirmado.
- `status === 'pending'` vem de `inviteDisplayStatus`, então convite vencido aparece como "Expirado" sem botão.
- `dot` do `Card` só aceita `'mint' | 'lime' | 'pink' | 'accent' | 'danger' | 'muted'` (`src/components/ui/StatusDot.tsx:3`): o azul do tema se escreve `accent`, não `blue`. `ToastContextValue` tem apenas `toast` (`src/hooks/useToast.ts:5-7`), então o Provider de teste recebe `{ toast: vi.fn() }`.
- `Button` já desabilita quando `loading` está true (`src/components/ui/Button.tsx:37`), por isso cada ação tem o próprio `busy` e nenhum botão precisa de `disabled` adicional além da validação de campo.

- [ ] **Step 4: Rodar e confirmar GREEN**

Run: `npm test src/pages/TeamPage.test.tsx`
Expected: PASS — 14 testes (os 11 desta task, mais os 3 que a `task-8-fix2-brief.md` acrescentou: 2 do
portão `loading && !team` (N-5) e 1 do singular em `:179` (N-6)).

- [ ] **Step 5: Registrar rota e item de navegação**

Em `src/routes/AppRoutes.tsx`, adicionar o import junto dos demais (após a linha 24) e a rota dentro do `AppLayout` (antes de `/configuracoes`):

```tsx
import { TeamPage } from '../pages/TeamPage'
// ...
          <Route path="/equipe" element={<TeamPage />} />
          <Route path="/configuracoes" element={<SettingsPage />} />
```

Em `src/layouts/AppLayout.tsx`, incluir `UsersRound` na importação de `lucide-react` e o item entre Relatórios e Configurações:

```ts
const navItems: NavItem[] = [
  { label: 'Dashboard', icon: LayoutDashboard, to: '/' },
  { label: 'Leads', icon: Users, to: '/leads' },
  { label: 'Oportunidades', icon: Target, to: '/oportunidades' },
  { label: 'Pipeline', icon: FolderKanban, to: '/pipeline' },
  { label: 'Clientes', icon: Users, to: '/clientes' },
  { label: 'Projetos', icon: FolderKanban, to: '/projetos' },
  { label: 'Financeiro', icon: Wallet, to: '/financeiro' },
  { label: 'Relatórios', icon: BarChart3, to: '/relatorios' },
  { label: 'Equipe', icon: UsersRound, to: '/equipe' },
  { label: 'Configurações', icon: Settings, to: '/configuracoes' },
]
```

O mesmo arquivo de teste tem `src/layouts/AppLayout.test.tsx:186-201`, que compara as duas listas de
navegação **por valor e por ordem** (`getByRole('navigation')` e os rótulos esperados). Renomear o título do
caso de `exibe os nove links navegáveis` para `exibe os dez links navegáveis` e inserir `'Equipe'` /
`'/equipe'` na nona posição das duas arrays — nenhuma outra mudança no arquivo.

- [ ] **Step 6: Cobrir a rota no teste de rotas**

`src/routes/AppRoutes.test.tsx` mocka todas as páginas renderizadas pelo layout (linhas 33-58) e falha se qualquer `console.error`/`console.warn` aparecer (linhas 70-76). Sem o mock, a rota nova puxaria o módulo real de `TeamPage` → `teamService` → `lib/supabase`. Adicionar o mock junto dos demais (depois da linha 43) e a rota na lista do `it.each` (linha 96):

```tsx
vi.mock('../pages/TeamPage', () => ({ TeamPage: () => <h1>Equipe</h1> }))
```

```tsx
    ['/configuracoes', 'Configurações'],
    ['/equipe', 'Equipe'],
```

- [ ] **Step 7: Gate da task**

Run: `npm test && npm run build && npm run lint`
Expected: suíte verde, build e lint exit 0. `npm test src/layouts/AppLayout.test.tsx` só continua verde se o
Step 5 tiver atualizado as duas arrays do caso de navegação (linhas 186-201) — ele compara rótulos e destinos
por ordem exata, não apenas consulta itens existentes.

- [ ] **Step 8: Commit local de checkpoint (somente após autorização explícita do usuário; nunca push)**

```bash
git add src/pages/TeamPage.tsx src/pages/TeamPage.test.tsx src/routes/AppRoutes.tsx src/routes/AppRoutes.test.tsx src/layouts/AppLayout.tsx
git commit -m "feat: adicionar página de equipe com membros e convites"
```

---

### Task 9: Aviso de conta sem equipe + card de equipe em Configurações

**Files:**
- Create: `src/components/teams/TeamNotice.tsx`
- Test: `src/components/teams/TeamNotice.test.tsx`
- Modify: `src/layouts/AppLayout.tsx:256-257` (banner entre `</header>` e `<main>`; re-medido depois do commit da Task 8 — era `255-256` e deslocou +1 com o item de nav `Equipe` em `:42`. Ancorar pelo conteúdo: a linha `</header>` seguida de `<main className="dot-grid flex-1 p-4 md:p-8">`)
- Modify: `src/layouts/AppLayout.test.tsx:8` (import) e `:23-35` (Provider no harness)
- Modify: `src/pages/SettingsPage.tsx:1-11` (imports) e `:93` (card depois de Perfil)
- Test: `src/pages/SettingsPage.test.tsx` (mock do contexto + dois casos)

**Interfaces:**
- Consumes: `useTeamContext()` → `{ team, members, loading, error }` (Task 7); `TeamContext`/`TeamContextValue` (Task 7); `Link` de `react-router-dom`; `Card` com `title`/`dot` (`src/components/ui/Card.tsx:6-9`).
- Produces: `TeamNotice` (exportado por nome, usado só por `AppLayout`). Nenhuma outra task consome.

- [ ] **Step 1: Escrever o teste do aviso (RED)**

Criar `src/components/teams/TeamNotice.test.tsx`:

```tsx
// @vitest-environment jsdom
import { cleanup, render, screen } from '@testing-library/react'
import { MemoryRouter } from 'react-router-dom'
import { afterEach, describe, expect, it } from 'vitest'
import { TeamContext, type TeamContextValue } from './teamContext'
import { TeamNotice } from './TeamNotice'

function renderNotice(overrides: Partial<TeamContextValue> = {}) {
  const value: TeamContextValue = {
    snapshot: null,
    team: null,
    members: [],
    invites: [],
    loading: false,
    error: null,
    refresh: async () => {},
    ...overrides,
  }
  return render(
    <MemoryRouter>
      <TeamContext.Provider value={value}>
        <TeamNotice />
      </TeamContext.Provider>
    </MemoryRouter>,
  )
}

describe('TeamNotice', () => {
  afterEach(() => cleanup())

  it('avisa quando a carga terminou e a conta não tem equipe', () => {
    renderNotice()
    const notice = screen.getByRole('status')
    expect(notice.textContent).toContain('ainda não pertence a uma equipe')
    expect(notice.querySelector('a')?.getAttribute('href')).toBe('/equipe')
  })

  it('some quando existe equipe ativa', () => {
    renderNotice({
      snapshot: {
        team: {
          id: 'team-1', name: 'Ber Studio', founder_user_id: 'u1',
          created_at: '2026-11-20T12:00:00Z', updated_at: '2026-11-20T12:00:00Z',
        },
        members: [], invites: [], generated_at: '2026-11-30T12:00:00Z',
      },
      team: {
        id: 'team-1', name: 'Ber Studio', founder_user_id: 'u1',
        created_at: '2026-11-20T12:00:00Z', updated_at: '2026-11-20T12:00:00Z',
      },
    })
    expect(screen.queryByRole('status')).toBeNull()
  })

  it('não aparece enquanto o snapshot carrega nem quando a carga falhou', () => {
    renderNotice({ loading: true })
    expect(screen.queryByRole('status')).toBeNull()
    cleanup()
    renderNotice({ error: 'Falha de conexão com o Supabase. Verifique sua internet.' })
    expect(screen.queryByRole('status')).toBeNull()
  })
})
```

- [ ] **Step 2: Rodar e confirmar a falha**

Run: `npm test src/components/teams/TeamNotice.test.tsx`
Expected: FAIL — `Failed to resolve import "./TeamNotice"`.

- [ ] **Step 3: Implementar o aviso**

Criar `src/components/teams/TeamNotice.tsx`:

```tsx
import { Link } from 'react-router-dom'
import { UsersRound } from 'lucide-react'
import { useTeamContext } from '../../hooks/useTeamContext'

export function TeamNotice() {
  const { team, loading, error } = useTeamContext()
  // A migration 0011 dá uma equipe a todo dono de dados antigo, então este caso só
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
```

Em `src/layouts/AppLayout.tsx`, importar junto dos demais componentes (depois da linha 9) e renderizar entre o fechamento do `header` (linha 256) e o `<main>` (linha 257):

```tsx
import { TeamNotice } from '../components/teams/TeamNotice'
// ...
        </header>
        <TeamNotice />
        <main className="dot-grid flex-1 p-4 md:p-8">
```

- [ ] **Step 4: Ajustar o harness de `AppLayout.test.tsx`**

`useTeamContext()` lança fora do Provider (decisão da Task 7), e o arquivo já falha se algo chamar `console.error` — a guarda está no `afterEach` de `src/layouts/AppLayout.test.tsx:46-51` (`expect(consoleError).not.toHaveBeenCalled()`), com os spies instalados no `beforeEach` de `:55-58`. Adicionar o import depois da linha 8 e envolver o `MemoryRouter` na função `renderLayout` (linhas 23-35):

```tsx
import { TeamContext, type TeamContextValue } from '../components/teams/teamContext'

const teamContext: TeamContextValue = {
  snapshot: null,
  team: null,
  members: [],
  invites: [],
  loading: false,
  error: null,
  refresh: async () => {},
}

function renderLayout(initialEntries = ['/'], followupsPage: ReactNode = <div>Follow-ups</div>) {
  return render(
    <ToastContext.Provider value={{ toast }}>
      <TeamContext.Provider value={teamContext}>
        <MemoryRouter initialEntries={initialEntries}>
          {/* rotas iguais às atuais */}
        </MemoryRouter>
      </TeamContext.Provider>
    </ToastContext.Provider>,
  )
}
```

Com `team: null` o aviso aparece em todos os casos do arquivo — nenhum teste atual consulta `role="status"` do layout, mas se algum consultar, trocar para um `team` preenchido no caso específico.

- [ ] **Step 5: Rodar e confirmar GREEN**

Run: `npm test src/components/teams/TeamNotice.test.tsx src/layouts/AppLayout.test.tsx`
Expected: PASS — 3 testes novos + a suíte do layout intacta.

- [ ] **Step 6: Escrever o teste do card em Configurações (RED)**

Em `src/pages/SettingsPage.test.tsx`, importar o contexto junto dos outros imports (linha 6-7), declarar os dois valores logo abaixo de `const signOut = vi.fn()` (linha 28) e transformar `renderPage`/`renderLoaded` (linhas 40-57) em funções que aceitam o valor do contexto com padrão **sem equipe** — assim os 12 casos existentes (contados
por `grep -c "  it(" src/pages/SettingsPage.test.tsx`) continuam chamando `renderLoaded()` sem argumento e só
o caso novo vê equipe:

```tsx
import { TeamContext, type TeamContextValue } from '../components/teams/teamContext'

const noTeamValue: TeamContextValue = {
  snapshot: null, team: null, members: [], invites: [],
  loading: false, error: null, refresh: async () => {},
}

const teamValue: TeamContextValue = {
  snapshot: {
    team: {
      id: 'team-1', name: 'Ber Studio', founder_user_id: 'ana-1',
      created_at: '2026-11-20T12:00:00Z', updated_at: '2026-11-20T12:00:00Z',
    },
    members: [
      { user_id: 'ana-1', email: 'ana@exemplo.com', full_name: 'Ana', role: 'admin', joined_at: '2026-11-20T12:00:00Z' },
      { user_id: 'bruno-1', email: 'bruno@exemplo.com', full_name: null, role: 'admin', joined_at: '2026-11-21T12:00:00Z' },
    ],
    invites: [],
    generated_at: '2026-11-30T12:00:00Z',
  },
  team: {
    id: 'team-1', name: 'Ber Studio', founder_user_id: 'ana-1',
    created_at: '2026-11-20T12:00:00Z', updated_at: '2026-11-20T12:00:00Z',
  },
  members: [
    { user_id: 'ana-1', email: 'ana@exemplo.com', full_name: 'Ana', role: 'admin', joined_at: '2026-11-20T12:00:00Z' },
    { user_id: 'bruno-1', email: 'bruno@exemplo.com', full_name: null, role: 'admin', joined_at: '2026-11-21T12:00:00Z' },
  ],
  invites: [],
  loading: false,
  error: null,
  refresh: async () => {},
}

function renderPage(value: TeamContextValue = noTeamValue) {
  return render(
    <MemoryRouter initialEntries={['/configuracoes']}>
      <AuthContext.Provider value={{ session: null, user, loading: false, signOut }}>
        <TeamContext.Provider value={value}>
          <ToastContext.Provider value={{ toast }}>
            <Routes>
              <Route path="/configuracoes" element={<SettingsPage />} />
            </Routes>
          </ToastContext.Provider>
        </TeamContext.Provider>
      </AuthContext.Provider>
    </MemoryRouter>,
  )
}

async function renderLoaded(value: TeamContextValue = noTeamValue) {
  renderPage(value)
  await screen.findByRole('heading', { name: 'Configurações' })
}
```

Caso novo, dentro de `describe('SettingsPage carregamento e perfil', …)`:

```tsx
  it('resume a equipe atual com os membros e leva para a página de equipe', async () => {
    await renderLoaded(teamValue)
    expect(screen.getByText('Ber Studio')).toBeTruthy()
    expect(screen.getByText(/2 pessoas compartilham estes cadastros/)).toBeTruthy()
    expect(screen.getByText(/Ana, bruno@exemplo\.com/)).toBeTruthy()
    expect(screen.getByRole('link', { name: /Gerenciar equipe/ }).getAttribute('href')).toBe('/equipe')
  })

  it('oferece criar equipe quando a conta ainda não tem equipe', async () => {
    await renderLoaded()
    expect(screen.getByText(/Sua conta ainda não tem equipe/)).toBeTruthy()
    expect(screen.getByRole('link', { name: 'Criar equipe' }).getAttribute('href')).toBe('/equipe')
  })
```

Os dois casos abaixo são o que a revisão da task exigiu depois (`task-9-rev1.md`, I-1): sem eles o card
afirma "não tem equipe" exatamente no estado em que toda conta está enquanto a `0011` não é aplicada —
falha de leitura e conta-sem-equipe publicam o mesmo `team === null`, e só `error`/`loading` os distingue.

```tsx
  it('não afirma que a conta não tem equipe enquanto a equipe carrega', async () => {
    await renderLoaded({ ...noTeamValue, loading: true })
    expect(screen.queryByText(/Sua conta ainda não tem equipe/)).toBeNull()
    expect(screen.getByText(/Ainda não foi possível confirmar a equipe/)).toBeTruthy()
  })

  it('não afirma que a conta não tem equipe quando a carga da equipe falhou', async () => {
    await renderLoaded({ ...noTeamValue, error: 'Não foi possível concluir a operação. Tente novamente.' })
    expect(screen.queryByText(/Sua conta ainda não tem equipe/)).toBeNull()
    expect(screen.getByText(/Ainda não foi possível confirmar a equipe/)).toBeTruthy()
  })
```

E três asserções que a revisão pinou no caso de resumo (elas não criam caso novo, criam poder de morte):
o heading `screen.getByRole('heading', { name: 'Equipe' })` (o `Card` renderiza o título como `<h2>`,
`src/components/ui/Card.tsx:19`), um caso de **um** membro asertando `/1 pessoa compartilha estes cadastros/`
(o plural fixo em `:103` era agramatical no singular — medido em `t9fix1-*`), e a queda para `'sem nome'`
com um membro sem `full_name` **e** sem `email` (`src/types/team.ts:15` admite `email: string | null`).

- [ ] **Step 7: Rodar e confirmar a falha**

Run: `npm test src/pages/SettingsPage.test.tsx`
Expected: FAIL nos quatro casos novos — `Unable to find an element with the text: Ber Studio`,
`Unable to find an element with the text: /Sua conta ainda não tem equipe/` e os dois
`expected <p…>Sua conta ainda não tem equipe…</p> to be null`. Os 12 casos anteriores continuam passando.

- [ ] **Step 8: Implementar o card**

Em `src/pages/SettingsPage.tsx`, importar `Link` e `UsersRound`, ler o contexto e inserir o card entre o card `Perfil` (termina na linha 93) e o de preços:

```tsx
import { Link } from 'react-router-dom'
import { Save, UsersRound } from 'lucide-react'
import { useTeamContext } from '../hooks/useTeamContext'
// ...
  const { team, members, loading: teamLoading, error: teamError } = useTeamContext()
// ...
      <Card title="Equipe" dot="pink">
        {team ? (
          <>
            <p className="text-sm text-ink">{team.name}</p>
            <p className="mt-1 text-xs text-muted">
              {members.length} {members.length === 1 ? 'pessoa' : 'pessoas'}
              {' '}{members.length === 1 ? 'compartilha' : 'compartilham'} estes cadastros:
              {' '}{members.map((member) => member.full_name ?? member.email ?? 'sem nome').join(', ')}.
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
```

Não pôr `role="status"` no ramo neutro: o banner site-wide da mesma task já é a região viva, e dois
`role="status"` por tela é ruído para leitor de tela.

- [ ] **Step 9: Rodar e confirmar GREEN**

Run: `npm test src/pages/SettingsPage.test.tsx`
Expected: PASS — os 12 casos atuais mais os 4 novos (18 no arquivo).

- [ ] **Step 10: Gate da task**

Run: `npm test && npm run build && npm run lint`
Expected: suíte verde, build e lint exit 0.

- [ ] **Step 11: Commit local de checkpoint (somente após autorização explícita do usuário; nunca push)**

```bash
git add src/components/teams/TeamNotice.tsx src/components/teams/TeamNotice.test.tsx src/layouts/AppLayout.tsx src/layouts/AppLayout.test.tsx src/pages/SettingsPage.tsx src/pages/SettingsPage.test.tsx
git commit -m "feat: sinalizar conta sem equipe e resumir equipe nas configurações"
```

**Decisão registrada:** não há bloqueio de escrita quando `team === null` (um `TeamGate` que desabilitasse formulários em todas as páginas). `list_team_snapshot()` devolve `team: null` em vez de erro, então o aviso basta para explicar o estado; se o usuário tentar cadastrar mesmo assim, o RPC de escrita levanta `Nenhuma equipe ativa para esta conta.` e o serviço devolve essa frase literal (Task 7). Bloquear preventivamente exigiria tocar em 8 páginas sem ganho de segurança — o banco já é a fronteira.

---

### Task 10: Página pública de convite + criação de conta

**Files:**
- Create: `src/pages/TeamInvitationPage.tsx`
- Create: `src/pages/SignupPage.tsx`
- Test: `src/pages/TeamInvitationPage.test.tsx`
- Test: `src/pages/SignupPage.test.tsx`
- Modify: `src/services/authService.ts:6-18` (`translateAuthError` + `signUp`)
- Test: `src/services/authService.test.ts` (novo — `translateAuthError` como função pura. É um dos **dois**
  serviços de `src/services/` sem arquivo de teste hoje; o outro é `digitalCheckService`, fora deste escopo —
  medido por `for f in src/services/*.ts; do case "$f" in *.test.ts) continue;; esac; [ -f "${f%.ts}.test.ts" ] || echo "$f"; done`
  — sem o `case` o glob casa os próprios `.test.ts` e a lista sai mentirosa)
- Modify: `src/pages/LoginPage.tsx:1-18` (links e `?next=`) e `:86-88` (cópia)
- Modify: `src/routes/AppRoutes.tsx:31-33` (rotas públicas)
- Modify: `src/routes/AppRoutes.test.tsx:33`+ (bloco de `vi.mock('../pages/…')`, que começa na 33 e hoje passa da 45 porque a Task 8 acrescentou `TeamPage` na 44) e `:131-139` (o `it.each` das rotas públicas — `/login` na 132, `/status` na 133, fechamento `])` na 134; re-medido em `t10-anchors.log`, o intervalo `129-137` contava o `})` do teste anterior)

**Interfaces:**
- Consumes: `previewTeamInvite(token): Promise<InvitePreview>` e `acceptTeamInvite(token): Promise<string>` (Task 7); `formatInviteExpiry`, `teamInviteUrl` (Task 1); `useAuth()` → `{ session, user, loading, signOut }`; `useTeamContext().refresh` (Task 7); `AuthContext` de `src/components/auth/authContext.ts`.
- Produces: `TeamInvitationPage`, `SignupPage` (exportados por nome), `signUp(email, password, fullName): Promise<{ needsConfirmation: boolean }>` em `src/services/authService.ts`, e a convenção de query string `?next=<caminho-interno>` em `/login`. Nenhuma task posterior depende de `signUp` além dos testes.

- [ ] **Step 1: Escrever o teste da página de convite (RED)**

Criar `src/pages/TeamInvitationPage.test.tsx`:

```tsx
// @vitest-environment jsdom
import { act, cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react'
import type { Session, User } from '@supabase/supabase-js'
import { MemoryRouter, Route, Routes } from 'react-router-dom'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { AuthContext } from '../components/auth/authContext'
import { TeamContext, type TeamContextValue } from '../components/teams/teamContext'
import type { InvitePreview } from '../types/team'
import { acceptTeamInvite, previewTeamInvite } from '../services/teamService'
import { TeamInvitationPage } from './TeamInvitationPage'

vi.mock('../services/teamService', () => ({
  previewTeamInvite: vi.fn(),
  acceptTeamInvite: vi.fn(),
}))

const pending: InvitePreview = {
  team_name: 'Ber Studio',
  invited_by_name: 'Bernardo',
  email: 'irmao@ber.dev',
  status: 'pending',
  expires_at: '2026-12-07T12:00:00Z',
  is_mine: false,
}

function renderPage(session: Session | null) {
  const refresh = vi.fn(async () => {})
  const teamValue: TeamContextValue = {
    snapshot: null, team: null, members: [], invites: [],
    loading: false, error: null, refresh,
  }
  const user = (session ? { id: 'u2', email: 'irmao@ber.dev' } : null) as User | null
  return {
    refresh,
    result: render(
      <MemoryRouter initialEntries={['/convite/abcdef0123456789abcdef0123456789']}>
        <AuthContext.Provider value={{ session, user, loading: false, signOut: vi.fn() }}>
          <TeamContext.Provider value={teamValue}>
            <Routes>
              <Route path="/convite/:token" element={<TeamInvitationPage />} />
              <Route path="/equipe" element={<h1>Equipe</h1>} />
            </Routes>
          </TeamContext.Provider>
        </AuthContext.Provider>
      </MemoryRouter>,
    ),
  }
}

afterEach(() => cleanup())
beforeEach(() => vi.clearAllMocks())

describe('TeamInvitationPage', () => {
  it('mostra quem convidou e para qual e-mail quando não há sessão', async () => {
    vi.mocked(previewTeamInvite).mockResolvedValue(pending)
    renderPage(null)
    expect(await screen.findByText('Ber Studio')).toBeTruthy()
    expect(previewTeamInvite).toHaveBeenCalledWith('abcdef0123456789abcdef0123456789')
    expect(screen.getByText(/irmao@ber\.dev/)).toBeTruthy()
    expect(screen.getByRole('link', { name: /Criar conta/ }).getAttribute('href'))
      .toContain('/criar-conta?email=irmao%40ber.dev')
    expect(screen.getByRole('link', { name: /Já tenho conta/ }).getAttribute('href'))
      .toBe('/login?next=%2Fconvite%2Fabcdef0123456789abcdef0123456789')
  })

  it('explica o convite quando ele já não está pendente', async () => {
    vi.mocked(previewTeamInvite).mockResolvedValue({ ...pending, status: 'revoked' })
    renderPage(null)
    expect(await screen.findByRole('heading', { name: 'Convite indisponível' })).toBeTruthy()
    expect(screen.getByText(/está revogado/i)).toBeTruthy()
    expect(screen.queryByRole('button', { name: /Aceitar convite/ })).toBeNull()
  })

  it('traduz a falha do convite e não oferece aceitar', async () => {
    vi.mocked(previewTeamInvite).mockRejectedValue(new Error('Convite inválido.'))
    renderPage(null)
    expect(await screen.findByText('Convite inválido.')).toBeTruthy()
    expect(screen.queryByRole('button', { name: /Aceitar convite/ })).toBeNull()
  })

  it('pede outra conta quando o e-mail convidado não é o da sessão', async () => {
    vi.mocked(previewTeamInvite).mockResolvedValue(pending)
    renderPage({ user: { id: 'u-x', email: 'outro@ber.dev' } } as unknown as Session)
    expect(await screen.findByText(/convite foi emitido para outro e-mail/)).toBeTruthy()
    expect(screen.getByText(/irmao@ber\.dev/)).toBeTruthy()
    expect(screen.queryByRole('button', { name: /Aceitar convite/ })).toBeNull()
    expect(screen.getByRole('button', { name: /Sair desta conta/ })).toBeTruthy()
  })

  it('aceita o convite, recarrega o snapshot e leva para /equipe', async () => {
    vi.mocked(previewTeamInvite).mockResolvedValue({ ...pending, is_mine: true })
    vi.mocked(acceptTeamInvite).mockResolvedValue('team-1')
    const { refresh } = renderPage({ user: { id: 'u2', email: 'irmao@ber.dev' } } as unknown as Session)
    await act(async () => {
      fireEvent.click(await screen.findByRole('button', { name: /Aceitar convite/ }))
    })
    await waitFor(() => expect(acceptTeamInvite).toHaveBeenCalledWith('abcdef0123456789abcdef0123456789'))
    await waitFor(() => expect(refresh).toHaveBeenCalledTimes(1))
    expect(await screen.findByRole('heading', { name: 'Equipe' })).toBeTruthy()
  })

  it('mantém a página e mostra o erro quando o aceite falha', async () => {
    vi.mocked(previewTeamInvite).mockResolvedValue({ ...pending, is_mine: true })
    vi.mocked(acceptTeamInvite).mockRejectedValue(new Error('Esta conta já pertence a uma equipe.'))
    const { refresh } = renderPage({ user: { id: 'u2', email: 'irmao@ber.dev' } } as unknown as Session)
    await act(async () => {
      fireEvent.click(await screen.findByRole('button', { name: /Aceitar convite/ }))
    })
    expect(await screen.findByText('Esta conta já pertence a uma equipe.')).toBeTruthy()
    expect(refresh).not.toHaveBeenCalled()
  })
})
```

- [ ] **Step 2: Rodar e confirmar a falha**

Run: `npm test src/pages/TeamInvitationPage.test.tsx`
Expected: FAIL — `Failed to resolve import "./TeamInvitationPage"`.

- [ ] **Step 3: Implementar a página de convite**

Criar `src/pages/TeamInvitationPage.tsx`:

```tsx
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
```

Por que `refresh()` antes de navegar: o `TeamProvider` da Task 7 reage à troca de `user.id`, e um convite
aceito não troca o usuário. Sem o refresh, `/equipe` ainda veria `team: null` e mostraria o formulário de
criar equipe — que o banco recusaria com "Esta conta já pertence a uma equipe.".

`TriangleAlert` já é usado em `src/pages/LoginPage.tsx:3`, então não é um ícone novo. O `role="alert"` fica
no `<div>` interno do Card (e não no Card) para o anúncio ser a mensagem, não o título.
- [ ] **Step 4: Rodar e confirmar GREEN**

Run: `npm test src/pages/TeamInvitationPage.test.tsx`
Expected: PASS — 6 testes.

- [ ] **Step 5: Escrever o teste da página de criação de conta (RED)**

Criar `src/pages/SignupPage.test.tsx`:

```tsx
// @vitest-environment jsdom
import { act, cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react'
import { MemoryRouter, Route, Routes } from 'react-router-dom'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { signUp } from '../services/authService'
import { SignupPage } from './SignupPage'

vi.mock('../services/authService', () => ({
  signUp: vi.fn(),
}))

const token = 'abcdef0123456789abcdef0123456789'

function renderPage(path = `/criar-conta?email=irmao%40ber.dev&invite=${token}`) {
  return render(
    <MemoryRouter initialEntries={[path]}>
      <Routes>
        <Route path="/criar-conta" element={<SignupPage />} />
        <Route path="/convite/:token" element={<h1>Convite</h1>} />
        <Route path="/" element={<h1>Dashboard</h1>} />
      </Routes>
    </MemoryRouter>,
  )
}

afterEach(() => cleanup())
beforeEach(() => vi.clearAllMocks())

describe('SignupPage', () => {
  it('pré-preenche o e-mail vindo do convite', async () => {
    renderPage()
    expect((await screen.findByLabelText('E-mail') as HTMLInputElement).value).toBe('irmao@ber.dev')
  })

  it('não chama o serviço quando as senhas diferem', async () => {
    renderPage('/criar-conta')
    fireEvent.change(screen.getByLabelText('Nome'), { target: { value: 'Irmão' } })
    fireEvent.change(screen.getByLabelText('E-mail'), { target: { value: 'a@b.dev' } })
    fireEvent.change(screen.getByLabelText('Senha'), { target: { value: 'secret123' } })
    fireEvent.change(screen.getByLabelText('Repetir senha'), { target: { value: 'secret124' } })
    await act(async () => {
      fireEvent.click(screen.getByRole('button', { name: 'Criar conta' }))
    })
    expect(screen.getByRole('alert').textContent).toContain('As senhas não coincidem.')
    expect(signUp).not.toHaveBeenCalled()
  })

  // Um caso por validação: o `handleSubmit` do Step 8 sai em ordem (nome → e-mail → senha →
  // confirmação), então um teste sem nome preencher jamais veria 'As senhas não coincidem.'.
  it('exige nome antes de chamar o serviço', async () => {
    renderPage('/criar-conta')
    fireEvent.change(screen.getByLabelText('E-mail'), { target: { value: 'a@b.dev' } })
    fireEvent.change(screen.getByLabelText('Senha'), { target: { value: 'secret123' } })
    fireEvent.change(screen.getByLabelText('Repetir senha'), { target: { value: 'secret123' } })
    await act(async () => {
      fireEvent.click(screen.getByRole('button', { name: 'Criar conta' }))
    })
    expect(screen.getByRole('alert').textContent).toContain('Informe seu nome')
    expect(signUp).not.toHaveBeenCalled()
  })

  it('não afirma que a conta está pronta quando a confirmação de e-mail falta', async () => {
    vi.mocked(signUp).mockResolvedValue({ needsConfirmation: true })
    renderPage('/criar-conta')
    fireEvent.change(screen.getByLabelText('Nome'), { target: { value: 'Irmão' } })
    fireEvent.change(screen.getByLabelText('E-mail'), { target: { value: 'irmao@ber.dev' } })
    fireEvent.change(screen.getByLabelText('Senha'), { target: { value: 'secret123' } })
    fireEvent.change(screen.getByLabelText('Repetir senha'), { target: { value: 'secret123' } })
    await act(async () => {
      fireEvent.click(screen.getByRole('button', { name: 'Criar conta' }))
    })
    await waitFor(() => expect(signUp).toHaveBeenCalledWith('irmao@ber.dev', 'secret123', 'Irmão'))
    expect(await screen.findByText(/confirmação de e-mail/)).toBeTruthy()
    expect(screen.getByRole('link', { name: /Voltar para o convite/ }).getAttribute('href'))
      .toBe(`/convite/${token}`)
    expect(screen.queryByRole('heading', { name: 'Dashboard' })).toBeNull()
  })

  it('entra direto quando o projeto não exige confirmação e não há convite', async () => {
    vi.mocked(signUp).mockResolvedValue({ needsConfirmation: false })
    renderPage('/criar-conta')
    fireEvent.change(screen.getByLabelText('Nome'), { target: { value: 'Amigo' } })
    fireEvent.change(screen.getByLabelText('E-mail'), { target: { value: 'amigo@ber.dev' } })
    fireEvent.change(screen.getByLabelText('Senha'), { target: { value: 'secret123' } })
    fireEvent.change(screen.getByLabelText('Repetir senha'), { target: { value: 'secret123' } })
    await act(async () => {
      fireEvent.click(screen.getByRole('button', { name: 'Criar conta' }))
    })
    expect(await screen.findByRole('heading', { name: 'Dashboard' })).toBeTruthy()
  })

  it('mostra a mensagem do servidor sem maquiar', async () => {
    vi.mocked(signUp).mockRejectedValue(new Error('Este e-mail já tem uma conta.'))
    renderPage('/criar-conta')
    fireEvent.change(screen.getByLabelText('Nome'), { target: { value: 'Amigo' } })
    fireEvent.change(screen.getByLabelText('E-mail'), { target: { value: 'amigo@ber.dev' } })
    fireEvent.change(screen.getByLabelText('Senha'), { target: { value: 'secret123' } })
    fireEvent.change(screen.getByLabelText('Repetir senha'), { target: { value: 'secret123' } })
    await act(async () => {
      fireEvent.click(screen.getByRole('button', { name: 'Criar conta' }))
    })
    expect(await screen.findByRole('alert').textContent).toContain('Este e-mail já tem uma conta.')
  })
})
```

- [ ] **Step 6: Rodar e confirmar a falha**

Run: `npm test src/pages/SignupPage.test.tsx`
Expected: FAIL — `Failed to resolve import "./SignupPage"`.

- [ ] **Step 7: Adicionar `signUp` ao serviço**

Em `src/services/authService.ts`, ampliar `translateAuthError` (linhas 6-12) com as frases do fluxo de
cadastro e acrescentar a função. As frases vêm do host de auth do Supabase e são comparadas por
`includes` — o mesmo padrão das linhas 7-10:

```ts
export function translateAuthError(message: string): string {
  if (message.includes('Invalid login credentials')) return 'E-mail ou senha incorretos.'
  if (message.includes('Email not confirmed')) return 'E-mail ainda não confirmado. Verifique sua caixa de entrada.'
  if (message.includes('rate limit')) return 'Muitas tentativas. Aguarde um momento e tente novamente.'
  if (message.includes('already been registered')) return 'Este e-mail já tem uma conta.'
  if (message.includes('Password should be at least')) return 'A senha precisa ter pelo menos 6 caracteres.'
  if (message.includes('Invalid email address')) return 'E-mail inválido.'
  if (message.includes('Signups not allowed')) return 'Cadastro de contas está desativado neste projeto. Peça ao administrador.'
  if (message.includes('Failed to fetch') || message.includes('fetch')) return 'Falha de conexão com o Supabase. Verifique a URL e sua internet.'
  return 'Não foi possível concluir. Tente novamente.'
}
```

O `return` final muda de `'Não foi possível entrar. Tente novamente.'` para o texto neutro acima:
`signIn` continua com a própria mensagem porque o ramo de erro dele é o `Email not confirmed` /
`Invalid login credentials`, capturados antes. **Nenhum teste de página cobre essa função** —
`SignupPage.test.tsx` faz `vi.mock('../services/authService', …)` e injeta a frase já traduzida, então
`translateAuthError` nunca executa lá. Criar `src/services/authService.test.ts` chamando a função
diretamente, sem mock do módulo: uma asserção por frase mapeada (as quatro existentes mais as quatro novas
de cadastro) e um caso de mensagem desconhecida caindo no fallback neutro — **9 casos** na contagem do plano
(quatro + quatro + o fallback; a frase `Failed to fetch`/`fetch` conta como uma). Se a medição der outro
número, reportar o medido em vez de ajustar a lista de frases. É também o primeiro teste de
`authService` do repositório — `digitalCheckService` é o único serviço de `src/services/` ainda sem arquivo.

```ts
export async function signUp(
  email: string,
  password: string,
  fullName: string,
): Promise<{ needsConfirmation: boolean }> {
  if (!supabase) throw new Error(NOT_CONFIGURED)
  const { data, error } = await supabase.auth.signUp({
    email,
    password,
    // O trigger handle_new_user (supabase/migrations/0001_profiles.sql:34-42) copia exatamente
    // esta chave para public.profiles.full_name. Sem ela o membro aparece sem nome para a equipe.
    options: { data: { full_name: fullName } },
  })
  if (error) throw new Error(translateAuthError(error.message))
  return { needsConfirmation: !data.session }
}
```

- [ ] **Step 8: Implementar a página de criação de conta**

Criar `src/pages/SignupPage.tsx`:

```tsx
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

  if (done && !inviteToken) return <Navigate to="/" replace />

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
```

- [ ] **Step 9: Suportar `?next=` no login**

Em `src/pages/LoginPage.tsx`, ler a query e validar que o destino é interno. Sem a checagem,
`/login?next=https://exemplo.tld` viraria um redirecionamento aberto a partir de um link de e-mail
que terceiros podem forjar:

```tsx
import { Link, Navigate, useNavigate, useSearchParams } from 'react-router-dom'

function internalNext(raw: string | null): string | null {
  if (!raw) return null
  if (!raw.startsWith('/')) return null
  if (raw.startsWith('//') || raw.startsWith('/\\')) return null
  return raw
}
```

```tsx
export function LoginPage() {
  const { session, loading } = useAuth()
  const navigate = useNavigate()
  const [params] = useSearchParams()
  const next = internalNext(params.get('next'))
  // ...
  if (!loading && session) return <Navigate to={next ?? '/'} replace />
```

e dentro de `handleSubmit`, depois do `await signIn(...)` (linha 31), trocar para:

```tsx
      await signIn(email.trim(), password)
      navigate(next ?? '/', { replace: true })
```

Por fim trocar a nota das linhas 86-88 e adicionar o link de cadastro:

```tsx
        <p className="mt-4 text-xs text-muted/70">
          Entrar exige conta confirmada. Se você recebeu um convite de equipe, crie sua conta com o
          mesmo e-mail do convite.{' '}
          <Link to="/criar-conta" className="text-accent underline underline-offset-2">
            Criar conta
          </Link>
        </p>
```

- [ ] **Step 10: Rotas**

Em `src/routes/AppRoutes.tsx`, adicionar os imports (depois da linha 6) e as duas rotas públicas
dentro do bloco `AuthLayout` (linhas 31-33):

```tsx
import { SignupPage } from '../pages/SignupPage'
import { TeamInvitationPage } from '../pages/TeamInvitationPage'
// ...
      <Route element={<AuthLayout />}>
        <Route path="/login" element={<LoginPage />} />
        <Route path="/criar-conta" element={<SignupPage />} />
        <Route path="/convite/:token" element={<TeamInvitationPage />} />
      </Route>
```

Em `src/routes/AppRoutes.test.tsx`, mockar as páginas no bloco de `vi.mock('../pages/…')` que começa na linha
33 (hoje passa da 45 — a Task 8 pôs `TeamPage` na 44) e ampliar a lista de
rotas públicas do `it.each` (linhas 131-139: `/login` na 132, `/status` na 133):

```tsx
vi.mock('../pages/SignupPage', () => ({ SignupPage: () => <h1>Criar conta</h1> }))
vi.mock('../pages/TeamInvitationPage', () => ({ TeamInvitationPage: () => <h1>Convite</h1> }))
```

```tsx
  it.each([
    ['/login', 'Login'],
    ['/criar-conta', 'Criar conta'],
    ['/convite/abcdef0123456789abcdef0123456789', 'Convite'],
    ['/status', 'Status do Supabase'],
  ])('%s é uma rota pública', (path, heading) => {
```

**Aviso operacional (registrar no relatório da task, não é bloqueio):** `/criar-conta` é a primeira rota
pública do app que cria linha em `auth.users` — hoje não existe cadastro no repo. Consequências no plano
gratuito, que precisam continuar visíveis para o usuário:

- Qualquer pessoa com a URL pode tentar criar conta. Isso **não** dá acesso a dados da equipe: a conta nova
  fica sem `team_id`, `current_user_team_id()` devolve `null` e todas as policies por `is_team_member`
  negam; o card em `/configuracoes` e o aviso da Task 9 mostram "sem equipe". O custo real é de cota
  (e-mails de confirmação e MAU do plano gratuito) e de contas órfãs.
- Manter **Confirm email** ligado no painel do Supabase é parte da entrega — o fluxo já trata
  `needsConfirmation` (Step 8) e a página avisa que falta confirmar. Desligar a confirmação transformaria a
  rota em auto-cadastro aberto.
- Não há bloqueio de captcha nem lista de permitidos: isso exigiria serviço pago ou Edge Function com
  segredo, ambos fora das restrições do projeto. Se o usuário quiser fechar a rota depois, a mudança é
  local (remover a linha `<Route path="/criar-conta" …>` de `src/routes/AppRoutes.tsx` e passar a criar
  contas pelo painel), e o `translateAuthError` já devolve "Cadastro de contas está desativado neste
  projeto. Peça ao administrador." quando o painel bloquear.

- [ ] **Step 11: Gate da task**

Run: `npm test -- src/pages/TeamInvitationPage.test.tsx src/pages/SignupPage.test.tsx src/services/authService.test.ts src/routes/AppRoutes.test.tsx && npm run build`
Expected: os quatro arquivos verdes, build exit 0. **A suíte completa (`npm test`) e o `oxlint` são gate do
controlador**, não do implementador: duas suítas Vitest concurrentes deadlockam neste repo (testes verdes,
exit 1) e o controlador é quem a roda. Usar sempre `npm test --` com `--` antes de `-t`/caminhos — sem o
`--` o npm engole a flag e o comando roda o arquivo inteiro em vez do caso.
`src/pages/LoginPage.tsx` não tem teste próprio no
repo (só `AuthLayout.test.tsx` cobre a casca), então o `?next=` é verificado no smoke autenticado
multiusuário da Task 16 (casos 3 e 4) com os dois navegadores/contas.

- [ ] **Step 12: Commit local de checkpoint (somente após autorização explícita do usuário; nunca push)**

```bash
git add src/pages/TeamInvitationPage.tsx src/pages/TeamInvitationPage.test.tsx src/pages/SignupPage.tsx src/pages/SignupPage.test.tsx src/services/authService.ts src/services/authService.test.ts src/pages/LoginPage.tsx src/routes/AppRoutes.tsx src/routes/AppRoutes.test.tsx
git commit -m "feat: adicionar convite de equipe público e criação de conta"
```

---

### Task 11: Duplicidade de equipe visível no formulário de lead

**Files:**
- Modify: `src/services/leadService.ts:1` (import) e `:143-163` (`createLead`, `updateLead`)
- Modify: `src/components/leads/LeadForm.tsx:1-51` (imports/estado), `:54-69` (efeito), `:240` (bloco JSX)
- Test: `src/services/leadService.test.ts` (`insert` no fake + 2 casos novos)
- Test: `src/components/leads/LeadForm.test.tsx` (mock de `teamService` + 4 casos novos)

**Interfaces:**
- Consumes: `parseDuplicateError`, `duplicateErrorMessage`, `DUPLICATE_FIELD_LABELS` (Task 6, `src/lib/duplicate-checks.ts`); `findLeadConflict(input: { phone?: string | null; email?: string | null; instagram?: string | null }): Promise<LeadConflict[]>` (Task 7, `src/services/teamService.ts:72-76`); `LeadConflict` com `owner_name: string | null` (Task 1); `UNKNOWN_AUTHOR_LABEL` (Task 1).
- Produces: `createLead`/`updateLead` passam a rejeitar com a frase literal
  `Já existe um lead com este <campo>: "<nome>" (cadastrado por <autor>). Edite o registro existente em vez de criar um novo.`
  quando o trigger bloqueia (em vez do genérico `Não foi possível concluir a operação. Tente novamente.`). A cópia do aviso em
  tela é `Este contato já está na equipe`. Nenhum outro task consome símbolos novos.

- [ ] **Step 1: Escrever o RED do serviço**

Duas mudanças no harness existente de `src/services/leadService.test.ts`:

1. Linha 6 — acrescentar `createLead` à lista importada:

```ts
import { createLead, findDuplicateCandidates, listLeads, updateLead } from './leadService'
```

2. Dentro de `class FakeQuery`, logo depois do método `update(values: …)` (que hoje ocupa as linhas
   **83-86** — `:186-189` é o spread de `makeStoredLead`, não do fake), adicionar `insert` — o fake hoje só sabe
   atualizar, e `createLead` chama `.insert(...).select().single()`:

```ts
  insert(values: Record<string, unknown>): this {
    this.client.updates.push(values)
    return this
  }
```

Depois, no fim do arquivo, adicionar os dois casos:

```ts
describe('duplicidade de equipe no save', () => {
  it('traduz a mensagem do trigger em aviso acionável com autor', async () => {
    client = new FakeSupabase([])
    client.error = {
      message: 'Lead duplicado na equipe: phone já cadastrado como "Barbearia Norte" por Carlos.',
    }
    vi.mocked(requireSupabase).mockReturnValue(client as unknown as SupabaseClient)

    await expect(createLead({ ...emptyLeadDraft(), name: 'Barbearia Norte' })).rejects.toThrow(
      'Já existe um lead com este Telefone ou WhatsApp: "Barbearia Norte" (cadastrado por Carlos). ' +
        'Edite o registro existente em vez de criar um novo.',
    )
  })

  it('mantém a tradução genérica para erros que não são duplicidade', async () => {
    client = new FakeSupabase([])
    client.error = { message: 'permission denied for table leads' }
    vi.mocked(requireSupabase).mockReturnValue(client as unknown as SupabaseClient)

    await expect(updateLead('lead-1', { ...emptyLeadDraft(), name: 'Barbearia Norte' })).rejects.toThrow(
      'Sem permissão no banco. Verifique se a migration foi executada (grants/RLS).',
    )
  })
})
```

- [ ] **Step 2: Rodar e confirmar o RED**

Run: `npm test -- src/services/leadService.test.ts`
Expected: FAIL — hoje `createLead`/`updateLead` chamam `throwDbError`, e como a frase do trigger não
contém `duplicate key`, o primeiro caso recebe `Não foi possível concluir a operação. Tente novamente.`
em vez da mensagem acionável. O segundo caso já passa (é regressão de que nada mais mudou).

- [ ] **Step 3: Implementar o passthrough no serviço**

`src/services/leadService.ts:1` passa a importar o parse e um helper local é criado junto de
`normalizeDraft`:

```ts
import { requireSupabase, throwDbError } from '../lib/db'
import { duplicateErrorMessage, parseDuplicateError } from '../lib/duplicate-checks'
```

```ts
function throwLeadError(error: { message: string } | null): void {
  if (!error) return
  const duplicate = parseDuplicateError(error.message)
  if (duplicate) throw new Error(duplicateErrorMessage(duplicate))
  throwDbError(error)
}
```

Substituir `throwDbError(error)` por `throwLeadError(error)` **somente** em `createLead`
(`:143-148`) e `updateLead` (`:150-163`). Os demais `throwDbError` ficam como estão: `getLead`,
`deleteLead`, `setLeadStatus` e `findDuplicateCandidates` não podem produzir conflito de
identificador — o trigger exclui a própria linha (`l.id is distinct from new.id`), então uma
mudança de status por `setLeadStatus` dispara o trigger `BEFORE UPDATE` e não encontra nada.

- [ ] **Step 4: Rodar e confirmar o GREEN do serviço**

Run: `npm test -- src/services/leadService.test.ts`
Expected: PASS — os 110 casos atuais mais os 2 novos (112 no arquivo).

- [ ] **Step 5: Escrever o RED do formulário**

`src/components/leads/LeadForm.test.tsx` hoje mocka apenas `leadService` e `settingsService`
(`:7-14`). Estender o hoisted e adicionar o mock do `teamService`, além do reset:

```ts
const { createLead, updateLead, findDuplicateCandidates, findLeadConflict, getSettings } = vi.hoisted(() => ({
  createLead: vi.fn(),
  updateLead: vi.fn(),
  findDuplicateCandidates: vi.fn(),
  findLeadConflict: vi.fn(),
  getSettings: vi.fn(),
}))
vi.mock('../../services/leadService', () => ({ createLead, updateLead, findDuplicateCandidates }))
vi.mock('../../services/teamService', () => ({ findLeadConflict }))
```

As importações do topo do arquivo (`:2-5`) ficam assim — `LeadConflict` vem de `../../types/team`,
não de `../../types/lead`:

```ts
import { emptyLeadDraft, type Lead, type LeadWrite } from '../../types/lead'
import type { LeadConflict } from '../../types/team'
```

No `beforeEach` (`:59-67`) acrescentar `findLeadConflict.mockReset().mockResolvedValue([])` junto dos
outros resets (as quatro mocks já estão em `:7-14`, e `emptyLeadDraft` já é importado na linha 4). Os 4
casos novos:

```ts
  it('avisa que o contato já pertence à equipe enquanto o usuário digita', async () => {
    const conflict: LeadConflict = {
      field: 'phone',
      lead_id: 'lead-9',
      lead_name: 'Barbearia Norte',
      status: 'novo',
      owner_id: 'uu-2',
      owner_name: 'Carlos',
    }
    findLeadConflict.mockResolvedValue([conflict])
    renderForm()

    fireEvent.change(screen.getByLabelText('Telefone'), { target: { value: '11 99999-0000' } })

    const link = await screen.findByRole('link', { name: /Barbearia Norte/ }, { timeout: 3000 })
    expect(link.getAttribute('href')).toBe('/leads/lead-9')
    expect(screen.getByText(/Este contato já está na equipe/)).toBeTruthy()
    expect(link.textContent).toContain('Carlos')
    expect(link.textContent).toContain('Telefone ou WhatsApp')
  })

  it('descarta a resposta de uma consulta mais antiga', async () => {
    const stale = deferred<LeadConflict[]>()
    const current = deferred<LeadConflict[]>()
    findLeadConflict.mockReturnValueOnce(stale.promise).mockReturnValueOnce(current.promise)
    renderForm()

    fireEvent.change(screen.getByLabelText('Telefone'), { target: { value: '11999990000' } })
    await waitFor(() => expect(findLeadConflict).toHaveBeenCalledTimes(1), { timeout: 2000 })
    fireEvent.change(screen.getByLabelText('Telefone'), { target: { value: '11999990001' } })
    await waitFor(() => expect(findLeadConflict).toHaveBeenCalledTimes(2), { timeout: 2000 })

    await act(async () => {
      current.resolve([])
      await current.promise
    })
    await act(async () => {
      stale.resolve([{
        field: 'phone', lead_id: 'lead-9', lead_name: 'Barbearia Norte',
        status: 'novo', owner_id: 'uu-2', owner_name: 'Carlos',
      }])
      await stale.promise
    })

    expect(screen.queryByText(/Este contato já está na equipe/)).toBeNull()
    expect(findLeadConflict).toHaveBeenLastCalledWith({
      phone: '11999990001', whatsapp: '', email: '', instagram: '',
    })
  })

  // Espelho do caso acima: a resposta atrasada não pode apagar um aviso que já está na tela.
  it('não apaga o aviso quando a consulta antiga responde depois da atual', async () => {
    const stale = deferred<LeadConflict[]>()
    const current = deferred<LeadConflict[]>()
    findLeadConflict.mockReturnValueOnce(stale.promise).mockReturnValueOnce(current.promise)
    renderForm()

    fireEvent.change(screen.getByLabelText('Telefone'), { target: { value: '11999990000' } })
    await waitFor(() => expect(findLeadConflict).toHaveBeenCalledTimes(1), { timeout: 2000 })
    fireEvent.change(screen.getByLabelText('Telefone'), { target: { value: '11999990001' } })
    await waitFor(() => expect(findLeadConflict).toHaveBeenCalledTimes(2), { timeout: 2000 })

    await act(async () => {
      current.resolve([{
        field: 'phone', lead_id: 'lead-9', lead_name: 'Barbearia Norte',
        status: 'novo', owner_id: 'uu-2', owner_name: 'Carlos',
      }])
      await current.promise
    })
    await waitFor(() => expect(screen.getByText(/Este contato já está na equipe/)).toBeTruthy(), { timeout: 2000 })

    await act(async () => {
      stale.resolve([])
      await stale.promise
    })

    expect(screen.getByText(/Este contato já está na equipe/)).toBeTruthy()
    expect(screen.getByRole('link', { name: /Barbearia Norte/ })).toBeTruthy()
  })

  it('ignora o conflito que é o próprio lead em edição', async () => {
    const pending = deferred<LeadConflict[]>()
    findLeadConflict.mockReturnValue(pending.promise)
    renderForm({ leadId: lead.id })

    fireEvent.change(screen.getByLabelText('E-mail'), { target: { value: 'ber@exemplo.com' } })
    await waitFor(() => expect(findLeadConflict).toHaveBeenCalledTimes(1), { timeout: 2000 })

    await act(async () => {
      pending.resolve([{
        field: 'email', lead_id: lead.id, lead_name: lead.name,
        status: 'novo', owner_id: 'uu-1', owner_name: 'Bernardo',
      }])
      await pending.promise
    })

    expect(screen.queryByText(/Este contato já está na equipe/)).toBeNull()
  })

  it('mostra a mensagem do banco quando o cadastro é bloqueado', async () => {
    createLead.mockRejectedValue(new Error(
      'Já existe um lead com este Instagram: "Studio Pilates" (cadastrado por Ana). ' +
        'Edite o registro existente em vez de criar um novo.',
    ))
    const { onSaved } = renderForm()

    fireEvent.click(screen.getByRole('button', { name: 'Cadastrar lead' }))

    const alert = await screen.findByRole('alert')
    expect(alert.textContent).toContain('Studio Pilates')
    expect(onSaved).not.toHaveBeenCalled()
  })
```

Os quatro casos vão **dentro** do `describe('LeadForm', …)` existente, antes do fechamento dele — o
`renderForm()` do harness já devolve `{ onSaved, unmount }` e o `deferred<T>()` auxiliar já existe no
arquivo. O terceiro caso **precisa** do `deferred`: com `mockResolvedValue` a asserção negativa seguinte
seria vazia (o `.then` ainda não tinha rodado quando `queryByText` executesse, então o caso passaria mesmo
sem o `filter` do Step 7). Resolver dentro de `act` garante que o estado assentou — e aí o caso morre se o
`filter` sumir. O `renderForm()` sem `initial` já traz `name: lead.name` (linha 48 do arquivo de teste), por
isso o quarto caso passa na validação do `validateLeadDraft` e chega de fato ao `createLead`; `phone`,
`email` e `instagram` continuam nulos, então o efeito do Step 7 retorna cedo e não compete com o
`findByRole('alert')`.

- [ ] **Step 6: Rodar e confirmar o RED do formulário**

Run: `npm test -- src/components/leads/LeadForm.test.tsx`
Expected: FAIL — **3 falhas de 4 casos, não 4** (medido em `t11-step6-red.log`: `Tests 3 failed |
14 passed (17)`). Os três vermelhos são os que dependem da consulta nova: `screen.getByRole('link',
{ name: /Barbearia Norte/ })` não encontra nada porque o formulário ainda não consulta
`findLeadConflict`, e os dois casos seguintes travam no `waitFor(toHaveBeenCalledTimes(1))` pela mesma
causa. A previsão original de "4 falhas" estava errada: `LeadForm.tsx` já repassava `error.message`
antes desta task (`a12c28a`: `setSaveError(error instanceof Error ? error.message : …)` e
`{saveError && <p role="alert">}` já existiam), então o quarto caso nasce **GREEN** — é guarda de
regressão da linha pré-existente, não RED.

- [ ] **Step 7: Implementar a pré-checagem em `LeadForm`**

Imports novos (`:1-30`):

```ts
import { useEffect, useRef, useState, type ChangeEvent, type FormEvent } from 'react'
import { Link } from 'react-router-dom'
import { AlertTriangle, UsersRound } from 'lucide-react'
import { createLead, findDuplicateCandidates, updateLead } from '../../services/leadService'
import { findLeadConflict } from '../../services/teamService'
import { getSettings } from '../../services/settingsService'
import { DUPLICATE_FIELD_LABELS } from '../../lib/duplicate-checks'
import { UNKNOWN_AUTHOR_LABEL } from '../../lib/teams'
import type { LeadConflict } from '../../types/team'
```

Constante no módulo, antes de `sectionTitle`:

```ts
const CONFLICT_DEBOUNCE_MS = 400
```

Estado e refs dentro do componente, junto de `duplicates` — `conflictState` guarda a chave da
consulta que produziu as linhas, então a resposta velha não precisa de contador de sequência:

```ts
  const [conflictState, setConflictState] = useState<{ key: string; rows: LeadConflict[] }>({ key: '', rows: [] })
  const conflictKeyRef = useRef('')
```

Chave derivada no corpo do componente (antes do efeito):

```ts
  const phone = draft.phone?.trim() ?? ''
  const whatsapp = draft.whatsapp?.trim() ?? ''
  const email = draft.email?.trim() ?? ''
  const instagram = draft.instagram?.trim() ?? ''
  const conflictKey = phone || whatsapp || email || instagram
    ? `${phone}|${whatsapp}|${email}|${instagram}`
    : ''
```

Efeito logo depois do efeito de `getSettings` (`:62-69`) — usa `mountedRef`, declarado acima, e
`leadId` da props:

```ts
  useEffect(() => {
    conflictKeyRef.current = conflictKey
    if (!conflictKey) return
    const timer = window.setTimeout(() => {
      void findLeadConflict({ phone, whatsapp, email, instagram }).then(
        (rows) => {
          // A guarda de desmonte só evita escrita de estado inútil: não tem cobertura observável em
          // jsdom (depois de unmount() o container sai do document, então qualquer queryByText
          // devolve null com ou sem ela).
          if (!mountedRef.current || conflictKeyRef.current !== conflictKey) return
          // O RPC não recebe o id do lead em edição (Task 6); descartar o próprio registro aqui.
          setConflictState({ key: conflictKey, rows: rows.filter((row) => row.lead_id !== leadId) })
        },
        () => {
          if (!mountedRef.current || conflictKeyRef.current !== conflictKey) return
          // A pré-checagem é informativa: o bloqueio real é o trigger, cujo erro já é traduzido.
          setConflictState({ key: conflictKey, rows: [] })
        },
      )
    }, CONFLICT_DEBOUNCE_MS)
    return () => window.clearTimeout(timer)
  }, [conflictKey, phone, whatsapp, email, instagram, leadId])

  // A comparação cobre a janela do debounce: a chave já mudou e a resposta nova ainda está a caminho.
  const conflicts = conflictState.key === conflictKey ? conflictState.rows : []
```

Duas guardas, duas janelas: `conflictKeyRef` impede que uma resposta atrasada sobrescreva o estado da
consulta atual (escondindo um aviso válido), e a comparação final esconde o aviso da consulta anterior
enquanto o debounce ainda não disparou a nova.

Bloco JSX antes de `{duplicateLookupFailed && (` (`:240`):

```tsx
      {conflicts.length > 0 && (
        <div className="rounded-xl border border-pink/40 bg-pink/5 p-4" role="alert">
          <div className="flex items-center gap-2 text-sm font-medium text-pink">
            <UsersRound className="h-4 w-4" aria-hidden="true" /> Este contato já está na equipe
          </div>
          <p className="mt-1 text-xs text-muted">
            Um telefone, WhatsApp, e-mail ou Instagram idêntico já está cadastrado na equipe. O
            cadastro será bloqueado — edite o registro existente:
          </p>
          <ul className="mt-2 flex flex-col gap-1">
            {conflicts.map((conflict) => (
              <li key={`${conflict.field}-${conflict.lead_id}`}>
                <Link to={`/leads/${conflict.lead_id}`} className="text-sm text-accent hover:underline">
                  {conflict.lead_name} · {DUPLICATE_FIELD_LABELS[conflict.field]} ·{' '}
                  {conflict.owner_name ?? UNKNOWN_AUTHOR_LABEL}
                </Link>
              </li>
            ))}
          </ul>
        </div>
      )}
```

O texto digitado no Instagram passa cru para o RPC (`@perfil.exemplo`); a normalização é a mesma do
banco (`canonical_instagram`, Task 6), então não é preciso normalizar no cliente antes de consultar.

**Sobre o quarto `role="alert"` do arquivo** (`:241` duplicidade local, `:254` aviso de preços, `:275`
`saveError`): os quatro casos novos nunca renderizam dois deles juntos — no caso 4 o `initial` do
`renderForm()` tem `phone`/`email`/`instagram` nulos (`emptyLeadDraft()`, `src/types/lead.ts`), o efeito
retorna cedo e `conflicts` fica vazio, então `findByRole('alert')` acha só o `saveError`. Manter
`role="alert"` no bloco novo (é um bloqueio real, não status) e registrar no relatório que, se algum teste
futuro unir conflito + erro de save, a consulta tem de ser por texto, não por papel.

**Contagem conferida do gate:** `npm test -- src/services/leadService.test.ts` reporta **110**
testes hoje (18 blocos, sendo 7 `it.each` — os três de `NICHES` com 16 entradas cada explicam por que o
arquivo tem quase seis vezes mais casos que blocos). Com os 2 casos novos o Step 4 deve fechar em **112**,
e a Task 12 parte de 112, não de um número previsto. Medir e escrever o valor observado no relatório.

- [ ] **Step 8: Rodar e confirmar o GREEN do formulário**

Run: `npm test -- src/components/leads/LeadForm.test.tsx`
Expected: PASS — os 13 casos atuais mais os 4 novos (17 no arquivo). O debounce de 400 ms é
observado com timers reais pelos `waitFor`/`findBy` do Testing Library (timeout padrão de 1 s), por
isso o arquivo não precisa de `vi.useFakeTimers()`.

- [ ] **Step 9: Regressão das páginas que usam o formulário**

Run: `npm test -- src/pages/LeadEditPage.test.tsx src/pages/LeadDetailPage.test.tsx src/components/leads/CsvImportModal.test.tsx`
Expected: PASS. Premissa corrigida na fix round 1 da Task 11: **não** é verdade que `supabase === null`
no teste — existe `.env.local` no repositório, o Vitest a carrega e `isSupabaseConfigured === true`
(sonda do controlador em `t11ctrl-probe.log`). Como `LeadEditPage.tsx` renderiza o `LeadForm`, uma
RPC de `teamService` não mockada sai para a rede (`/rest/v1/rpc/find_lead_conflict`) e o resultado do
teste passaria a depender do banco real — e do que a `0011` responder depois de aplicada. Por isso
`LeadEditPage.test.tsx` mockeia `teamService` (`vi.mock('../services/teamService', () => ({
findLeadConflict }))` + `findLeadConflict.mockReset().mockResolvedValue([])` no `beforeEach`) e tem um
caso que espiona `fetch` (`vi.stubGlobal('fetch', …)` + `expect(fetchSpy).not.toHaveBeenCalled()`) para
provar o isolamento. `src/pages/LeadNewPage.tsx` é o outro consumidor do formulário e não tem arquivo
de teste.

- [ ] **Step 10: Gate da task (arquivos focados — a suíte completa e o `oxlint` são gate do controlador)**

Run: `npm test -- src/services/leadService.test.ts src/components/leads/LeadForm.test.tsx src/pages/LeadEditPage.test.tsx src/pages/LeadDetailPage.test.tsx src/components/leads/CsvImportModal.test.tsx && npm run build`
Expected: os cinco arquivos verdes (112 + 17 + 16 = 145 casos medidos, conferir e reportar o observado) e
build exit 0. **Não rodar `npm test` sem argumentos nem `npm run lint`**: dois Vitests completos
simultâneos deadlockiam neste projeto (suíte verde, exit 1), então a suíte inteira pertence ao
controlador.

- [ ] **Step 11: Commit local de checkpoint (somente após autorização explícita do usuário; nunca push)**

```bash
git add src/services/leadService.ts src/services/leadService.test.ts src/components/leads/LeadForm.tsx src/components/leads/LeadForm.test.tsx
git commit -m "feat: avisar duplicidade de equipe antes e depois do bloqueio do lead"
```

**Decisão registrada:** o aviso **não** desabilita o botão Salvar. O banco é a fronteira (trigger +
índices únicos da Task 6), o aviso só economiza a tentativa. Bloquear o submit deixaria o formulário
inutilizável sempre que a consulta de conflito falhasse — e `findLeadConflict` é `security invoker`,
portanto só enxerga a equipe do usuário, sem revelar nada de fora.

---

### Task 12: Autoria visível e filtrável na lista e na ficha de leads

**Objetivo:** depois que o segundo usuário entra na equipe, a lista e a ficha de leads precisam dizer
**quem cadastrou** cada lead e permitir filtrar por pessoa. É o pedido central do WP4 ("eles enxergariam
quais leads já cadastrei"): sem o autor visível, a lista compartilhada vira ruído.

**Files:**
- Modify: `src/types/lead.ts:133-185` (`Lead`, `LeadWrite`) e `src/types/lead.ts:226-245` (`LeadFilters`)
- Modify: `src/services/leadService.ts:90-136` (`listLeads`)
- Modify: `src/components/leads/LeadFiltersBar.tsx:10-15` (props) e `:47-53` (selects)
- Modify: `src/pages/LeadsPage.tsx:1-18` (imports), `:22-24` (contexto), `:178` (barra), `:204-212` (cabeçalho), `:222` (célula), `:249` (card mobile)
- Modify: `src/pages/LeadDetailPage.tsx:1-12` (imports) e `:382-384` (linhas de informação)
- Create: `src/test/teamFixtures.ts` (fixture compartilhado de `TeamContextValue`, usado pelas Tasks 12-14)
- Test: `src/services/leadService.test.ts:215-320` (bloco `describe('listLeads')`)
- Test: `src/pages/LeadsPage.test.tsx` (reescrito — hoje tem 1 teste)
- Test: `src/pages/LeadDetailPage.test.tsx:43-55` (harness) e novo caso

**Interfaces:**
- Consumes: `useTeamContext()` → `{ members }` (Task 7); `teamMemberName(members, userId)` e `UNKNOWN_AUTHOR_LABEL` (Task 1); `type TeamMember` (Task 1).
- Produces: `Lead.team_id?: string | null`, `Lead.updated_by?: string | null`, `LeadFilters.ownerId?: string`, `LeadFiltersBarProps.members: TeamMember[]`, `src/test/teamFixtures.ts` (`teamValueFixture`, `memberFixtures`, `FIRST_MEMBER_ID`, `SECOND_MEMBER_ID`). As Tasks 13 e 14 reusam `teamMemberName`, os mesmos rótulos e o mesmo fixture; a Task 15 reusa `Lead.owner_id` e `memberFixtures` para a coluna `criado_por` do CSV.

- [ ] **Step 1: Escrever o teste RED do filtro no serviço**

Em `src/services/leadService.test.ts`, adicionar dentro de `describe('listLeads', …)` (depois do caso
`'encontra o rótulo pt-BR …'`, linha ~238). O padrão do arquivo é recriar o fake e re-mockar
`requireSupabase` dentro do teste — `FakeSupabase.leads` é `readonly`
(`src/services/leadService.test.ts:49`):

```ts
  it('filtra por autor quando ownerId é informado', async () => {
    const mine = makeStoredLead({ id: 'lead-meu', owner_id: '00000000-0000-0000-0000-000000000201' })
    const sibling = makeStoredLead({ id: 'lead-irmao', owner_id: '00000000-0000-0000-0000-000000000202' })
    client = new FakeSupabase([mine, sibling])
    vi.mocked(requireSupabase).mockReturnValue(client as unknown as SupabaseClient)

    const result = await listLeads({ ownerId: sibling.owner_id }, 'created_desc', 0, 20)

    expect(result.leads.map((lead) => lead.id)).toEqual([sibling.id])
    expect(result.total).toBe(1)
  })

  it('traz todos os autores quando ownerId está ausente', async () => {
    const mine = makeStoredLead({ id: 'lead-meu', owner_id: '00000000-0000-0000-0000-000000000201' })
    const sibling = makeStoredLead({ id: 'lead-irmao', owner_id: '00000000-0000-0000-0000-000000000202' })
    client = new FakeSupabase([mine, sibling])
    vi.mocked(requireSupabase).mockReturnValue(client as unknown as SupabaseClient)

    const result = await listLeads({}, 'created_desc', 0, 20)

    expect(result.leads.map((lead) => lead.id)).toEqual([sibling.id, mine.id])
  })
```

Os dois casos dependem do `order('id', { ascending: true })` que `listLeads` já aplica
(`src/services/leadService.ts:128-131`) e de o fake ordenar por `localeCompare`
(`src/services/leadService.test.ts:168`). A ordem é determinística:
`'lead-irmao'.localeCompare('lead-meu')` é negativo porque `'i' < 'm'`, então o registro do irmão vem
primeiro — por isso a segunda asserção espera `[sibling.id, mine.id]`, e não a ordem de inserção.

- [ ] **Step 2: Rodar para confirmar o RED**

Run: `npx vitest run src/services/leadService.test.ts`
Expected: FAIL — `ownerId` não existe em `LeadFilters` e o `eq('owner_id', …)` não é aplicado, então o
primeiro caso recebe os dois registros.

- [ ] **Step 3: Implementar os tipos e o filtro**

Em `src/types/lead.ts`, adicionar os dois campos opcionais no início de `Lead` (linha 133-136):

```ts
export interface Lead {
  id: string
  owner_id: string
  team_id?: string | null
  updated_by?: string | null
  name: string
```

Incluir `team_id` e `updated_by` na união de `Omit` de `LeadWrite` (linha 180-185) para que nenhuma
gravação envie os campos — o `team_id` vem do trigger de stamping e o `updated_by` do trigger de
autoria, ambos da Task 4:

```ts
export type LeadWrite = Omit<
  Lead,
  | 'id' | 'owner_id' | 'team_id' | 'updated_by' | 'created_at' | 'updated_at'
  | 'next_contact_at' | 'last_verified_at'
  | 'score' | 'priority' | 'needs' | 'score_reasons'
>
```

Adicionar o filtro em `LeadFilters` (linha 226-245), junto das demais chaves opcionais:

```ts
export interface LeadFilters {
  search?: string
  niche?: string
  ownerId?: string
  city?: string
```

Em `src/services/leadService.ts`, aplicar o filtro logo depois do `if (filters.status)` (linha **107** — o
arquivo mudou desde que o plano foi escrito; conferir o texto vizinho antes de editar):

```ts
  if (filters.status) query = query.eq('status', filters.status)
  if (filters.ownerId) query = query.eq('owner_id', filters.ownerId)
```

`team_id` e `updated_by` são **opcionais** de propósito: 59 arquivos montam fixtures com
`{ ...emptyLeadDraft(), id, owner_id, … }` tipados como `Lead` (por exemplo
`src/pages/LeadsPage.test.tsx:15-28` e `src/pages/LeadDetailPage.test.tsx:22-42`). Tornar os campos
obrigatórios romperia todos esses fixtures sem ganhar nada — o banco sempre devolve as colunas
(Task 4), e o código de leitura precisa tolerar um `Lead` sem eles.

- [ ] **Step 4: Rodar para confirmar o GREEN do serviço**

Run: `npx vitest run src/services/leadService.test.ts`
Expected: PASS — 112 casos do arquivo (110 antes da Task 11 + 2 dela) mais os 2 novos = 114.

- [ ] **Step 5: Criar o fixture de equipe e reescrever os testes da lista (RED)**

As Tasks 12, 13 e 14 precisam do mesmo `TeamContextValue` em seis arquivos de teste que hoje não têm
provider nenhum — `ClientsPage.test.tsx` tem 12 sítios de `render`, `ProjectsPage.test.tsx` 16,
`FinancePage.test.tsx` 10. Criar `src/test/teamFixtures.ts` (novo diretório, importado só por testes):

```ts
import type { TeamContextValue } from '../components/teams/teamContext'
import type { Team, TeamInvite, TeamMember, TeamSnapshot } from '../types/team'

export const FIRST_MEMBER_ID = '00000000-0000-0000-0000-000000000201'
export const SECOND_MEMBER_ID = '00000000-0000-0000-0000-000000000202'

export const teamFixture: Team = {
  id: '00000000-0000-0000-0000-000000000301',
  name: 'Ber Studio',
  founder_user_id: FIRST_MEMBER_ID,
  created_at: '2026-11-20T12:00:00Z',
  updated_at: '2026-11-20T12:00:00Z',
}

export const memberFixtures: TeamMember[] = [
  { user_id: FIRST_MEMBER_ID, email: 'eu@ber.dev', full_name: 'Bernardo', role: 'admin', joined_at: '2026-11-20T12:00:00Z' },
  { user_id: SECOND_MEMBER_ID, email: 'irmao@ber.dev', full_name: null, role: 'admin', joined_at: '2026-11-21T12:00:00Z' },
]

// Identidades estáveis: `invites` e `refresh` são constantes de módulo, não valores novos por chamada,
// porque o contrato de `teamContext.ts:14-17` exige que as listas do valor não mudem de identidade a
// cada render. `refresh` é noop (não `vi.fn()`): nenhum consumidor atual do fixture asser a chamada
// — quem precisa de espião sobrescreve `refresh` no `overrides`.
const EMPTY_INVITES: TeamInvite[] = []
const NOOP_REFRESH = async () => {}

// `snapshot` e `team` são derivados de `members`. Quem sobrescreve `team` ou `snapshot` explicitamente
// assume a coerência dos três: o provider real nunca publica `snapshot: null` com `members` cheios, e
// o contrato de quando `snapshot === null` está em `src/components/teams/teamContext.ts:7-11`.
export function teamValueFixture(overrides: Partial<TeamContextValue> = {}): TeamContextValue {
  const members = overrides.members ?? memberFixtures
  const snapshot: TeamSnapshot | null = members.length > 0
    ? { team: teamFixture, members, invites: EMPTY_INVITES, generated_at: '2026-11-30T12:00:00Z' }
    : null
  return {
    snapshot,
    team: members.length > 0 ? teamFixture : null,
    members,
    invites: EMPTY_INVITES,
    loading: false,
    error: null,
    refresh: NOOP_REFRESH,
    ...overrides,
  }
}
```

`refresh` é um noop `async` em vez de `vi.fn()` para o módulo não importar o Vitest; quem precisar
espiar usa `teamValueFixture({ refresh: vi.fn() })`. O segundo membro tem `full_name: null` de propósito
— exercita o caminho `match?.full_name ?? match?.email` de `teamMemberName` (Task 1), que aparece como
`irmao@ber.dev`. `invites` e `refresh` **não** podem ser literais novos por chamada: as Tasks 9/10/12
colocam `members`/`invites` em array de dependências, e o fixture vai ser copiado para harnesses com
re-render nas Tasks 13/14.

`src/pages/LeadsPage.test.tsx` tem hoje um único teste e renderiza `LeadsPage` sem provider de equipe
(linhas 38-45). Como `LeadsPage` vai chamar `useTeamContext()` — que **lança** fora do provider, decisão
registrada na Task 7 — o arquivo inteiro passa a ser:

```tsx
// @vitest-environment jsdom
import { cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react'
import { MemoryRouter } from 'react-router-dom'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { TeamContext, type TeamContextValue } from '../components/teams/teamContext'
import { ToastContext } from '../hooks/useToast'
import { listLeads } from '../services/leadService'
import { FIRST_MEMBER_ID, SECOND_MEMBER_ID, teamValueFixture } from '../test/teamFixtures'
import { emptyLeadDraft, type Lead } from '../types/lead'
import { LeadsPage } from './LeadsPage'

vi.mock('../services/leadService', () => ({
  listLeads: vi.fn(),
  deleteLead: vi.fn(),
}))

const lead: Lead = {
  ...emptyLeadDraft(),
  id: '00000000-0000-0000-0000-000000000401',
  owner_id: FIRST_MEMBER_ID,
  name: 'Estabelecimento de teste',
  score: 50,
  priority: 'media',
  needs: [],
  score_reasons: [],
  next_contact_at: null,
  last_verified_at: null,
  created_at: '2026-11-25T12:00:00.000Z',
  updated_at: '2026-11-25T12:00:00.000Z',
}

function renderPage(value: TeamContextValue = teamValueFixture()) {
  return render(
    <ToastContext.Provider value={{ toast: vi.fn() }}>
      <TeamContext.Provider value={value}>
        <MemoryRouter>
          <LeadsPage />
        </MemoryRouter>
      </TeamContext.Provider>
    </ToastContext.Provider>,
  )
}

afterEach(cleanup)

beforeEach(() => {
  vi.resetAllMocks()
  vi.mocked(listLeads).mockResolvedValue({ leads: [lead], total: 1 })
})

describe('LeadsPage tabela responsiva', () => {
  it('mantém a rolagem horizontal da tabela sem o padding do Card', async () => {
    renderPage()

    const table = await screen.findByRole('table')
    const container = table.parentElement

    expect(container?.classList.contains('overflow-x-auto')).toBe(true)
    expect(container?.classList.contains('md:block')).toBe(true)
    expect(container?.classList.contains('p-5')).toBe(false)
  })

  it('mostra quem cadastrou cada lead', async () => {
    renderPage()
    await screen.findByRole('table')

    expect(screen.getByRole('columnheader', { name: 'Cadastrado por' })).toBeTruthy()
    expect(screen.getByRole('cell', { name: 'Bernardo' })).toBeTruthy()
  })

  it('aplica o filtro do autor escolhido', async () => {
    renderPage()
    const status = await screen.findByLabelText('Status')
    fireEvent.change(status, { target: { value: 'negociando' } })

    const select = await screen.findByLabelText('Cadastrado por')
    fireEvent.change(select, { target: { value: SECOND_MEMBER_ID } })

    await waitFor(() => expect(listLeads).toHaveBeenLastCalledWith(
      { status: 'negociando', ownerId: SECOND_MEMBER_ID }, 'created_desc', 0, 20,
    ))
  })

  it('não oferece o filtro de autor antes de existir equipe', async () => {
    const { container } = renderPage(teamValueFixture({ members: [] }))
    await screen.findByRole('table')

    expect(screen.queryByLabelText('Cadastrado por')).toBeNull()
    expect(screen.queryByRole('columnheader', { name: 'Cadastrado por' })).toBeNull()
    expect(screen.getAllByRole('cell')).toHaveLength(8)
    expect(container.querySelector('.md\\:hidden')?.textContent).not.toContain('Autor anterior')
  })

  it('repete o autor no card da versão mobile', async () => {
    const { container } = renderPage()
    await screen.findByRole('table')

    // O `:` do prefixo responsivo do Tailwind precisa de escape: '.md:hidden' lança SyntaxError.
    expect(container.querySelector('.md\\:hidden')?.textContent).toContain('Bernardo')
  })
})
```

Cinco casos no arquivo: o pré-existente de rolagem, a coluna, o filtro, a ausência de coluna sem equipe
e o card da versão mobile. O `lead` do fixture usa `owner_id: FIRST_MEMBER_ID`, que `teamMemberName`
resolve como "Bernardo". As duas asserções que a fix round 1 acrescentou são mata-mutantes, não RED:
`getAllByRole('cell')` vale 8 porque `<th>` e `<td>` têm a **mesma** guarda `members.length > 0` — se a
guarda do `<td>` cair, a linha passa a ter 9 células sob 8 cabeçalhos e o caso falha; o caso do card é o
único que lê o bloco `.md:hidden`, onde vive o sufixo `· {teamMemberName(...)}`. O filtro ativa **Status**
antes de escolher o autor para que a asserção de objeto exatório distinga mesclar de substituir
(`LeadFiltersBar` faz `onChange({ ...filters, ...patch })`).

- [ ] **Step 6: Rodar para confirmar o RED da lista**

Run: `npx vitest run src/pages/LeadsPage.test.tsx`
Expected: FAIL em 2 dos 5 casos — `mostra quem cadastrou cada lead` (sem `columnheader` "Cadastrado por")
e `aplica o filtro do autor escolhido` (sem select com esse rótulo). Os outros três já passam antes da
implementação: `mantém a rolagem horizontal…` é o teste pré-existente, `não oferece o filtro de autor…`
é uma asserção negativa e `repete o autor no card da versão mobile` é mata-mutante do sufixo já existente
no card — os três são guarda de regressão, não RED. Registrar isso no relatório da
task. O erro
`useTeamContext deve ser usado dentro <TeamProvider>` não deve aparecer em nenhum caso — se aparecer, o
provider foi esquecido em `renderPage`.

- [ ] **Step 7: Implementar a coluna, o card e o filtro**

Em `src/components/leads/LeadFiltersBar.tsx`, importar os tipos de equipe (linha 6) e aceitar
`members` obrigatório — o único consumidor do componente é `LeadsPage`:

```ts
import {
  LEAD_STATUSES, NICHES, NICHE_LABELS, PRESENCE_FIELDS, PRESENCE_FIELD_LABELS,
  PRESENCE_LABELS, PRESENCE_VALUES, STATUS_LABELS,
  type LeadFilters, type LeadSort, type Presence, type PresenceField,
} from '../../types/lead'
import { teamMemberName } from '../../lib/teams'
import type { TeamMember } from '../../types/team'
import { Input } from '../ui/Input'
import { Select } from '../ui/Select'

interface LeadFiltersBarProps {
  filters: LeadFilters
  sort: LeadSort
  members: TeamMember[]
  onChange: (filters: LeadFilters) => void
  onSortChange: (sort: LeadSort) => void
}
```

Assinar `members` na desestruturação (linha 24) e inserir o select entre **Status** e
**Presença digital** (depois do bloco que termina na linha 53):

```tsx
export function LeadFiltersBar({ filters, sort, members, onChange, onSortChange }: LeadFiltersBarProps) {
```

```tsx
      {members.length > 0 && (
        <Select
          label="Cadastrado por"
          placeholder="Toda a equipe"
          value={filters.ownerId ?? ''}
          onChange={(e) => set({ ownerId: e.target.value || undefined })}
          options={members.map((member) => ({
            value: member.user_id,
            label: teamMemberName(members, member.user_id),
          }))}
        />
      )}
```

O `label` da opção usa `teamMemberName` — não `member.full_name ?? member.email ?? 'Membro da equipe'`.
Sem isso, um membro sem nome **e** sem e-mail aparece "Membro da equipe" no select e "Autor anterior" na
coluna que o próprio filtro acabou de selecionar: duas strings para a mesma pessoa, uma por caminho de
render. `teamMemberName` é o caminho único (`src/lib/teams.ts:19-23`).

Em `src/pages/LeadsPage.tsx`, adicionar o contexto (depois de `useToast`, linha 24) e os imports:

```ts
import { teamMemberName } from '../lib/teams'
import { useTeamContext } from '../hooks/useTeamContext'
```

**Não** importar `TeamMember` aqui: quem anota `members: TeamMember[]` é a interface de
`LeadFiltersBar.tsx`, e `members` chega pronto do `useTeamContext()`. Com `tsconfig.app.json` cobrindo
`src` inteiro e `noUnusedLocals: true`, o tipo sobrando quebra `npm run build` com TS6133.

```ts
  const { toast } = useToast()
  const { members } = useTeamContext()
```

Passar os membros para a barra (linha 178) e derivar o autor de cada linha **uma vez** para a tabela e
para o card. A coluna fica depois de **Cidade**:

```tsx
        <LeadFiltersBar filters={filters} sort={sort} members={members} onChange={changeFilters} onSortChange={changeSort} />
```

```tsx
                  <th className="px-4 py-3 font-medium">Cidade</th>
                  {members.length > 0 && <th className="px-4 py-3 font-medium">Cadastrado por</th>}
                  <th className="px-4 py-3 font-medium">Status</th>
```

```tsx
                    <td className="px-4 py-3 text-muted">{lead.city ?? '—'}{lead.district ? ` · ${lead.district}` : ''}</td>
                    {members.length > 0 && (
                      <td className="px-4 py-3 text-muted">{teamMemberName(members, lead.owner_id)}</td>
                    )}
                    <td className="px-4 py-3"><StatusBadge status={lead.status} /></td>
```

```tsx
                <p className="mt-1 text-xs text-muted">
                  {lead.niche ? NICHE_LABELS[lead.niche as Niche] ?? lead.niche : 'Sem nicho'} · {lead.city ?? 'Sem cidade'}
                  {members.length > 0 ? ` · ${teamMemberName(members, lead.owner_id)}` : ''}
                </p>
```

`members.length > 0` é a mesma guarda que a Task 9 usa para o aviso de conta sem equipe: uma conta nova
sem equipe ainda enxerga os próprios leads (`owner_id = auth.uid()`), mas a coluna não tem nada para
mapear — mostrar "Autor anterior" em todas as linhas seria pior que omitir a coluna.

- [ ] **Step 8: Rodar para confirmar o GREEN da lista**

Run: `npx vitest run src/pages/LeadsPage.test.tsx`
Expected: PASS — 5 casos. `AppRoutes.test.tsx` não é afetado: mocka `../pages/LeadsPage`
(`src/routes/AppRoutes.test.tsx:36`), então nunca monta o `LeadsPage` real.

- [ ] **Step 9: Escrever o teste RED da ficha**

`src/pages/LeadDetailPage.test.tsx` tem 5 testes e um único `renderPage()` (linhas 43-55). Envolver a
árvore em `TeamContext.Provider` — os 5 casos existentes continuam válidos porque a página só passa a
ler `members`:

```tsx
import { TeamContext } from '../components/teams/teamContext'
import { FIRST_MEMBER_ID, SECOND_MEMBER_ID, teamValueFixture } from '../test/teamFixtures'
```

```tsx
function renderPage() {
  return render(
    <ToastContext.Provider value={{ toast: vi.fn() }}>
      <TeamContext.Provider value={teamValueFixture()}>
        <MemoryRouter initialEntries={[`/leads/${leadId}`]}>
          <Routes>
            <Route path="/leads/:id" element={<LeadDetailPage />} />
          </Routes>
        </MemoryRouter>
      </TeamContext.Provider>
    </ToastContext.Provider>,
  )
}
```

O fixture `makeLead()` da linha 22 já usa `owner_id: '00000000-0000-0000-0000-000000000201'`, que é o
`FIRST_MEMBER_ID` do fixture de equipe — os 5 casos existentes passam a renderizar "Bernardo" na ficha,
sem asserção que dependa disso.

Adicionar os casos novos (mesmo `describe` dos existentes):

```tsx
  it('mostra quem cadastrou e quem alterou por último', async () => {
    vi.mocked(getLead).mockResolvedValue(makeLead({
      owner_id: FIRST_MEMBER_ID,
      updated_by: SECOND_MEMBER_ID,
    }))
    renderPage()

    const criado = await screen.findByText('Cadastrado por')
    expect(criado.parentElement?.lastElementChild?.textContent).toBe('Bernardo')
    expect(screen.getByText('Última alteração por').parentElement?.lastElementChild?.textContent).toBe('irmao@ber.dev')
  })

  it('usa o rótulo genérico quando o autor saiu da equipe', async () => {
    vi.mocked(getLead).mockResolvedValue(makeLead({
      owner_id: '00000000-0000-0000-0000-000000000299',
      updated_by: null,
    }))
    renderPage()

    const saiu = await screen.findByText('Cadastrado por')
    expect(saiu.parentElement?.lastElementChild?.textContent).toBe('Autor anterior')
    expect(screen.getByText('Última alteração por').parentElement?.lastElementChild?.textContent).toBe('—')
  })

  it('não diz que houve alteração quando quem alterou é quem cadastrou', async () => {
    vi.mocked(getLead).mockResolvedValue(makeLead({
      owner_id: FIRST_MEMBER_ID,
      updated_by: FIRST_MEMBER_ID,
    }))
    renderPage()

    expect(await screen.findByText('Cadastrado por')).toBeTruthy()
    expect(screen.queryByText('Última alteração por')).toBeNull()
  })

  it('não exibe autoria quando a conta ainda não tem equipe', async () => {
    renderPage(teamValueFixture({ members: [] }))

    expect(await screen.findByText('Studio Lis Nail Design')).toBeTruthy()
    expect(screen.queryByText('Cadastrado por')).toBeNull()
    expect(screen.queryByText('Última alteração por')).toBeNull()
  })
```

O terceiro caso usa `renderPage(value)` com parâmetro — adaptar o harness para
`function renderPage(value: TeamContextValue = teamValueFixture())`. Sem equipe, mostrar "Autor
anterior" para o próprio autor da linha afirmaria algo falso, então as duas linhas só existem quando
há equipe carregada (mesma regra da coluna da lista, Step 7). O quarto caso, `não diz que houve
alteração quando quem alterou é quem cadastrou`, é da fix round 1: o trigger da Task 4 faz
`new.updated_by := auth.uid()` **sem distinguir insert** (`supabase/migrations/0011_etapa3_teams.sql:1138`
e `:1185`), então num lead recém-criado `updated_by === owner_id` e a linha afirmaria uma edição que nunca
houve — ela fica ausente nesse caso.

**Endurecimento trazido da fix round da Task 13:** os dois primeiros casos acima amarram cada nome ao
`lastElementChild` do próprio par (`InfoRow` do lead é `div > span + span`, `src/pages/LeadDetailPage.tsx:45-52`;
na ficha de cliente é `div > dt + dd`). Antes era `getByText('Bernardo')` solto: inverter os campos em
`src/pages/LeadDetailPage.tsx:389`/`:394` deixava os 9 casos verdes. Medido — mutante de troca:
`1 failed | 8 passed`, `expected 'irmao@ber.dev' to be 'Bernardo'`; mutante sem o ternário de `updated_by`:
`1 failed | 8 passed`, `expected 'Autor anterior' to be '—'`. A asserção do `'—'` também tira o ramo nulo da
proteção por colisão, que era o único motivo pelo qual ele morria antes. Task 14 copia esta forma.

- [ ] **Step 10: Rodar para confirmar o RED da ficha**

Run: `npx vitest run src/pages/LeadDetailPage.test.tsx`
Expected: FAIL — 6 casos passam (5 existentes + `'não exibe autoria quando a conta ainda não tem
equipe'`, que é guarda de regressão e já vale antes da implementação) e os 3 novos que exigem as
linhas falham com `Unable to find an element with the text: Cadastrado por`.

- [ ] **Step 11: Implementar as linhas da ficha**

Em `src/pages/LeadDetailPage.tsx`, importar (depois de `useToast`, linha 13):

```ts
import { teamMemberName } from '../lib/teams'
import { useTeamContext } from '../hooks/useTeamContext'
```

Obter os membros dentro de **`LeadDetailContent`** — é esse o componente que renderiza o bloco de
informações; `LeadDetailPage()` (linha 52) só resolve o `:id` e devolve `<EmptyState>` ou o conteúdo
(`src/pages/LeadDetailPage.tsx:52-68`). Logo depois de `const { toast } = useToast()` (linha 72):

```ts
  const { members } = useTeamContext()
```

Inserir as duas linhas depois de **Serviço oferecido** e antes de **Cadastrado em**
(`src/pages/LeadDetailPage.tsx:382-384`):

```tsx
              <InfoRow label="Serviço oferecido" value={lead.offered_service} />
              {members.length > 0 && (
                <>
                  <InfoRow label="Cadastrado por" value={teamMemberName(members, lead.owner_id)} />
                  {/* O trigger da migration 0011 carimba updated_by no próprio insert, então
                      updated_by === owner_id não registra nenhuma edição: a linha fica ausente.
                      updated_by nulo (linha anterior à migration) mantém a linha com '—'. */}
                  {lead.updated_by !== lead.owner_id && (
                    <InfoRow label="Última alteração por" value={lead.updated_by ? teamMemberName(members, lead.updated_by) : null} />
                  )}
                </>
              )}
              <InfoRow label="Cadastrado em" value={formatDateTime(lead.created_at)} />
```

`updated_by` tem **duas** condições, não uma: o `updated_by !== owner_id` decide se a linha existe, e o
`lead.updated_by ? … : null` decide o valor. `InfoRow` renderiza o rótulo sempre e `value || '—'`
(`src/pages/LeadDetailPage.tsx:45-52`), então só a segunda condição deixaria a linha na tela — com a
primeira, um lead que ninguém jamais editou não ganha nenhuma afirmação de alteração. `updated_by` nulo
(linha anterior à migration 0011, ou conta sem trigger) mantém a linha com `—`, que é a convenção do
`InfoRow` para "desconhecido": é ausência de informação, não informação falsa. `teamMemberName` devolve
`UNKNOWN_AUTHOR_LABEL` para `userId` nulo, e "Autor anterior" numa linha que significa "ninguém alterou
ainda" afirmaria algo falso. O gate
`members.length > 0` existe pela mesma razão: sem equipe não há segundo autor, e a ficha de uma conta
solitária diria "Autor anterior" para os leads dela própria. O rótulo **Cadastrado por** foi escolhido
em vez de **Responsável** porque a ficha já tem `InfoRow label="Responsável"` para `responsible_name`
— que é a pessoa de contato **no estabelecimento** (`src/pages/LeadDetailPage.tsx:376`), não o autor no
CRM.

- [ ] **Step 12: Rodar para confirmar o GREEN da ficha**

Run: `npx vitest run src/pages/LeadDetailPage.test.tsx`
Expected: PASS — 9 casos (5 existentes + 4 novos).

- [ ] **Step 13: Gate da task**

Run: `npm test && npm run build && npm run lint`
Expected: suíte verde, build e lint exit 0. `LeadEditPage.test.tsx` e `CsvImportModal.test.tsx` não
renderizam o contexto de equipe e não precisam dele — nenhum dos dois toca `LeadsPage` nem
`LeadDetailPage`.

- [ ] **Step 14: Commit local de checkpoint (somente após autorização explícita do usuário; nunca push)**

```bash
git add src/types/lead.ts src/services/leadService.ts src/services/leadService.test.ts src/components/leads/LeadFiltersBar.tsx src/pages/LeadsPage.tsx src/pages/LeadsPage.test.tsx src/pages/LeadDetailPage.tsx src/pages/LeadDetailPage.test.tsx src/test/teamFixtures.ts
git commit -m "feat: exibir e filtrar leads por quem cadastrou"
```

---

### Task 13: Autoria visível em Clientes (lista em cards e ficha)

**Objetivo:** levar para Clientes o mesmo sinal da Task 12 — em uma equipe, a lista de cards hoje diz
apenas "quem é o cliente", não "quem de nós o cadastrou". É o que impede o irmão de re-cadastrar um
cliente que já existe com outro nome. Sem filtro aqui: a lista de clientes é pequena e o pedido do
usuário era evitar repetição no cadastro de leads (a lista de leads é a de alto volume).

**Files:**
- Modify: `src/types/client.ts:40-52` (`Client`)
- Modify: `src/pages/ClientsPage.tsx:1-17` (imports), `:54-56` (contexto), `:262-275` (bloco `dl` do card)
- Modify: `src/pages/ClientDetailPage.tsx:1-21` (imports), `:101-103` (`ClientDetailContent`), `:303-304` (linhas de informação)
- Test: `src/pages/ClientsPage.test.tsx` (12 sítios de render + 2 casos novos → 14 casos)
- Test: `src/pages/ClientDetailPage.test.tsx:171-180` (harness) e **4** casos novos → 20 casos
  (3 da task + o quarto da fix round 1; o caso da lista não cresce — ele é reescrito com dois clientes)

**Interfaces:**
- Consumes: `useTeamContext()` → `{ members }` (Task 7), `teamMemberName` e `UNKNOWN_AUTHOR_LABEL` (Task 1), `teamValueFixture`/`FIRST_MEMBER_ID` (Task 12).
- Produces: `Client.team_id?: string | null`, `Client.updated_by?: string | null`, `renderPage(value?: TeamContextValue)` nos dois arquivos de teste. A Task 14 repete o mesmo padrão em Projetos/Despesas.

**Nota de pré-validação (controlador, base `65c2c4a`, medidas feitas na árvore; corrigida na implementação):**
1. Os 12 sítios de render são exatamente `:91, :104, :120, :136, :151, :166, :175, :187, :204, :222, :238, :262`
   e `ClientsPage.test.tsx` tem 12 `it(`. Confirmado.
2. `ClientDetailPage.test.tsx` tem **16** `it(` e um único `renderPage()` em `:171-180`; `ClientFinancePanel`
   já é mockado em `:53` e `clientService` em `:27`, então não há vazamento de rede ao envolver o provider.
3. Os mocks de rota estão em `src/routes/AppRoutes.test.tsx:47` (`ClientsPage`) e `:49` (`ClientDetailPage`).
   Continua válido: nenhuma das duas páginas é renderizada de verdade ali.
4. `listClients`/`getClient` usam `select('*')` (`src/services/clientService.ts:121,:144`), então
   `team_id`/`updated_by` chegam sozinhos depois da 0011. **Nenhum serviço muda nesta task.**
5. `clients` está no loop de colunas da migration (`supabase/migrations/0011_etapa3_teams.sql:572-582`),
   com o mesmo trigger que carimba `updated_by := auth.uid()` no INSERT — por isso o Step 9 carrega a
   condição `updated_by !== owner_id` (decisão da Task 12, fix round 1, I-2) e não reabre o defeito.
6. Referência de forma: `src/pages/LeadDetailPage.tsx:387-395`. Não existe `src/pages/ClientForm.test.tsx`
   — o formulário mora em `src/components/clients/ClientForm.test.tsx`.

Decisão de escopo: **não** tocar `LeadClientLink` nem `ClientActivity`. `client_activities.created_by`
já existe (`src/types/client.ts:114`) e a migration 0011 mantém a semântica; exibir "quem registrou
cada atividade" seria uma segunda coluna no histórico, pedida nem na spec nem pelo usuário.

- [ ] **Step 1: Envolver os 12 sítios de render no contexto de equipe**

`ClientsPage.test.tsx` renderiza a página 12 vezes com a mesma linha (`:91, :104, :120, :136, :151,
:166, :175, :187, :204, :222, :238` e `:262` dentro de `const { unmount } = …`). Extrair um helper é o
que impede 12 edições divergentes:

```tsx
import { TeamContext, type TeamContextValue } from '../components/teams/teamContext'
// SECOND_MEMBER_ID entra com a reescrita do caso da lista na fix round 1 (I-1): os dois cards precisam
// de autores diferentes, e um único id não distingue a resolução por cliente do atalho members[0].
import { FIRST_MEMBER_ID, SECOND_MEMBER_ID, teamValueFixture } from '../test/teamFixtures'
```

```tsx
function renderPage(value: TeamContextValue = teamValueFixture()) {
  return render(
    <TeamContext.Provider value={value}>
      <MemoryRouter><ClientsPage /></MemoryRouter>
    </TeamContext.Provider>,
  )
}
```

Substituir cada `render(<MemoryRouter><ClientsPage /></MemoryRouter>)` por `renderPage()` e a linha 262
por `const { unmount } = renderPage()`. Depois disso a suíte inteira (12 casos) deve continuar verde —
a página ainda não consome o contexto, então o provider é inofensivo. Rodar para confirmar:

Run: `npx vitest run src/pages/ClientsPage.test.tsx`
Expected: PASS — 12 casos. Se algum falhar com `useTeamContext deve ser usado dentro <TeamProvider>`,
o sítio ficou sem envolver.

- [ ] **Step 2: Escrever os dois casos RED**

Dentro de `describe('ClientsPage', …)`:

```tsx
  it('mostra quem cadastrou o cliente quando a conta tem equipe', async () => {
    listClients.mockResolvedValue({
      clients: [
        makeClient({ owner_id: FIRST_MEMBER_ID }),
        makeClient({ id: 'client-2', name: 'Empresa B', owner_id: SECOND_MEMBER_ID }),
      ],
      total: 2,
    })
    renderPage()

    const empresaB = await screen.findByText('Empresa B')
    expect(empresaB).toBeTruthy()
    expect(screen.getAllByText('Cadastrado por').map((rotulo) => ({
      empresa: rotulo.closest('.rounded-2xl')?.querySelector('h2')?.textContent?.trim(),
      autor: rotulo.parentElement?.querySelector('dd')?.textContent,
    }))).toEqual([
      { empresa: 'Empresa A', autor: 'Bernardo' },
      { empresa: 'Empresa B', autor: 'irmao@ber.dev' },
    ])
  })

  it('não exibe autoria para uma conta sem equipe', async () => {
    renderPage(teamValueFixture({ members: [] }))

    expect(await screen.findByText('Empresa A')).toBeTruthy()
    expect(screen.queryByText('Cadastrado por')).toBeNull()
  })
```

O `makeClient()` padrão usa `owner_id: 'owner-1'`, que não é membro do fixture; por isso o primeiro caso
substitui por `FIRST_MEMBER_ID`. O `dt` existente é `Cadastro` (`src/pages/ClientsPage.tsx:272`) e o novo
é `Cadastrado por` — o matcher de string do testing-library é exato, então não há colisão.

**Reescrito na fix round 1 (I-1 + M-2) e endurecido no fechamento (N-1).** A primeira versão usava um único card com
`owner_id: FIRST_MEMBER_ID` e asserções soltas (`findByText('Cadastrado por')` +
`getByText('Bernardo')`); `FIRST_MEMBER_ID` **é** `members[0].user_id`, então trocar a resolução por
`teamMemberName(members, members[0].user_id)` sobrevivia verde (medido: `Tests 14 passed (14)`, exit 0).
Com dois clientes de autores diferentes o atalho entregaria dois 'Bernardo' e nenhum 'irmao@ber.dev'. A
segunda versão travava os **comprimentos** (`getAllByText('Bernardo')` com `toHaveLength(1)`), e isso ainda
deixa passar a **permutação**: medir `loadState.clients[(i + 1) % …].owner_id` em `ClientsPage.tsx:281` — cada
card exibindo o autor do vizinho — ficou verde (`Tests 14 passed (14)`, exit 0). A forma final mapeia cada
rótulo no par `{empresa, autor}` (a empresa vem de `rotulo.closest('.rounded-2xl')?.querySelector('h2')`, o
autor do `dd` irmão do próprio `dt`) e compara com `toEqual`: o mesmo mutante agora falha, e o MU-A continua
morto (`1 failed | 13 passed (14)`). Duas escolhas de matcher são deliberadas: o `await` ancora no
**nome do cliente** (`findByText('Empresa B')`) e não no rótulo — com dois cards, `findByText('Cadastrado por')`
lançaria `Found multiple elements with the text: Cadastrado por`, uma colisão que mataria o mutante pelo motivo
errado (M-2); e `getAllByText('Cadastrado por')` é o que exige as duas linhas. Na ficha o singular
continua correto: há uma única superfície de render por página. **Task 14 copia esta forma** — o pareamento
nome↔cartão é o que define "quem cadastrou **este** cliente".

- [ ] **Step 3: Rodar para confirmar o RED**

Run: `npx vitest run src/pages/ClientsPage.test.tsx`
Expected: FAIL — **13 casos passam** (os 12 pré-existentes + `'não exibe autoria para uma conta sem equipe'`,
que é guarda de regressão) e **1 falha**: `'mostra quem cadastrou o cliente…'` com `Unable to find an
element with the text: Cadastrado por`. Medido: `Tests 1 failed | 13 passed (14)`
(`t13rev-red-list.clean.txt`). A contagem anterior ("12 casos passam") estava errada em uma unidade e se
contradizia com a frase seguinte, que já declarava o segundo caso como guarda verde — corrigido na fix
round 1 (M-1). Com o caso reescrito (I-1), o RED continua pelo mesmo motivo: `findByText('Empresa B')`
resolve na lista sem autoria, e a primeira asserção que exige a linha é `getAllByText('Cadastrado por')`.
O caso de guarda não deve ser apresentado como RED.

- [ ] **Step 4: Estender o tipo**

Em `src/types/client.ts`, dentro de `Client` (linha 40-52), ao lado de `owner_id`:

```ts
export interface Client extends ClientWrite {
  id: string
  owner_id: string
  team_id?: string | null
  updated_by?: string | null
  creation_key: string
```

Opcional pelo mesmo motivo da Task 12: os fixtures de `Client` montados em `ClientsPage.test.tsx`,
`ClientDetailPage.test.tsx`, `ClientForm.test.tsx`, `PipelinePage.test.tsx` e nos testes de serviços não
declaram esses campos. `ClientWrite` (linha 21-38) já não contém `owner_id`, portanto nenhuma gravação
passa a enviar `team_id`/`updated_by` — não há `Omit` a ajustar aqui.

- [ ] **Step 5: Implementar a linha no card da lista**

Em `src/pages/ClientsPage.tsx`, importar (depois de `import { Select }`, linha 17):

```ts
import { teamMemberName } from '../lib/teams'
import { useTeamContext } from '../hooks/useTeamContext'
```

Obter os membros no topo de `ClientsPage()` (depois de `const navigate = useNavigate()`, linha 55):

```ts
  const { members } = useTeamContext()
```

Acrescentar o item dentro do `dl` existente, depois do bloco **Cadastro**
(`src/pages/ClientsPage.tsx:271-274`):

```tsx
                      <div className="col-span-2">
                        <dt className="text-xs text-muted">Cadastro</dt>
                        <dd className="text-ink">{formatDate(client.created_at)}</dd>
                      </div>
                      {members.length > 0 && (
                        <div className="col-span-2">
                          <dt className="text-xs text-muted">Cadastrado por</dt>
                          <dd className="text-ink">{teamMemberName(members, client.owner_id)}</dd>
                        </div>
                      )}
```

`col-span-2` mantém a grade 2×N do card alinhada; uma coluna solta ao lado de "Cadastro" deixaria a
última linha pela metade. Sem equipe (`members.length === 0`) a linha some — o autor seria sempre o
próprio usuário, e "Autor anterior" para um lead/cliente dele seria mentira.

- [ ] **Step 6: Rodar para confirmar o GREEN da lista**

Run: `npx vitest run src/pages/ClientsPage.test.tsx`
Expected: PASS — 14 casos (12 + 2).

- [ ] **Step 7: Teste RED da ficha**

`ClientDetailPage.test.tsx` tem um único `renderPage()` (`:171-180`). Importar:

```tsx
import { TeamContext, type TeamContextValue } from '../components/teams/teamContext'
import { FIRST_MEMBER_ID, SECOND_MEMBER_ID, teamValueFixture } from '../test/teamFixtures'
```

Transformar o harness em:

```tsx
function renderPage(value: TeamContextValue = teamValueFixture()) {
  return render(
    <TeamContext.Provider value={value}>
      <MemoryRouter initialEntries={['/clientes/client-1']}>
        <Routes>
          <Route path="/clientes" element={<div>Lista de clientes</div>} />
          <Route path="/clientes/:id" element={<ClientDetailPage />} />
        </Routes>
      </MemoryRouter>
    </TeamContext.Provider>,
  )
}
```

Adicionar os casos ao `describe('ClientDetailPage', …)` existente:

```tsx
  it('mostra quem cadastrou e quem alterou o cliente por último', async () => {
    getClient.mockResolvedValue(makeDetail({
      client: makeClient({ owner_id: FIRST_MEMBER_ID, updated_by: SECOND_MEMBER_ID }),
    }))
    renderPage()

    const criado = await screen.findByText('Cadastrado por')
    expect(criado.parentElement?.querySelector('dd')?.textContent).toBe('Bernardo')
    expect(screen.getByText('Última alteração por').parentElement?.querySelector('dd')?.textContent).toBe('irmao@ber.dev')
  })

  it('não diz que houve alteração quando quem alterou é quem cadastrou', async () => {
    getClient.mockResolvedValue(makeDetail({
      client: makeClient({ owner_id: FIRST_MEMBER_ID, updated_by: FIRST_MEMBER_ID }),
    }))
    renderPage()

    expect((await screen.findByText('Cadastrado por')).parentElement?.querySelector('dd')?.textContent).toBe('Bernardo')
    expect(screen.queryByText('Última alteração por')).toBeNull()
  })

  it('mantém traço quando o cliente não tem updated_by registrado', async () => {
    getClient.mockResolvedValue(makeDetail({
      client: makeClient({ owner_id: FIRST_MEMBER_ID, updated_by: null }),
    }))
    renderPage()

    const alterado = await screen.findByText('Última alteração por')
    expect(alterado.parentElement?.querySelector('dd')?.textContent).toBe('—')
    expect(screen.getByText('Cadastrado por').parentElement?.querySelector('dd')?.textContent).toBe('Bernardo')
  })

  it('não exibe autoria na ficha quando a conta ainda não tem equipe', async () => {
    renderPage(teamValueFixture({ members: [] }))

    expect(await screen.findByRole('heading', { name: 'Empresa A' })).toBeTruthy()
    expect(screen.queryByText('Cadastrado por')).toBeNull()
    expect(screen.queryByText('Última alteração por')).toBeNull()
  })
```

**Os quatro casos acima são a forma final da fix round 1** (I-2 + I-3), não a primeira. Duas mudanças de
força, cada uma com um mutante medido contra ela:

- **Cada nome amarrado ao `dd` do próprio `dt` (I-2).** `InfoRow` (`src/pages/ClientDetailPage.tsx:79-86`)
  renderiza `div > dt + dd` com `<dd>{value || '—'}</dd>`, então o par é alcançável pelo `parentElement` do
  `dt`. As asserções soltas da primeira versão (`getByText('Bernardo')` + `getByText('irmao@ber.dev')`)
  deixavam sobreviver a inversão dos dois campos — `Cadastrado por` recebendo `updated_by` e vice-versa
  (medido: `Tests 19 passed (19)`, exit 0). Trocados os rótulos, os dois nomes continuam presentes no
  documento; amarrando cada um ao seu `dd`, não.
- **Quarto caso, o traço de `updated_by` nulo (I-3).** É o único registro positivo do ramo `: null` de
  `:314`: `makeClient()` do arquivo não declara `updated_by`, então os 16 pré-existentes já caem nesse ramo
  sem asser nada sobre ele, e `'—'` aparece em dezenas de linhas da ficha. Remover o ternário sobrevivia
  (medido: `Tests 19 passed (19)`, exit 0); com o caso, morre com
  `expected 'Autor anterior' to be '—'` (exit 1).
  A distinção que o caso grava é a mesma do comentário de `:310-312`: **`'—'` = linha anterior à migration**
  (`updated_by` nulo, a linha existe porque `null !== owner_id` passa na guarda) versus **`'Autor anterior'` =
  autor fora da equipe** (id presente que não está em `members`, valor de `UNKNOWN_AUTHOR_LABEL`,
  `src/lib/teams.ts:9`). São coisas diferentes e não devem ser confundidas num teste.

O segundo caso é o espelho do caso 9 que a Task 12 fechou na fix round 1: `makeClient()` do arquivo tem
`owner_id: 'owner-1'` e os fixtures pré-existentes não declaram `updated_by`, então **sem a condição do
Step 9 o caso simplesmente não existe** — é ele que mata o mutante de renderizar a linha sempre. Use os
dois ids do fixture (`FIRST_MEMBER_ID`/`SECOND_MEMBER_ID`), nunca `'owner-1'`, que viraria 'Autor anterior'.

- [ ] **Step 8: Rodar para confirmar o RED da ficha**

Run: `npx vitest run src/pages/ClientDetailPage.test.tsx`
Expected: FAIL — os 16 casos existentes passam e **três** dos novos falham, porque cada um abre com
`findByText` de um rótulo que só nasce no Step 9: `'mostra quem cadastrou e quem alterou…'` e `'não diz que
houve alteração…'` com `Unable to find an element with the text: Cadastrado por`, e
`'mantém traço quando o cliente não tem updated_by registrado'` com
`Unable to find an element with the text: Última alteração por`. Ou seja, `3 failed | 17 passed (20)` — os
17 verdes são os 16 pré-existentes mais a guarda `'não exibe autoria na ficha…'`, que já passa antes do
Step 9 e é guarda de regressão contra o mutante do gate `members.length > 0`; registre assim, não como RED.
(Contagem corrigida duas vezes: o texto original prometia que só o primeiro caso falhava e contava o do meio
como guarda; a fix round 1 desta task acrescentou o quarto caso, que também é RED, então o par medido com os
três casos originais — `2 failed | 17 passed (19)`, `t13rev-red-detail.clean.txt` — passa a
`3 failed | 17 passed (20)`. A mensagem do quarto caso é derivada do mesmo mecanismo dos outros dois, não
corrida: reproduzir o RED agora exigiria reverter produção, fora do escopo desta round.) Se aparecer
`useTeamContext deve ser usado dentro <TeamProvider>` nos casos existentes, o harness não foi aplicado —
o arquivo só tem um `renderPage()`, então a correção é no helper. Não ajuste caso pré-existente que quebrar
ao ganhar o provider: a causa seria a página, não o teste.

- [ ] **Step 9: Implementar as linhas da ficha**

`ClientDetailPage` tem o mesmo formato da ficha de lead: `LeadDetailPage()` só resolve o `:id` e
`ClientDetailContent` renderiza o cartão. Importar (depois de `import { ClientHistory }`, linha 21):

```ts
import { teamMemberName } from '../lib/teams'
import { useTeamContext } from '../hooks/useTeamContext'
```

Em `ClientDetailContent`, depois de `const { toast } = useToast()` (linha **103** — a 102 é o `const navigate = useNavigate()`; conferir o texto vizinho antes de editar):

```ts
  const { members } = useTeamContext()
```

Inserir as linhas entre **Cadastrado em** e **Convertido em** (`src/pages/ClientDetailPage.tsx:303-304`),
na mesma forma que a ficha de lead entregou na fix round da Task 12:

```tsx
                <InfoRow label="Cadastrado em" value={formatDate(detail.client.created_at)} />
                {members.length > 0 && (
                  <>
                    <InfoRow label="Cadastrado por" value={teamMemberName(members, detail.client.owner_id)} />
                    {/* O trigger 0011 carimba updated_by := auth.uid() no próprio INSERT, então
                        updated_by === owner_id não registra nenhuma edição: a linha fica ausente.
                        updated_by nulo (linha anterior à migration) mantém a linha com '—'. */}
                    {detail.client.updated_by !== detail.client.owner_id && (
                      <InfoRow label="Última alteração por" value={detail.client.updated_by ? teamMemberName(members, detail.client.updated_by) : null} />
                    )}
                  </>
                )}
                <InfoRow label="Convertido em" value={detail.client.converted_at ? formatDate(detail.client.converted_at) : null} />
```

Não usar `updated_by ? ... : null` sozinho: como o trigger carimba `updated_by` no INSERT, um cliente que
ninguém editou ainda chega com `updated_by === owner_id` e a ficha afirmaria uma alteração que não existiu
(é exatamente o I-2 que a Task 12 fechou; a ficha de lead em `src/pages/LeadDetailPage.tsx:389-395` é a
referência). `null` mantém a linha com `—` porque significa **"linha anterior à migration"**, que é outra
coisa do que **"autor fora da equipe"** — esse sim renderiza o rótulo `'Autor anterior'`
(`UNKNOWN_AUTHOR_LABEL`, `src/lib/teams.ts:9`), porque `teamMemberName` recebe um id presente que não está
em `members`. Não colapsar os dois casos num só: o quarto caso da fix round 1 existe justamente para gravar
o primeiro. O rótulo **Responsável** já existe na mesma lista
(`src/pages/ClientDetailPage.tsx:290`, `responsible_name`), então a autoria usa **Cadastrado por** —
mesma decisão da Task 12.

- [ ] **Step 10: Rodar para confirmar o GREEN da ficha**

Run: `npx vitest run src/pages/ClientDetailPage.test.tsx`
Expected: PASS — todos os casos do arquivo (**16 pré-existentes + 4 novos = 20**). A soma era 19 com os três
casos originais; o quarto (`'mantém traço quando o cliente não tem updated_by registrado'`) é da fix round 1
desta task. Medido na round: `Tests 20 passed (20)` (`t13f1-detail-green.txt`).

- [ ] **Step 11: Gate da task (focus — Ruling R8 do ledger)**

**Não rode `npm test` inteiro** — duas suítes Vitest concorrentes deadlockam neste repo (testes verdes,
exit 1); a suíte completa é do controlador. Rode só os arquivos que esta task toca, mais os consumidores
diretos do tipo `Client`:

Run: `npx vitest run src/pages/ClientsPage.test.tsx src/pages/ClientDetailPage.test.tsx src/components/clients src/services/clientService.test.ts src/pages/PipelinePage.test.tsx`
Expected: PASS — 7 arquivos (ClientsPage, ClientDetailPage, PipelinePage, `src/components/clients/ClientForm`,
`src/components/clients/ClientFinancePanel`, `src/components/clients/ClientHistory` e `clientService`).
Não existe `src/pages/ClientForm.test.tsx`. Na fix round 1 o gate acresce **`src/pages/LeadDetailPage.test.tsx`**
(8 arquivos): o quarto caso trava o par `'—'`/`'Autor anterior'`, que é exatamente o contrato da ficha de
lead — é a regressão dele que se roda como vizinha. Continua sendo gate focado: `npm test` inteiro é do
controlador.

Run: `npm run build`
Expected: exit 0 (`tsc -b` — imports não usados em `.test.tsx` quebram aqui, `noUnusedLocals`).

Run: `npx oxlint src/pages/ClientsPage.tsx src/pages/ClientDetailPage.tsx src/types/client.ts src/pages/ClientsPage.test.tsx src/pages/ClientDetailPage.test.tsx`
Expected: exit 0, sem erro novo. A baseline do repo inteiro é do controlador.

`AppRoutes.test.tsx` não é afetado porque mockeia `../pages/ClientsPage`
(`src/routes/AppRoutes.test.tsx:47`) e `../pages/ClientDetailPage` (`:49`) — nenhuma das duas páginas é
renderizada ali. `ClientDetailPage.test.tsx` já mockeia `ClientFinancePanel` (`:53`) e `clientService`
(`:27`), então envolver o provider não abre rede.

- [ ] **Step 12: Commits locais (autorizados pelo dispatch; nunca push)**

```bash
git add src/types/client.ts src/pages/ClientsPage.tsx src/pages/ClientsPage.test.tsx src/pages/ClientDetailPage.tsx src/pages/ClientDetailPage.test.tsx
git commit -m "feat: exibir quem cadastrou cada cliente"
```

Depois, se o texto do plano foi corrigido ao implementar (contagem de casos, condição de `updated_by`,
referências de linha do gate), espelhe em `docs/superpowers/plans/2026-11-30-etapa3-equipe-colaboracao.md`
e comite à parte: `git commit -m "docs(wp4): espelhar a task 13 no plano"`. Sem git identity configurada,
prefixe `git -c user.name=… -c user.email=… commit …`.

---

### Task 14: Autoria visível em Projetos e Despesas

Fecha o item 1 do *Amendment de escopo* nos dois módulos que faltam. Mesmos rótulos ("Cadastrado por" /
"Última alteração por"), mesma `teamMemberName`, mesma regra de silêncio quando a conta ainda não tem
equipe. Nenhuma coluna nova de banco: `projects.updated_by` e `financial_expenses.updated_by` já são
criadas pelo loop da Task 4.

**Decisão de interface (documentar no relatório):** `ExpensePanel` recebe `members?: TeamMember[]` **como
prop opcional** e **não** chama `useTeamContext()`. Motivo verificado: `src/components/finance/ExpensePanel.test.tsx`
tem 17 chamadas `render(<ExpensePanel …` e cada uma precisaria de um provider novo; o prop opcional mantém o
componente testável isoladamente e deixa nos dois pais — únicos donos reais da equipe — a decisão do que
exibir. Os demais consumidores (páginas) usam o contexto normalmente.

**Escopo negado (não implementar aqui):** as visões *Cards* e *Kanban* de `ProjectsPage` continuam sem
autoria. A tabela já tem 6 colunas e o Kanban é um grid compacto de cards; adicionar autor ali é mudança de
layout sem pedido. A ficha do projeto cobre o caso de uso ("quem abriu este projeto?").

**Doutrina de teste (regra da suíte, não sugestão):** as três regras abaixo vêm das correções I-1/I-2/M-2/N-1
da Task 13, medidas com mutantes. Testes que não as cumprem são devolvidos na revisão.
1. **Vincule o valor ao rótulo.** `rotulo.parentElement?.querySelector('dd')?.textContent` — nunca
   `screen.getByText('Bernardo')` solto: com um `<dt>`/`<dd>` trocados o texto solto continua verde.
2. **Pareie, não conte.** Com mais de uma linha, asserção o par `{nome, autor}` de cada linha com `toEqual`.
   `getAllByText(...).length === N` sobrevive à permutação `projects[(i + 1) % n].owner_id`.
3. **Pine o ramo do `'—'`.** `updated_by: null` (linha anterior à migration 0011) precisa de um caso próprio,
   afirmado, não dependente de colisão de texto.

**Files:**
- Modify: `src/types/project.ts:10-34` (interface `Project` ganha `team_id?`/`updated_by?`; `ProjectListItem`
  em `:129` e `ProjectDetail` em `:133` estendem `Project` e herdam os campos)
- Modify: `src/types/finance.ts:73-91` (interface `FinancialExpense` ganha `team_id?`/`updated_by?`)
- Modify: `src/pages/ProjectsPage.tsx:75-76` (hook), `:345-350` (`<thead>`), `:355-363` (`<td>`)
- Modify: `src/pages/ProjectDetailPage.tsx:84-85` (hook), `:337-344` (bloco `<dl>`)
- Modify: `src/components/finance/ExpensePanel.tsx:16-21` (`ExpensePanelProps`), `:67` (desestruturação),
  `:156` (parágrafo da categoria — a 158 é o parágrafo de `notes`)
- Modify: `src/pages/FinancePage.tsx:33-34` (hook) e `:156` (repasse)
- Modify: `src/components/clients/ClientFinancePanel.tsx` (hook no componente) e `:162` (repasse)
- Test: `src/pages/ProjectsPage.test.tsx` (16 sites `render(<MemoryRouter><ProjectsPage /></MemoryRouter>)`
  em 70, 79, 85, 96, 105, 125, 138, 151, 158, 179, 191, 218, 256, 279, 303, 350 + 2 casos novos)
- Test: `src/pages/ProjectDetailPage.test.tsx` (`renderPage():73-75`, `renderNavigablePage():77-85` + 4 casos)
- Test: `src/pages/FinancePage.test.tsx` (10 sites: 72, 80, 95, 112, 125, 138, 164, 182, 202, 216 + 1 caso)
- Test: `src/components/clients/ClientFinancePanel.test.tsx` (`renderPanel():82-88`, `rerender` em
  `:346-350` e `:370-374` + 1 caso)
- Test: `src/components/finance/ExpensePanel.test.tsx` (3 casos novos — pareamento, `members={[]}` e sem prop;
  os 17 sites `render(<ExpensePanel …` dos 19 casos existentes ficam intactos, o prop é opcional)

**Interfaces:**
- Consumes: `useTeamContext()` → `{ members }` (Task 7); `teamMemberName` e `UNKNOWN_AUTHOR_LABEL` (Task 1),
  ambos de `src/lib/teams.ts`; `teamValueFixture`, `memberFixtures`, `FIRST_MEMBER_ID`, `SECOND_MEMBER_ID`
  (Task 12) de `src/test/teamFixtures.ts`; `type TeamMember` (Task 1).
- Produces: `Project.team_id?: string | null`, `Project.updated_by?: string | null`,
  `FinancialExpense.team_id?: string | null`, `FinancialExpense.updated_by?: string | null`,
  `ExpensePanelProps.members?: TeamMember[]`. A Task 16 usa apenas o gate.

- [ ] **Step 1: Extrair o harness de equipe nos quatro arquivos que passam a consumir o contexto**

Nenhuma asserção nova — é refactor de harness, e por isso roda **verde** antes do RED. Quatro arquivos:

**a) `src/pages/ProjectsPage.test.tsx`.** As 16 chamadas são a mesma string literal, então uma única edição
"substituir todas" resolve; adicione o helper depois do `deferred<T>()` (linha ~52) e os imports:

```tsx
import { TeamContext, type TeamContextValue } from '../components/teams/teamContext'
import { FIRST_MEMBER_ID, SECOND_MEMBER_ID, teamValueFixture } from '../test/teamFixtures'

function renderPage(value: TeamContextValue = teamValueFixture()) {
  return render(
    <TeamContext.Provider value={value}>
      <MemoryRouter><ProjectsPage /></MemoryRouter>
    </TeamContext.Provider>,
  )
}
```

`render(<MemoryRouter><ProjectsPage /></MemoryRouter>)` → `renderPage()` nas 16 ocorrências (15 `it(` que
viram 17 casos por causa do `it.each` de `:299`). O arquivo já mocka `useToast` (`:19-23`), então não precisa
de `ToastContext.Provider`. Não importe `TeamMember` aqui: nenhuma asserção desta task usa o tipo neste
arquivo e `noUnusedLocals` quebra o build.

**b) `src/pages/ProjectDetailPage.test.tsx`.** Envolver os dois helpers, mantendo os `Routes` intactos:

```tsx
import { TeamContext, type TeamContextValue } from '../components/teams/teamContext'
import { FIRST_MEMBER_ID, SECOND_MEMBER_ID, teamValueFixture } from '../test/teamFixtures'

function renderPage(value: TeamContextValue = teamValueFixture()) {
  return render(
    <TeamContext.Provider value={value}>
      <MemoryRouter initialEntries={['/projetos/p1']}>
        <Routes><Route path="/projetos/:id" element={<ProjectDetailPage />} /></Routes>
      </MemoryRouter>
    </TeamContext.Provider>,
  )
}

function renderNavigablePage(value: TeamContextValue = teamValueFixture()) {
  return render(
    <TeamContext.Provider value={value}>
      <MemoryRouter initialEntries={['/projetos/p1']}>
        <Routes>
          <Route path="/projetos/:id" element={<><ProjectDetailPage /><RouteNavigator /></>} />
        </Routes>
      </MemoryRouter>
    </TeamContext.Provider>,
  )
}
```

**c) `src/pages/FinancePage.test.tsx`.** Dez sites: nove `render(<FinancePage />)` (72, 80, 95, 112, 125,
138, 164, 182, 202) e um `const { container } = render(<FinancePage />)` (216). Substitua todos por
`renderPage()`:

```tsx
import { TeamContext, type TeamContextValue } from '../components/teams/teamContext'
import { FIRST_MEMBER_ID, SECOND_MEMBER_ID, teamValueFixture } from '../test/teamFixtures'
import type { TeamMember } from '../types/team'

function renderPage(value: TeamContextValue = teamValueFixture()) {
  return render(
    <TeamContext.Provider value={value}>
      <FinancePage />
    </TeamContext.Provider>,
  )
}
```

`TeamMember` entra pelo mock do `ExpensePanel` (Step 5) e `SECOND_MEMBER_ID` pelo caso do repasse — aqui os
dois são usados, então o import não é morto.

**d) `src/components/clients/ClientFinancePanel.test.tsx`.** O helper `renderPanel(clientId, clientName,
refreshToken)` (`:82-88`) ganha o provider **e** os dois blocos `rerender(...)` de `:346-350` e `:370-374`
precisam do mesmo wrapper — um `rerender` sem provider monta o painel fora do contexto e o `useTeamContext()`
lança:

```tsx
import { TeamContext } from '../../components/teams/teamContext'
import { FIRST_MEMBER_ID, SECOND_MEMBER_ID, teamValueFixture } from '../../test/teamFixtures'
import type { TeamMember } from '../../types/team'

function renderPanel(clientId = 'client-1', clientName = 'Empresa A', refreshToken?: number) {
  return render(
    <TeamContext.Provider value={teamValueFixture()}>
      <MemoryRouter>
        <ClientFinancePanel clientId={clientId} clientName={clientName} refreshToken={refreshToken} />
      </MemoryRouter>
    </TeamContext.Provider>,
  )
}
```

Caminhos com dois níveis (`src/components/clients/`): o contexto está em `../teams/teamContext` relativo a
`components/`, então daqui é `../../components/teams/teamContext`.

```tsx
    rerender(
      <TeamContext.Provider value={teamValueFixture()}>
        <MemoryRouter>
          <ClientFinancePanel clientId="client-1" clientName="Empresa A" refreshToken={1} />
        </MemoryRouter>
      </TeamContext.Provider>,
    )
```

(idem para o bloco de `:370-374`, com `clientId="client-2" clientName="Empresa B"`.)

- [ ] **Step 2: Rodar o harness focado e exigir verde total**

Run: `npm test src/pages/ProjectsPage.test.tsx src/pages/ProjectDetailPage.test.tsx src/components/finance/ExpensePanel.test.tsx src/pages/FinancePage.test.tsx src/components/clients/ClientFinancePanel.test.tsx`
Expected: **5 arquivos, 83 casos PASS** (ProjectDetailPage 23, ProjectsPage 17, ExpensePanel 19,
ClientFinancePanel 14, FinancePage 10). Esta etapa não adiciona comportamento; qualquer falha aqui é wrap
faltando (conte a linha do erro e volte ao Step 1), não um bug de produto. **Não rode a suíte inteira** — o
gate completo é do controlador no fim da task, e duas suítes Vitest simultâneas deadlock nesta máquina.

- [ ] **Step 3: Escrever os testes RED da lista de projetos**

Em `src/pages/ProjectsPage.test.tsx`, dentro de `describe('ProjectsPage', …)`. A visão padrão é `'cards'`
(`src/pages/ProjectsPage.tsx:77`), então o teste clica no botão "Lista" (`:234-236`, nome acessível "Lista"
porque o ícone é `aria-hidden`):

```tsx
  it('pareia projeto e autor em cada linha da lista', async () => {
    listProjects.mockResolvedValue({
      projects: [
        { ...project, id: 'p1', name: 'Projeto Alfa', owner_id: FIRST_MEMBER_ID },
        { ...project, id: 'p2', name: 'Projeto Beta', owner_id: SECOND_MEMBER_ID },
      ],
      total: 2,
    })
    const { container } = renderPage()
    fireEvent.click(await screen.findByRole('button', { name: 'Lista' }))

    const cabecalho = await screen.findByRole('columnheader', { name: 'Cadastrado por' })
    const celulasDoCabecalho = Array.from(cabecalho.parentElement?.children ?? [])
    const indice = celulasDoCabecalho.indexOf(cabecalho)
    const pares = Array.from(container.querySelectorAll('tbody tr')).map((tr) => {
      const celulas = Array.from(tr.children)
      return {
        projeto: celulas[0]?.querySelector('a')?.textContent?.trim(),
        autor: celulas[indice]?.textContent,
      }
    })
    expect(pares).toEqual([
      { projeto: 'Projeto Alfa', autor: 'Bernardo' },
      { projeto: 'Projeto Beta', autor: 'irmao@ber.dev' },
    ])
  })

  it('não adiciona a coluna de autoria antes de existir equipe', async () => {
    listProjects.mockResolvedValue({ projects: [{ ...project, owner_id: FIRST_MEMBER_ID }], total: 1 })
    renderPage(teamValueFixture({ members: [] }))
    fireEvent.click(await screen.findByRole('button', { name: 'Lista' }))
    await screen.findByRole('table')

    expect(screen.queryByRole('columnheader', { name: 'Cadastrado por' })).toBeNull()
    expect(screen.getAllByRole('columnheader')).toHaveLength(6)
  })
```

`columnheader`/célula em vez de texto solto: o mesmo arquivo já tem "Site da Empresa" e "Empresa A" em outros
nós, e a coluna nova não pode colidir. Importe `SECOND_MEMBER_ID` junto de `FIRST_MEMBER_ID` na linha do
fixture. **O índice da coluna é lido do próprio `<th>`** — assim o teste morre se a célula de autoria nascer
na coluna errada, e o par nome↔autor morre se as linhas forem permutadas. A versão antiga (uma linha só,
`getByRole('cell', { name: 'Bernardo' })`) passava com `members[0].user_id` fixo: o `…0201` do `FIRST_MEMBER_ID`
é o primeiro membro, então o atalho errado não era detectável. É o mesmo defeito I-1/M-2/N-1 fechado na
Task 13 — a forma pareada é a que sobrevive.

- [ ] **Step 4: Escrever os testes RED da ficha do projeto**

Em `src/pages/ProjectDetailPage.test.tsx`. O `owner_id: 'owner-1'` mora em `projectRecord` (`:34`), que o
fixture `project` (`:42-45`) espalha; cada caso abaixo sobrescreve os dois autores. Importe
`SECOND_MEMBER_ID` junto de `FIRST_MEMBER_ID`.

```tsx
  it('pareia cada rótulo de autoria com o dd da própria linha', async () => {
    getProject.mockResolvedValue({ ...project, owner_id: SECOND_MEMBER_ID, updated_by: FIRST_MEMBER_ID })
    renderPage()

    const criado = await screen.findByText('Cadastrado por')
    expect(criado.parentElement?.querySelector('dd')?.textContent).toBe('irmao@ber.dev')
    expect(screen.getByText('Última alteração por').parentElement?.querySelector('dd')?.textContent)
      .toBe('Bernardo')
  })

  it('marca com traço o projeto anterior à migration de equipe', async () => {
    getProject.mockResolvedValue({ ...project, owner_id: FIRST_MEMBER_ID, updated_by: null })
    renderPage()

    await screen.findByText('Cadastrado por')
    expect(screen.getByText('Última alteração por').parentElement?.querySelector('dd')?.textContent).toBe('—')
  })

  it('omite a alteração quando quem cadastrou é quem alterou', async () => {
    getProject.mockResolvedValue({ ...project, owner_id: FIRST_MEMBER_ID, updated_by: FIRST_MEMBER_ID })
    renderPage()

    await screen.findByText('Cadastrado por')
    expect(screen.queryByText('Última alteração por')).toBeNull()
  })

  it('não exibe autoria na ficha antes de existir equipe', async () => {
    getProject.mockResolvedValue({
      ...project, owner_id: FIRST_MEMBER_ID, updated_by: SECOND_MEMBER_ID,
    })
    renderPage(teamValueFixture({ members: [] }))

    expect((await screen.findByRole('heading', { name: 'Site da Empresa' })).textContent)
      .toBe('Site da Empresa')
    expect(screen.queryByText('Cadastrado por')).toBeNull()
    expect(screen.queryByText('Bernardo')).toBeNull()
  })
```

O pareamento usa `owner_id: SECOND_MEMBER_ID` **de propósito**: `FIRST_MEMBER_ID` é `members[0]`, então uma
implementação que lesse o primeiro membro em vez do `owner_id` da linha devolveria `'Bernardo'` e o teste
passaria falso. Colocando o criador na segunda posição, o atalho `members[0]` produz o nome errado para
`Cadastrado por` e o caso morre. (Fix round 1, M-1 — a versão original do case não distinguia lookup de
atalho em nenhuma das duas linhas.)

Quatro casos, não dois — cada um morre com um mutante diferente:
`<dt>`/`<dd>` invertidos, `'—'` sumindo, e a regra de silêncio do trigger (`updated_by === owner_id` = linha
nunca editada) trocada por "sempre mostra". O segundo membro tem `full_name: null` no fixture compartilhado,
então `teamMemberName` cai no e-mail `irmao@ber.dev` — é o caminho `match?.full_name ?? match?.email` que
queremos exercitar aqui também. As duas asserções soltas da versão anterior (`getByText('Bernardo')` /
`getByText('irmao@ber.dev')`) passavam com rótulo e valor invertidos; `parentElement?.querySelector('dd')` não.

- [ ] **Step 5: Escrever os testes RED das despesas e do repasse**

`src/components/finance/ExpensePanel.test.tsx` — o fixture `expense` (`:14-18`) usa `owner_id: 'owner'`, que
nenhum membro resolve; o caso sobrescreve para `FIRST_MEMBER_ID`. Como o `<span>` fica **dentro** do
parágrafo da categoria, a asserção é no texto do próprio span:

```tsx
import { FIRST_MEMBER_ID, SECOND_MEMBER_ID, memberFixtures } from '../../test/teamFixtures'

  it('pareia despesa e autor no painel', async () => {
    mocks.listExpenses.mockResolvedValue([
      { ...expense, owner_id: FIRST_MEMBER_ID },
      {
        ...expense, id: 'expense-2', description: 'Luz', category_id: null,
        expense_date: '2026-11-02', owner_id: SECOND_MEMBER_ID,
      },
    ])
    const { container } = render(<ExpensePanel projects={[]} contracts={[]} members={memberFixtures} />)
    await screen.findByText('Servidor')

    const pares = Array.from(container.querySelectorAll('article')).map((cartao) => ({
      despesa: cartao.querySelector('h3')?.textContent?.trim(),
      linha: cartao.querySelector('p')?.textContent,
    }))
    expect(pares).toEqual([
      { despesa: 'Servidor', linha: 'Hospedagem · 2026-11-01 · por Bernardo' },
      { despesa: 'Luz', linha: 'Sem categoria · 2026-11-02 · por irmao@ber.dev' },
    ])
  })

  it('omite o autor no painel quando a conta não tem equipe', async () => {
    const { container } = render(<ExpensePanel projects={[]} contracts={[]} members={[]} />)
    await screen.findByText('Servidor')

    expect(container.querySelector('article p')?.textContent).toBe('Hospedagem · 2026-11-01')
  })

  it('mantém a linha da despesa intacta sem o prop members', async () => {
    const { container } = render(<ExpensePanel projects={[]} contracts={[]} />)
    await screen.findByText('Servidor')

    expect(container.querySelector('article p')?.textContent).toBe('Hospedagem · 2026-11-01')
  })
```

**Não use `findByText('por Bernardo')`** — o texto normalizado do `<span>` é `· por Bernardo` (o separador
mora dentro do próprio span), então a string exata do plano nunca casa e o teste fica vermelho para sempre.
A asserção vai na linha completa do `<p>` do cartão, pareada com o `<h3>` do mesmo cartão: é isso que detecta
a permutação de autores entre despesas. O fixture tem `owner_id: 'owner'` (`:14`), que nenhum membro resolve
por isso o caso sobrescreve; os 17 sites `render(<ExpensePanel …` que restam dos 19 casos anteriores seguem
**sem** `members` e têm de continuar verdes — o prop é opcional.

**O caso `members={[]}` não é redundante com o caso sem prop.** `TeamProvider.tsx:94` publica
`members: snapshot?.members ?? NO_MEMBERS`, então `[]` é o valor real de toda conta sem equipe — é por prop
vazio que o painel decide ocultar a autoria, não por prop ausente. Com `members?.length` mutado para
`members`, um array vazio é truthy e o cartão passa a renderizar `· por Autor anterior` mentindo para a
dona da conta; só este caso pega. (Fix round 1, achado I-1 da revisão da task.)

`src/pages/FinancePage.test.tsx` — o mock local (`:28`) passa a expor o prop; não dá para assertion por
texto porque o painel é stub:

```tsx
vi.mock('../components/finance/ExpensePanel', () => ({
  ExpensePanel: ({ members = [] }: { members?: TeamMember[] }) => (
    <div data-testid="expense-panel" data-members={JSON.stringify(members.map((m) => m.user_id))}>
      Painel de despesas
    </div>
  ),
}))
```

```tsx
  it('repassa os membros da equipe para o painel de despesas', async () => {
    renderPage()
    fireEvent.click(await screen.findByRole('button', { name: 'Despesas' }))

    const panel = await screen.findByTestId('expense-panel')
    expect(JSON.parse(panel.getAttribute('data-members') ?? '[]')).toEqual([
      FIRST_MEMBER_ID, SECOND_MEMBER_ID,
    ])
  })
```

O clique precisa ser **aguardado**: `FinancePage.tsx:112` e `:117` retornam skeleton ou erro antes do bloco
de navegação (`:145`), então o `getByRole` síncrono do plano não encontra o botão na primeira renderização.
A sentinela é o próprio `role=button` de `Despesas`, não um valor em reais — acoplar a espera a
`R$ 1.000,00` quebraria o caso se o fixture de resumo mudasse por outro motivo. (Fix round 1, M-3.)

`src/components/clients/ClientFinancePanel.test.tsx` — mesmo truque no mock `:33-40` (adicione
`members = []` ao desestruturação e o `data-members`), mais um caso:

```tsx
  it('repassa os membros da equipe para o painel de despesas do cliente', async () => {
    renderPanel()
    await screen.findByText('R$ 1.000,00')

    const panel = screen.getByTestId('expense-panel')
    expect(JSON.parse(panel.getAttribute('data-members') ?? '[]')).toEqual([
      FIRST_MEMBER_ID, SECOND_MEMBER_ID,
    ])
  })
```

- [ ] **Step 6: Rodar para confirmar o RED**

Run: `npm test src/pages/ProjectsPage.test.tsx src/pages/ProjectDetailPage.test.tsx src/components/finance/ExpensePanel.test.tsx src/pages/FinancePage.test.tsx src/components/clients/ClientFinancePanel.test.tsx`
Expected: **FAIL** em exatamente **7** dos 11 casos novos — ProjectsPage 1 (pareamento), ProjectDetailPage 3
(pareamento, traço e silêncio), ExpensePanel 1 (pareamento), FinancePage 1 e ClientFinancePanel 1 (repasse).
Os outros **4 são guardas verdes por construção** (a coluna ausente, a ficha sem equipe e as duas linhas da
despesa sem autoria — `members={[]}` e sem prop) e **devem** passar já aqui; se um deles falhar, o wrap do
Step 1 está errado. Os três casos da ficha começam por `await screen.findByText('Cadastrado por')`, que é a
ancoragem rótulo→`dd` e só resolve depois do Step 11 — por isso o silêncio conta como RED, não como guarda.
Falas esperadas: `Unable to find role="columnheader" and name "Cadastrado por"`,
`Unable to find an element with the text: Cadastrado por` (três vezes), e diffs de `toEqual` na lista pareada
e nos dois `data-members` (`[]` contra os dois ids). Se um caso positivo falhar com o mesmo erro do
caso negativo, o harness está errado, não o componente.

- [ ] **Step 7: Adicionar os campos opcionais nos tipos**

`src/types/project.ts`, dentro de `interface Project` (`:10-34`) — mesma estratégia das Tasks 12 e 13:
campos **opcionais** porque 59 arquivos montam fixtures com `owner_id` e não conhecem equipe. `ProjectListItem`
(`:129`) e `ProjectDetail` (`:133`) estendem `Project` e não precisam de mudança:

```ts
export interface Project {
  id: string
  owner_id: string
  team_id?: string | null
  updated_by?: string | null
  // …restante inalterado
}
```

`src/types/finance.ts`, dentro de `interface FinancialExpense` (`:73-91`):

```ts
export interface FinancialExpense {
  id: string
  owner_id: string
  team_id?: string | null
  updated_by?: string | null
  // …restante inalterado
}
```

`ExpenseWrite` (`:93+`) não ganha nada: `team_id` e `updated_by` são escritos pelo banco (trigger da Task 4).

- [ ] **Step 8: Implementar o prop `members` no `ExpensePanel`**

`src/components/finance/ExpensePanel.tsx` — import, prop e span:

```tsx
import { teamMemberName } from '../../lib/teams'
import type { TeamMember } from '../../types/team'

export interface ExpensePanelProps {
  clientId?: string
  projects?: ExpenseProjectOption[]
  contracts?: ExpenseContractOption[]
  showForm?: boolean
  onChanged?: () => void | Promise<void>
  members?: TeamMember[]
}
```

```tsx
export function ExpensePanel({ clientId, projects, contracts, showForm = true, onChanged, members }: ExpensePanelProps) {
```

Substitua a linha inteira `:156` (o `<div>` de cabeçalho do card, que contém o parágrafo `{category?.name ?? 'Sem categoria'} · {expense.expense_date}`) — **não** a 158, que é o parágrafo de `expense.notes`:

```tsx
<div className="flex flex-wrap justify-between gap-3"><div><h3 className="font-semibold text-ink">{expense.description}</h3><p className="text-sm text-muted">{category?.name ?? 'Sem categoria'} · {expense.expense_date}{members?.length ? <span className="text-xs"> · por {teamMemberName(members, expense.owner_id)}</span> : null}</p></div>
```

O `<span>` fica **dentro** do `<p>` para herdar `text-muted` e não criar linha nova no card. Com
`members` ausente ou vazio, nada muda na tela — é o contrato do prop opcional.

- [ ] **Step 9: Repassar a equipe nos dois pais**

`src/pages/FinancePage.tsx` — `FinancePage()` não usa `useToast` (o corpo abre em
`src/pages/FinancePage.tsx:34` com `const [today] = useState(getSaoPauloToday)`), então o hook entra como
**primeira linha do corpo**:

```tsx
import { useTeamContext } from '../hooks/useTeamContext'
// …
export function FinancePage() {
  const { members } = useTeamContext()
  const [today] = useState(getSaoPauloToday)
```

```tsx
    {section === 'expenses' && <ExpensePanel onChanged={refresh} members={members} />}
```

`src/components/clients/ClientFinancePanel.tsx` — o hook vai em `ClientFinancePanelContent`
(`src/components/clients/ClientFinancePanel.tsx:58`), **não** no wrapper `ClientFinancePanel` (`:54`), que é
só `<ClientFinancePanelContent key={clientId} … />` e não tem corpo para hooks. Import com dois níveis
(`components/clients/`):

```tsx
import { useTeamContext } from '../../hooks/useTeamContext'
// …
function ClientFinancePanelContent({ clientId, clientName, refreshToken = 0 }: ClientFinancePanelProps) {
  const { members } = useTeamContext()
  const [snapshot, setSnapshot] = useState<ClientFinanceSnapshot | null>(null)
```

```tsx
    <ExpensePanel clientId={clientId} onChanged={refresh} members={members} />
```

- [ ] **Step 10: Implementar a coluna na lista de projetos**

`src/pages/ProjectsPage.tsx` — hook no topo de `ProjectsPage()` (linha `:76`, depois de `const { toast } = useToast()`):

```tsx
import { useTeamContext } from '../hooks/useTeamContext'
import { teamMemberName } from '../lib/teams'
// …
  const { toast } = useToast()
  const { members } = useTeamContext()
```

No `<thead>` (`:345-350`), sétimo `<th>` condicional — sem ele o `<tbody>` teria mais células que o cabeçalho:

```tsx
                      <tr>
                        <th className="px-4 py-3">Projeto</th><th className="px-4 py-3">Status</th>
                        <th className="px-4 py-3">Prioridade</th><th className="px-4 py-3">Prazo</th>
                        <th className="px-4 py-3">Valor</th><th className="px-4 py-3">Progresso</th>
                        {members.length > 0 && <th className="px-4 py-3">Cadastrado por</th>}
                      </tr>
```

No `<tbody>` (`:355-363`), `<td>` espelhado logo depois da célula de progresso:

```tsx
                          <td className="px-4 py-3">{project.progressPercent === null ? 'Sem tarefas ativas' : `${project.progressPercent}%`}</td>
                          {members.length > 0 && (
                            <td className="px-4 py-3 text-muted">{teamMemberName(members, project.owner_id)}</td>
                          )}
```

- [ ] **Step 11: Implementar as linhas na ficha do projeto**

`src/pages/ProjectDetailPage.tsx` — hook dentro de `ProjectDetailContent` (`:84-85`, **não** em
`ProjectDetailPage()`, que só resolve `:id`):

```tsx
import { useTeamContext } from '../hooks/useTeamContext'
import { teamMemberName } from '../lib/teams'
// …
function ProjectDetailContent({ projectId }: { projectId: string }) {
  const { toast } = useToast()
  const { members } = useTeamContext()
```

No `<dl>` (`:337-344`), depois do par "Responsável" (`:341`) — o par de autor fica junto dos metadados de
pessoa, antes das datas:

```tsx
                <div><dt className="text-xs text-muted">Responsável</dt><dd className="mt-1 text-ink">{project.responsible_name || 'Não definido'}</dd></div>
                {members.length > 0 && (
                  <>
                    <div><dt className="text-xs text-muted">Cadastrado por</dt><dd className="mt-1 text-ink">{teamMemberName(members, project.owner_id)}</dd></div>
                    {/* O trigger de 0011 carimba updated_by := auth.uid() no próprio INSERT: updated_by ===
                        owner_id não registra nenhuma edição, então a linha fica ausente. updated_by nulo é
                        linha anterior à migration e mantém a linha com '—'. */}
                    {project.updated_by !== project.owner_id && (
                      <div><dt className="text-xs text-muted">Última alteração por</dt><dd className="mt-1 text-ink">{project.updated_by ? teamMemberName(members, project.updated_by) : '—'}</dd></div>
                    )}
                  </>
                )}
                <div><dt className="text-xs text-muted">Início</dt><dd className="mt-1 text-ink">{formatProjectDate(project.start_date)}</dd></div>
```

Duas regras, ambas já firmadas em `src/pages/ClientDetailPage.tsx:309-315` e `src/pages/LeadDetailPage.tsx:389-395`:
1. **Silêncio quando criador == alterador.** `updated_by` é escrito pelo trigger no próprio insert, então
   `updated_by === owner_id` não prova nenhuma edição — mostrar "Última alteração por: Bernardo" seria uma
   afirmação falsa (achado I-2 da Task 12). Sem o `!==`, o caso "omite a alteração" fica vermelho.
2. **`'—'` explícito.** `updated_by` nulo é a linha anterior à 0011: mantém a linha com traço em vez de cair
   em `UNKNOWN_AUTHOR_LABEL` ("Autor anterior"), que afirmaria que existe um membro desconhecido. Diferente
   das duas fichas acima, aqui o `<dd>` é inline e **não** tem fallback — o `: '—'` precisa estar escrito, ou
   o caso do traço recebe `''` e falha.

- [ ] **Step 12: Rodar o GREEN focado**

Run: `npm test src/pages/ProjectsPage.test.tsx src/pages/ProjectDetailPage.test.tsx src/components/finance/ExpensePanel.test.tsx src/pages/FinancePage.test.tsx src/components/clients/ClientFinancePanel.test.tsx`
Expected: **94 casos PASS nos 5 arquivos** — ProjectsPage 19 (17 + 2), ProjectDetailPage 27 (23 + 4),
ExpensePanel 22 (19 + 3), FinancePage 11 (10 + 1), ClientFinancePanel 15 (14 + 1). Zero
`console.error`/`console.warn`: `ClientFinancePanel.test.tsx` e `FinancePage.test.tsx` falham por log, e um
provider esquecido produz exatamente o throw de `useTeamContext`. As contagens acima são medidas, não
estimadas — se fechar com número diferente, algum caso foi duplicado ou substituído em vez de adicionado.

- [ ] **Step 13: Gate da task (focus — Ruling R8 do ledger)**

**Não rode `npm test` inteiro** — o controlador é dono da suíte completa e duas suítes Vitest concorrentes
deadlockam neste repo (testes verdes, exit 1). Rode o conjunto que consome os dois tipos e os dois pais:

Run: `npx vitest run src/pages/ProjectsPage.test.tsx src/pages/ProjectDetailPage.test.tsx src/components/finance src/pages/FinancePage.test.tsx src/components/clients/ClientFinancePanel.test.tsx src/services/expenseService.test.ts src/services/projectService.test.ts`
Expected: **13 arquivos / 209 casos PASS** (baseline medida: 13 / 198, mais os 11 novos).

Run: `npm run build`
Expected: exit 0 (`tsc -b` — `noUnusedLocals` quebra import não usado em `.test.tsx`, e o `TeamMember` do mock
`data-members` precisa estar importado).

Run: `npx oxlint src/pages/ProjectsPage.tsx src/pages/ProjectDetailPage.tsx src/components/finance/ExpensePanel.tsx src/pages/FinancePage.tsx src/components/clients/ClientFinancePanel.tsx src/types/project.ts src/types/finance.ts src/pages/ProjectsPage.test.tsx src/pages/ProjectDetailPage.test.tsx src/components/finance/ExpensePanel.test.tsx src/pages/FinancePage.test.tsx src/components/clients/ClientFinancePanel.test.tsx`
Expected: exit 0, sem erro novo. A baseline do repo inteiro é 28 warnings / 0 errors — quem roda é o
controlador.

Pontos verificados que protegem esta task:
- `src/routes/AppRoutes.test.tsx:50-53` mocka `ProjectsPage`, `ProjectNewPage`, `ProjectDetailPage` e
  `FinancePage`, então a rota não sente o novo consumo de contexto.
- `src/pages/ClientDetailPage.test.tsx:53-63` mocka `ClientFinancePanel` inteiro — por isso o painel continua
  testável no arquivo dele sem exigir provider na ficha do cliente.
- `projectBase` (`src/services/projectService.ts:73-81`) e `toExpense` (`src/services/expenseService.ts:29-32`)
  usam rest spread, e as queries usam `select('*')`: os campos opcionais novos **não** exigem mudança de
  serviço. `REQUIRED_PROJECT_FIELDS` (`:29-34`) só valida presença de campos conhecidos, não descarta extras.
- `ProjectListItem` (`src/types/project.ts:129`) e `ProjectDetail` (`:133`) estendem `Project`, e os fixtures
  `makeTask`/`makeRevision`/`makeActivity` (`ProjectDetailPage.test.tsx:47-71`) não mudam.

- [ ] **Step 14: Commits locais (autorizados — Ruling R9; nunca push)**

Commits locais fazem parte do dispatch; o push é do controlador no fechamento da task. Nunca `git add -A` — a
workspace `.superpowers/` é ignorada, mas nada fora do escopo desta task entra.

```bash
git add src/types/project.ts src/types/finance.ts src/pages/ProjectsPage.tsx src/pages/ProjectsPage.test.tsx \
  src/pages/ProjectDetailPage.tsx src/pages/ProjectDetailPage.test.tsx \
  src/components/finance/ExpensePanel.tsx src/components/finance/ExpensePanel.test.tsx \
  src/pages/FinancePage.tsx src/pages/FinancePage.test.tsx \
  src/components/clients/ClientFinancePanel.tsx src/components/clients/ClientFinancePanel.test.tsx
git commit -m "feat: exibir quem cadastrou projetos e despesas"
```

**Fix round 1 (2026-12-01, `5c65dd9`) — o que a revisão da task achou e este espelho incorpora:**

- **I-1:** o `members?.length` do painel de despesas não tinha teste para o array vazio, que é o valor que o
  `TeamProvider` publica para conta sem equipe (`src/components/teams/TeamProvider.tsx:94`). Mutar a guarda
  para `members` deixava 21 casos verdes e imprimia `· por Autor anterior`. O caso `members={[]}` fecha o ramo;
  provado com o mutante (falha exatamente nesse caso).
- **M-1:** o pareamento da ficha usava `FIRST_MEMBER_ID` como criador — que é `members[0]` — então o atalho
  "primeiro membro" passaria falso. Os dois ids foram trocados; o mutante `members[0]?.user_id` morre com
  `expected 'Bernardo' to be 'irmao@ber.dev'`.
- **M-3:** o caso de repasse em `FinancePage.test.tsx` espera o próprio `role=button` de `Despesas` em vez de
  um valor em reais (a página só existe depois do snapshot).
- **M-4:** o comentário de `ClientFinancePanel.tsx` citava uma contagem de sítios de render válida na hora e
  obsoleta no commit seguinte (medida: 20 sítios hoje, 19 no `bb67e83`); a justificativa fica sem número.
- **Fix round 2 (re-review, `N-1`):** com dois membros, uma das duas linhas de autoria é sempre
  `members[0]`, então o atalho continuava vivo na linha `Última alteração por`. Um terceiro membro local
  (`THIRD_MEMBER`, `amigo@ber.dev`) permite o pareamento `owner_id: SECOND` / `updated_by: THIRD`, em que
  nenhuma linha cai na posição zero; provado com o mutante `members[0]?.user_id` em
  `ProjectDetailPage.tsx:352` (falha exatamente o caso novo, 1 failed / 27 passed — log
  `t14f2-mut-m0b.log`). A equipe real tem três pessoas, então o fixture é mais fiel, não mais artificial.
- Contagens medidas depois dos dois rounds: **95** casos nos 5 arquivos (ExpensePanel 22, ProjectDetailPage 28)
  e **13 arquivos / 210** no gate focado (`t14f2-gate-13.log`). As âncoras do `Files:` acima são as da
  pré-validação; onde o código assentou:
  `ProjectsPage.tsx:79,353,368-370`, `ProjectDetailPage.tsx:88,345-355`, `ExpensePanel.tsx:18-25,70,159`,
  `FinancePage.tsx:35,158`, `ClientFinancePanel.tsx:60,167`.

**Park da revisão (não é defeito desta task):** a JSX de silêncio+traço está na terceira cópia quase idêntica
(`LeadDetailPage.tsx:389-395`, `ClientDetailPage.tsx:309-315`, `ProjectDetailPage.tsx:345-355`). Um quarto
módulo com a mesma linha pede um `AuthorshipRows` (ou o `InfoRow` compartilhado) — decisão de Task 16, registrada
no ledger. A cópia do painel de despesa (`· por X`, sem rótulo "Cadastrado por") é outro ponto de copy a
decidir no fechamento do WP4.

---

### Task 15: Coluna `criado_por` no CSV de exportação de leads

Item 3 do *Amendment de escopo*. Só a exportação de leads (`src/pages/LeadsPage.tsx:101` — era `:97` antes do
change — é a única chamada de
`leadsToCsv` em produção — verificado por grep: `src/lib/csv.test.ts`, `src/lib/csv.ts:33`,
`src/pages/LeadsPage.tsx:20`). Os exports de Relatórios têm `CSV_*` próprios e ficam para o gate da Task 16
como checagem de regressão, não como mudança.

**Regra de conteúdo:** autor desconhecido (saiu da equipe ou dado anterior à equipe) exporta **vazio**, nunca
`UNKNOWN_AUTHOR_LABEL`. Um CSV é dado tabular que pode ser reimportado; "Autor anterior" ali viraria um nome
de pessoa inventado no arquivo.

**Files:**
- Modify: `src/lib/csv.ts:15-22` (`CSV_HEADERS`), `:33-51` (`leadsToCsv`)
- Modify: `src/pages/LeadsPage.tsx:97-101` (mapa de autores + chamada)
- Test: `src/lib/csv.test.ts:36-42` (ajuste do caso "mantém os 31 cabeçalhos") e 2 casos novos em `describe('leadsToCsv', …)`
- Test: `src/pages/LeadsPage.test.tsx` (stub de `URL.createObjectURL` + spy de `leadsToCsv` + 1 caso)

**Interfaces:**
- Consumes: `type TeamMember` (Task 1), `teamValueFixture`/`FIRST_MEMBER_ID`/`SECOND_MEMBER_ID` (Task 12),
  `Lead.owner_id` (já obrigatório no tipo).
- Produces: `CSV_HEADERS` com 32 entradas terminando em `'criado_por'` e
  `leadsToCsv(leads: Lead[], authorNames?: Record<string, string>): string`. A Task 16 só consome o gate.

- [x] **Step 1: Escrever os testes RED em `src/lib/csv.test.ts`**

Ajuste o caso existente (`:36-42`, o `it('mantém os 31 cabeçalhos e a quebra de linha LF', …)`) — é um refactor de asserção, então ele falha antes da mudança de código:

```ts
  it('mantém os 32 cabeçalhos e a quebra de linha LF', () => {
    const csv = leadsToCsv([makeLead()])
    expect(CSV_HEADERS).toHaveLength(32)
    expect(CSV_HEADERS.at(-1)).toBe('criado_por')
    expect(csv.split('\n')[0]).toBe(CSV_HEADERS.join(','))
    expect(csv).not.toContain('\r')
  })
```

Os casos de `maps_url` (`:44-57`, `parsed.data[1][30]`) **não mudam**: `criado_por` entra depois, então o
índice 30 continua sendo o Maps. Adicione ao mesmo `describe`:

```ts
  it('escreve o nome de quem cadastrou o lead', () => {
    const owner = '00000000-0000-0000-0000-000000000002'
    const csv = leadsToCsv([makeLead()], { [owner]: 'Bernardo' })
    const parsed = Papa.parse<string[]>(csv)

    expect(parsed.data[0][31]).toBe('criado_por')
    expect(parsed.data[1][31]).toBe('Bernardo')
  })

  it('deixa vazio o autor ausente do mapa de membros', () => {
    const csv = leadsToCsv([makeLead()], {})
    const parsed = Papa.parse<string[]>(csv)

    expect(parsed.data[1][31]).toBe('')
  })
```

`makeLead` (`:7-25`) já fixa `owner_id: '00000000-0000-0000-0000-000000000002'` — é a chave usada acima.

- [x] **Step 2: Escrever o teste RED da ligação na página**

`src/pages/LeadsPage.test.tsx` (reescrito na Task 12) mocka apenas `../services/leadService`. Acrescente o
spy do export, seguindo o padrão já usado em `src/components/reports/ReportComponents.test.tsx:18-46`:

```tsx
const csvLeadsToCsv = vi.hoisted(() => vi.fn())
vi.mock('../lib/csv', async (importOriginal) => {
  const actual = await importOriginal<typeof import('../lib/csv')>()
  return { ...actual, leadsToCsv: csvLeadsToCsv }
})
```

`CsvImportModal` (importado pela página) usa `parseLeadsCsv` do mesmo módulo — daí o spread do
`importOriginal` em vez de um mock fechado. Guarde os descritores originais de `URL` no topo do arquivo e
restaure no `afterEach`, ou o stub vaza para outros arquivos:

```tsx
const createUrlDescriptor = Object.getOwnPropertyDescriptor(URL, 'createObjectURL')
const revokeUrlDescriptor = Object.getOwnPropertyDescriptor(URL, 'revokeObjectURL')
let anchorClick: ReturnType<typeof vi.spyOn>

beforeEach(() => {
  csvLeadsToCsv.mockReset().mockReturnValue('nome,criado_por\nEstabelecimento de teste,Bernardo')
  Object.defineProperty(URL, 'createObjectURL', { configurable: true, value: vi.fn(() => 'blob:leads') })
  Object.defineProperty(URL, 'revokeObjectURL', { configurable: true, value: vi.fn() })
  anchorClick = vi.spyOn(HTMLAnchorElement.prototype, 'click').mockImplementation(() => {})
})

afterEach(() => {
  anchorClick.mockRestore()
  if (createUrlDescriptor) Object.defineProperty(URL, 'createObjectURL', createUrlDescriptor)
  else Reflect.deleteProperty(URL, 'createObjectURL')
  if (revokeUrlDescriptor) Object.defineProperty(URL, 'revokeObjectURL', revokeUrlDescriptor)
  else Reflect.deleteProperty(URL, 'revokeObjectURL')
})
```

O `mockReturnValue` fica no `beforeEach` porque o `vi.resetAllMocks()` do arquivo **limpa o valor retornado**
aplicado antes dele (sonda do revisor: instalado antes do reset → `expected undefined to be 'valor'`). Definir
dentro do teste também funciona. A asserção principal é nos argumentos, mas o caso do fix round também depende
do valor retornado — ver os pins de download abaixo.
Caso novo (o `lead` do fixture usa `owner_id: FIRST_MEMBER_ID`):

```tsx
  it('exporta o CSV com o mapa de autores da equipe', async () => {
    renderPage()
    await screen.findByRole('table')

    fireEvent.click(screen.getByRole('button', { name: 'Exportar CSV' }))

    await waitFor(() => expect(csvLeadsToCsv).toHaveBeenCalledWith([lead], {
      [FIRST_MEMBER_ID]: 'Bernardo', [SECOND_MEMBER_ID]: 'irmao@ber.dev',
    }))
    await waitFor(() => expect(URL.createObjectURL).toHaveBeenCalledWith(expect.any(Blob)))
    const [blobArg] = vi.mocked(URL.createObjectURL).mock.calls[0]
    expect(blobArg).toBeInstanceOf(Blob)
    expect(await (blobArg as Blob).text()).toContain('criado_por')
    expect(anchorClick).toHaveBeenCalledTimes(1)
    expect(URL.revokeObjectURL).toHaveBeenCalledWith('blob:leads')
  })
```

Importe `SECOND_MEMBER_ID` junto de `FIRST_MEMBER_ID` na linha do `teamFixtures` e acrescente
`vi.hoisted`/`waitFor` ao import de `@testing-library/react` + `vitest` se ainda não estiverem lá.

- [x] **Step 3: Rodar para confirmar o RED**

Run: `npm test src/lib/csv.test.ts src/pages/LeadsPage.test.tsx`
Expected: **FAIL** em 4 casos — os dois de contagem/conteúdo por `received: 31` e `parsed.data[1][31]` ser
`undefined`; o da página porque `leadsToCsv` ainda é chamado com **um** argumento
(`toHaveBeenCalledWith([lead], {...}) → Expected 2, Received 1`).

- [x] **Step 4: Implementar a coluna em `src/lib/csv.ts`**

```ts
export const CSV_HEADERS = [
  'nome', 'responsavel', 'nicho', 'telefone', 'whatsapp', 'email', 'cnpj',
  'instagram', 'facebook', 'site', 'cardapio_url', 'catalogo_url',
  'pais', 'estado', 'cidade', 'bairro', 'endereco', 'cep',
  'status', 'servico', 'valor_estimado', 'observacoes', 'origem',
  'tem_site', 'tem_instagram', 'tem_facebook', 'tem_cardapio',
  'tem_catalogo', 'tem_landing', 'tem_whatsapp_comercial', 'maps_url', 'criado_por',
] as const
```

```ts
export function leadsToCsv(leads: Lead[], authorNames: Record<string, string> = {}): string {
  const rows = leads.map((l) => [
    // …células existentes inalteradas…
    l.maps_url ?? '',
    authorNames[l.owner_id] ?? '',
  ])
```

O `unparse` (`:44-46`) não muda — `fields: [...CSV_HEADERS]` já acompanha a lista, e `protectCsvCell` cobre o
nome (um `full_name` começando com `=` sai neutro no arquivo).

- [x] **Step 5: Ligar o mapa de autores na página**

`src/pages/LeadsPage.tsx`, dentro do handler de exportação. O `members` já vem do contexto desde a Task 12;
`full_name ?? email ?? ''` é o mesmo desempate de `teamMemberName`, mas devolve `''` em vez de rótulo:

```tsx
      const authorNames = Object.fromEntries(
        members.map((member) => [member.user_id, member.full_name ?? member.email ?? '']),
      )
      const blob = new Blob([leadsToCsv(exported, authorNames)], { type: 'text/csv;charset=utf-8' })
```

- [x] **Step 6: Rodar o GREEN focado**

Run: `npm test src/lib/csv.test.ts src/pages/LeadsPage.test.tsx`
Expected: **PASS**. O caso `'roundtrip export → import preserva dados essenciais'` (`src/lib/csv.test.ts:321-331`)
continua verde sem edição: `parseLeadsCsv` usa `header: true` com `transformHeader` e só lê chaves
conhecidas, e o erro `TooManyFields` (caso em `src/lib/csv.test.ts:224-231`, regra em `src/lib/csv.ts:229-231`) dispara apenas quando a **linha** tem mais campos que o
**cabeçalho** — como os dois crescem juntos, um export com `criado_por` volta a importar normalmente.

- [x] **Step 7: Gate focado da task**

Run: `npx vitest run src/lib/csv.test.ts src/pages/LeadsPage.test.tsx`
Expected: **PASS** nos dois arquivos. A suíte inteira, o build e `npx oxlint src supabase/tests` são gate do
**controlador** na Task 16 — `npm test && npm run build && npm run lint` não é o gate desta repo (`&&` esconde
qual dos três falhou, `npm run lint` é `oxlint` sem argumentos e a contagem fica incomparável com o baseline,
e duas suítes Vitest concorrentes deadlockam aqui: R8 do ledger). Verifique `git grep -n "CSV_HEADERS" src/` antes de rodar: se algum outro
módulo indexar `CSV_HEADERS` por posição (não é o caso hoje — os consumidores usam `at(-1)` e spread), a
coluna nova exigiria ajuste no mesmo commit.

- [x] **Step 8: Commitar (exige autorização explícita do usuário; nunca push)**

```bash
git add src/lib/csv.ts src/lib/csv.test.ts src/pages/LeadsPage.tsx src/pages/LeadsPage.test.tsx
git commit -m "feat: registrar quem cadastrou cada lead no CSV de exportação"
```

**Fix round 1 (2026-12-01, revisão `task-15-review.md`) — o que a task tem além do texto acima.**
- `src/lib/csv.test.ts`: caso `escreve o autor de cada linha, não o primeiro do mapa` — duas linhas e mapa com a
  segunda chave declarada primeiro, mais `expect(parsed.data[1]).toHaveLength(32)`. Sem ele, o atalho
  `Object.values(authorNames)[0]` passava verde nos 88 casos do arquivo (sonda `c15-mut-M11.log`; 89 depois deste).
- `src/pages/LeadsPage.test.tsx`: pins do caminho de download — o `Blob` recebido por `createObjectURL`, o
  `type` dele (`text/csv;charset=utf-8`), o texto do Blob, o `download` da âncora (`leads.csv`), o `click` e o
  `revokeObjectURL`. Antes, apagar os dois stubs de `URL` deixava o arquivo verde (`c15-mut-P2.log`); com os
  pins, cada atalho tem sonda vermelha: sem stubs **1 falho** (`c15-mut-P2-r2.log`), `new Blob(...)` sem charset
  com `download = 'leads.txt'` **1 falho** no pin de `type` (`c15-mut-P3-dl.log`) e só o nome trocado **1 falho**
  no pin de `download` (`c15-mut-P4-dlname.log`), e a inversão
  dos dois `beforeEach` — que o revisor mediu verde — **1 falho** (`c15-mut-P1-invert-r2.log`).
- `src/components/leads/CsvImportModal.tsx`: a lista de colunas aceitas nomeia `criado_por` como aceita e
  ignorada — honesto, porque o import atribui a autoria a quem importa (`0002:10` default + policy de insert).
- Gate da task: **2 arquivos / 94** casos → **2 arquivos / 95**.

---

### Task 16: Bateria SQL completa, smoke multiusuário, documentação e gate final

Última task do WP4. Fecha três coisas que as Tasks 3-6 e 12-15 deixam em aberto: a bateria SQL rodando
**inteira** num ambiente real, a validação RLS com **duas contas de verdade** (o README persegue essa
pendência desde a Etapa 2) e a documentação do novo modelo de isolamento. Sem Docker em nenhum passo.

**Pré-validação medida em 2026-12-01 (HEAD `21e8edc`) — correções que esta task carrega.**
- Conferem como escritos: `0011` com 38 `^security definer` + 38 pinos na linha seguinte (44 no grep solto,
  17 invoker, 55 pins), as 5 posições de `owner_id = auth.uid()`/`with check (auth.uid()` todas em comentário,
  harness com 27 `^savepoint t` / 27 `^rollback to savepoint t`, zero igualdades `owner_id = <alias>.user_id`,
  `0009:1486`, `0008:135` e `0008:136`, e os 13 pares `.team_id =` citados (`3590/3591/3598`, `3646/3668/3691-3693`,
  `3870/3882/3894/3905`, `4518`).
- **Não há `psql`, `pg_dump` nem CLI `supabase` nesta máquina, e o plano Free não tem backup automático.** Step 1
  e Step 2 são executados pelo **SQL Editor** do projeto `nuzjlizqdldhygsliwwc`; onde o plano escreveu `psql`,
  leia o banner do editor como equivalente — e como o editor **não** para no primeiro erro, a saída tem de ser
  varrida inteira antes de qualquer "27 casos verdes". O relatório diz qual caminho foi usado.
- O parágrafo de rotas do README **já está certo** (`:145-150` traz `/equipe`, `/login`, `/criar-conta`,
  `/convite/:token`, `/status` e a âncora de `src/routes/AppRoutes.tsx`): o Step 7 é conferir, não substituir.
  A ressalva `0009–0011 sem aplicação/validação autenticada registrada` existe hoje e só é reescrita para o que
  ainda estiver sem validação depois do Step 2. Os seis acréscimos da árvore (`teams/`, três páginas,
  `useTeamContext`, `teamService`, `teams.ts`+`duplicate-checks.ts`, três tipos) são necessários — nenhum deles
  aparece no README atual. A linha nova do roadmap entra entre `:225` (`3 · Plano 3`) e `:226`
  (`3 · Finalização`).
- O Step 9 do plano (`npm test && npm run build && npm run lint`) é o defeito sistêmico deste plano: `&&`
  esconde qual comando falhou e `npm run lint` é `oxlint` sem argumentos (incomparável com o baseline). Executar
  um por vez, cada um com log + `echo "exit=$?"`; baseline em `21e8edc` = **88 arquivos / 1451 casos exit 0**,
  build exit 0, `npx oxlint src supabase/tests` **28 avisos / 0 erros**. Nunca em paralelo com outra suíte
  Vitest (R8).
- A alegação "os únicos joins a `auth.users`/`profiles` são os 5 de nome de membro (`0011:285`, `286`, `346`,
  `355`, `5312`)" está errada: medidos, são **12** leituras (`:285`, `:286`, `:307`, `:346`, `:355`, `:447`,
  `:642`, `:5311` em joins + `:455`, `:505`, `:641`, `:5310` em `from auth.users`), e `5312` é hoje `:5316` — um
  self-join de `public.team_members` dentro do `exists` de `team_author_label`, não um join a `auth.users`.
- Esta task também decide o park herdado: extrair `AuthorshipRows` (3 cópias em `LeadDetailPage.tsx:389-395`,
  `ClientDetailPage.tsx:309-315`, `ProjectDetailPage.tsx:345-355`), a cópia `· por <nome>` do `ExpensePanel`, e
  as filas #350/#353/#355 do ledger, e o M-5 da task 15 (conta sem equipe: sem a coluna "Cadastrado por" e sem o
  filtro de autor na tela, enquanto o CSV mantém `criado_por` vazio — aceito sem mudança de código, registrar no
  README). Stop obrigatório antes dos Steps 1, 2 e 4: banco de produção e as contas
  reais do usuário; sem eles, `DONE_WITH_CONCERNS` com as pendências declaradas — nunca "aplicado" por inferência.

**Files:**
- Executar: `supabase/migrations/0011_etapa3_teams.sql` e `supabase/tests/etapa3_teams.sql` (casos 1-23
  + 4b + 6b + 6c + 6d — 27 blocos de savepoint, escritos nas Tasks 3-6)
- Modify: `README.md` — `### Segurança` (`:97-105`, o bullet a substituir é `:101-102`),
  `## Estrutura do projeto` (`:106-143`, árvore cercada em `:108-143` e parágrafo de rotas em `:145-150`),
  `## Roadmap por etapas` (`:215-226`, tabela em `:217-226`) e uma seção nova `## Equipe e colaboração`
  inserida antes de `## Estrutura do projeto`
- Modificar nada em `src/` aqui. Se o smoke revelar defeito, ele volta como *fix round* da task dona do
  arquivo (12, 13, 14 ou 15), com teste RED próprio — não se corrige na Task 16.

**Interfaces:**
- Consumes: tudo das Tasks 1-15.
- Produces: nenhuma API nova; produz o relatório final do WP4 e o commit de fechamento.

> **Atualização da Task 16 (Opção C).** O WP4 fechou no banco aplicado, e o smoke do Step 4 item 2 revelou o
> buraco do modelo: convidar quem **já participou** de outra equipe é recusado por
> `create_team_invite` (`0011:357-364`) com "Esta conta já pertence a outra equipe.", e a 0011 não expõe
> nenhuma saída — o comentário `0011:1031-1033` diz explicitamente que remover membro não está implementado
> e deixa o ciclo de vida do membro para o pacote de Segurança.
> A correção é uma RPC nova, `public.leave_team()`, na migration **`0012_etapa3_leave_team.sql`**, com
> `leaveTeam()` em `src/services/teamService.ts` e o botão **Sair da equipe** (diálogo de confirmação) em
> `src/pages/TeamPage.tsx`. Escopo: autoescopo deliberado (a RPC não recebe usuário nem equipe, então não
> existe caminho por aqui para remover outra pessoa), `DELETE` físico da própria linha de `team_members`,
> revogação de **todo convite `pending` da equipe em que a pessoa é autora (`invited_by`) ou destinatária do
> e-mail** — o ramo de autoria existe porque `accept_team_invite` (`0011:477-529`) nunca revalida se
> `invited_by` ainda é membro, e a saída do último deixaria um convite vivo dentro da equipe vazia, e **nada**
> de apagar equipe ou registros — quem sai perde a leitura dos cadastros, inclusive dos que criou, que
> continuam com quem ficou. Consequências aceitas e
> registradas: fundador que sai deixa `teams.founder_user_id` apontando para ex-membro (a FK é `on delete
> restrict`, `0011:46`, e a 0012 apaga só `team_members`); `leads.owner_id` do que sai fica órfão de perfil e
> `team_author_label` devolve NULL — a sentinela `(desconhecido)` de `src/lib/duplicate-checks.ts:17` só
> aparece na mensagem de duplicidade e é traduzida para `'Autor anterior'` (`src/lib/teams.ts:9`) na lista,
> na ficha e no rascunho do aviso; no CSV de exportação a célula fica vazia (`src/lib/csv.ts:44`);
> uma equipe da qual o último membro sai
> continua existindo vazia. A equipe vazia volta a existir por `create_own_team` (`0011:199`) ou aceitando um
> convite (`0011:477`) — não há RPC de "reentrar". Efeito colateral documental: settings/backup/auditoria
> sobem para `0013`/`0014`/`0015` nos planos e specs posteriores, como a task que reservou o `0011` já tinha
> feito. A 0012 **foi aplicada** em 2026-12-02 — snapshot lógico `backup_0012` (2 tabelas / 4 membros /
> 3 convites) tirado antes, migration e harness em execuções separadas — e o harness
> `supabase/tests/etapa3_leave_team.sql` rodou **verde**: os dez `savepoint` sem raise e o inventário
> read-only de antes e depois idêntico, o que prova que nenhuma linha da bateria ficou no banco. A checagem
> literal do Step 2 sobre `auth.users` também foi medida: o probe `t16-m-auth-users-leak.sql` devolveu só as
> duas linhas de baseline (`auth.users` = 4 contas, 4 com `confirmed_at`) e **nenhuma** linha de
> `fixture_uuid` nem de `fixture_email_suffix` (sufixe `@test.ber`). O que continua aberto nesta task é o **Step 4**
> — o smoke autenticado com duas contas reais e três e-mails, que é do usuário e não cabe nesta sessão. Os
> Steps 1, 2, 2b, 3 e 5 a 10 têm evidência registrada no ledger (snapshot `backup_wp4`/`backup_0012`, as duas
> migrations aplicadas, os dois harnesses verdes, a porta estática de `t16-l-step3-static.log`, os quatro
> blocos do README, o gate de `t16-s9-*` e os commits publicados). Evidência em
> `.superpowers/sdd/2026-11-30-etapa3-equipe-colaboracao/`: `t16-c-leave-team-map.md`,
> `t16-d-leave-team-brief.md`, `t16-d-leave-team-report.md`, `t16-g-jsonb-null-semantics.sql`,
> `t16-h-encoding-probe.sql`, `t16-i-mojibake-audit.sql`, `t16-j-live-inventory.sql`,
> `t16-k-harness-green-log.md`, `t16-l-step3-static.log`, `t16-m-auth-users-leak.sql` e os logs
> `t16-d-gate-final.log`, `t16-d-full-suite-final.log`, `t16-d-mutation-dbsentinel.log`,
> `t16-d-docs-churn.txt`.
>
> **Adendo do snapshot (2026-12-02):** o `backup_wp4` foi descartado com `drop schema backup_wp4 cascade;`
> por autorização explícita do usuário, e o `backup_0012` continua intocado (2 tabelas) porque a autorização
> nomina só o `backup_wp4`. O gate antes do drop mediu no catálogo, em sessão separada: `schema_present=1`,
> `table_count=18`, `non_table_objects=0`, e os 34 dependentes do schema são todos `deptype 'i'` — 16 tabelas
> TOAST em `pg_toast` e 18 rowtypes em `pg_type` — com `non_internal_dependents = 0` e
> `live_ns_dependents = 0`, ou seja, o `cascade` não alcança objeto vivo nenhum. Depois do drop:
> `backup_wp4_schemas=0`, `backup_wp4_tables=0`, `backup_0012_tables=2`, `team_members=4`, `team_invites=3`,
> `teams=Carboni Digital`, `leave_team_rpc=1`, banco 18 → 17 MB. Evidência em `t16-n*-*.sql`
> (`t16-n-backup-wp4-precheck`, `t16-n2-precheck-gate`, `t16-n3-deptype-breakdown`, `t16-n4-drop-backup-wp4`,
> `t16-n5-deptype-catalog`, `t16-n6-post-drop-proof`). Lição registrada no ledger: o `t16-n2` subcontou os
> dependentes (`16` em vez de `34`) por um `coalesce` que descartava linhas de namespace nulo antes do filtro
> `<> 'backup_wp4'` — o `deptype` do `t16-n3`/`t16-n5` é a medição que sustenta o gate, não o total do `t16-n2`.

- [x] **Step 1: Backup antes de tocar o ambiente remoto**

Peça autorização explícita do usuário e faça o snapshot **antes** de qualquer SQL. Ponto de restauração não
existe aqui: no plano Free o Supabase não guarda backups (diário é Pro, PITR é add-on pago), e contratar isso
viola a regra de não usar serviço pago. O substituto é lógico e roda dentro do banco, no SQL Editor — os
blocos literais estão no `t16-runbook.md`, seção **"Step 1 — snapshot dentro do banco"**: (1) inventário das
tabelas de `public` com `pg_total_relation_size` e `pg_database_size`, para conferir folga nos 500 MB do Free
e se existe tabela fora das migrations; (2) `create schema backup_wp4;` + um `do $$ ... $$` que copia cada
tabela com `create table if not exists backup_wp4.<t> as table public.<t>`, enumerada pelo catálogo e não por
lista escrita à mão; (3) prova em `information_schema.tables where table_schema = 'backup_wp4'`. O que isso
**não** é: ponto de restauração, proteção contra perda do projeto, ou botão de volta — `as table` não copia
`default`/constraints/índices e reverter seria SQL escrito na hora a partir das cópias. Sem snapshot rodado e
conferido, não aplique nada. Se um dia houver `pg_dump` na máquina, ele passa a ser o caminho e o texto muda.

- [x] **Step 2: Aplicar a migration e rodar a bateria completa**

Com autorização, aplique `supabase/migrations/0011_etapa3_teams.sql` na ordem das seções (SQL Editor do
projeto `nuzjlizqdldhygsliwwc`, ou `psql "$SUPABASE_DB_URL" -f supabase/migrations/0011_etapa3_teams.sql`),
depois rode o harness inteiro:

```bash
psql "$SUPABASE_DB_URL" -v ON_ERROR_STOP=1 -f supabase/tests/etapa3_teams.sql > .superpowers/sdd/2026-11-30-etapa3-equipe-colaboracao/t16-harness.log 2>&1; echo "harness exit=$?"
grep -ac "^savepoint t" supabase/tests/etapa3_teams.sql; grep -ac "^rollback to savepoint t" supabase/tests/etapa3_teams.sql
grep -a "ERROR\|ROLLBACK" .superpowers/sdd/2026-11-30-etapa3-equipe-colaboracao/t16-harness.log
```

Não pipe o `psql` para `tail`: `echo "exit=$?"` logo depois de um pipe imprime o código do `tail`
(sempre 0), nunca o do `psql`, e as últimas 40 linhas escondem o primeiro `ERROR:` — que é justamente
o veredito. Redirecione para log, imprima o exit do `psql` e leia o log com `grep -a`.

Expected: `harness exit=0`, nenhuma linha com `ERROR:` e o log terminando com `ROLLBACK`. Os dois
`grep -c` têm de dar o **mesmo número** (um `savepoint tN` e um `rollback to savepoint tN` por caso).
O harness **não** emite `raise notice` por caso (diferente de `supabase/tests/etapa3_clients.sql`): não
trate a ausência de mensagens de sucesso como falha. O sinal positivo é o `ON_ERROR_STOP=1` — ele faz o
psql parar no primeiro erro, então `exit=0` prova que os 27 blocos (`t1`…`t23`, `t4b`, `t6b`, `t6c`,
`t6d`) executaram sem que nenhum `raise exception 'Caso N falhou'` disparasse. Se `exit` for diferente
de zero, o log diz onde: a Regra de leitura do cabeçalho do harness **não** afirma o que um cliente faz
depois do primeiro `raise` não tratado (ele pode parar ali ou seguir até o `rollback to savepoint` do
caso, e os casos físicos seguintes podem nunca executar) — **esta sessão é onde esse comportamento fica
estabelecido e tem de ser registrado no relatório da Task 16**, porque é ele que limita a leitura de
"t13 verde" e de qualquer outro caso depois do primeiro RED. O arquivo termina em `rollback;`, portanto **nenhuma
linha do harness pode persistir**: confira no dashboard que `auth.users` não ganhou `membro1@test.ber`.
Se `psql` não estiver disponível, cole o arquivo no SQL Editor e confirme que o último statement
executou sem banner de erro; registre no relatório qual dos dois caminhos foi usado (não afirme "psql"
se foi o editor).

**Medido em 2026-12-02, pelo SQL Editor** (não por `psql`, que não existe nesta máquina): os 27 blocos de
`etapa3_teams.sql` rodaram verdes em 1 337 linhas com zero `ERROR`, e os 10 de `etapa3_leave_team.sql`
rodaram verdes com o `set_config` final como último conjunto. A checagem de `auth.users` foi feita por
select (`t16-m-auth-users-leak.sql`): zero linha de fixture e zero sufixo `@test.ber`, com 4 contas reais e
4 `confirmed_at` como baseline. Ver `t16-k-harness-green-log.md`.

- [x] **Step 2b — Migration e harness em sessões separadas.** Cada arquivo é uma execução (uma sessão)
  própria: o `0011_etapa3_teams.sql` abre `begin;` e o `commit;` correspondente só aparece no fim da
  Seção 8, e o harness termina em `rollback;` — na mesma sessão o `rollback;` do teste descartaria a
  migration inteira. Confira a ordem no cabeçalho do próprio `0011`. **Cumprido para as duas migrations**:
  `0011` + `etapa3_teams.sql` e `0012` + `etapa3_leave_team.sql` entraram em execuções separadas, e o
  não-vazamento foi conferido depois de cada bateria.

- [x] **Step 3: Verificações estáticas do schema aplicado**

```bash
grep -ac "^security definer" supabase/migrations/0011_etapa3_teams.sql
grep -aA1 "^security definer" supabase/migrations/0011_etapa3_teams.sql | grep -ac "set search_path = ''"
grep -ac "^security invoker" supabase/migrations/0011_etapa3_teams.sql
grep -ac "set search_path = ''" supabase/migrations/0011_etapa3_teams.sql
grep -n "owner_id = auth.uid()" supabase/migrations/0011_etapa3_teams.sql | grep -v "^[0-9]*:--"
grep -n "using (auth.uid()\|with check (auth.uid()" supabase/migrations/0011_etapa3_teams.sql | grep -v "^[0-9]*:--"
grep -n "placeholder\|TBD" supabase/migrations/0011_etapa3_teams.sql
```

Expected: **cada `security definer` tem o pin na linha seguinte** — por isso as duas primeiras contagens
têm de ser iguais, e no estado medido deste plano são **38** e **38**. A terceira conta os pinos de
`security invoker` (**17**) e a quarta é o total de pins do arquivo (**55 = 38 + 17**). Registre as quatro
no relatório. **As duas buscas da fórmula de dono devolvem zero linha**, e a última busca não retorna nada.

Não escrevi esse gate como `grep -c "security definer"` contra `grep -c "set search_path = ''"` porque as
duas contagens **não** conferem e não há nada errado com a migration: `grep -c "security definer"` dá
**44** (as 38 declarações + **6** menções dentro de comentário de documentação) e o `search_path` dá
**55** (38 definer + 17 invoker). Comparei o conjunto errado com a contagem errada. A forma acima compara
o que precisa ser comparado — a declaração e a linha imediatamente depois dela — e deixa os comentários e
os pinos invoker fora do par. Se o número mudar, a divergência é uma linha por vez: confira com
`grep -an "^security definer" | head` antes de concluir que falta um pin.

O sufixo `grep -v "^[0-9]*:--"` não é cosmético: o `0011` **cita** a fórmula antiga em comentários de
documentação, e sem excluir linhas de comentário o gate é insatisfaçável por construção. No estado deste
plano após o fix round 2 da Task 4 as ocorrências reais são **3** de `owner_id = auth.uid()`, todas em
comentário — cabeçalho do arquivo (`0011:9`), escopo das tabelas que ficam fora do swap (`0011:967`) e o
mapa de continuação contratual do fim do arquivo (`0011:1222`) — mais **2** de
`with check (auth.uid() = owner_id)`, também em comentário — o preâmbulo de `is_team_member_of`
(`0011:143`) e a decisão da Seção 7.2 (`0011:1006`). Recalcule essas linhas na hora de executar (cada
edição do arquivo desloca âncoras) e anote no relatório o que sobreviveu à exclusão dos comentários:
se sobreviver alguma linha, é policy de verdade e o swap está incompleto.

**Medido em 2026-12-02 (`t16-l-step3-static.log`)**, na 0011: **38 / 38 / 17 / 55**, zero linha real das duas
buscas da fórmula de dono e zero `placeholder|TBD`. Na 0012, o mesmo gate dá **1** `^security definer` com o
pino na linha seguinte (declaração na 68, pino na 69; a segunda ocorrência de `set search_path = ''`, linha
101, é comentário) e zero grant a `public`/`anon`. A armadilha do grep sem `^` se confirmou na 0012: sem
âncora a contagem dá 2 contra 1 pino, por causa da menção de documentação.

- [ ] **Step 4: Smoke autenticado com duas contas reais (sem Docker)**

`npm run dev`, `http://localhost:5173`. As contas são as que o usuário autorizar — nunca inventar e-mail ou
telefone. Percorra e anote resultado de cada item (passou / falhou / não testável):

1. Conta A entra, vai em `/equipe`. Se ainda não tem equipe, o `TeamNotice` aparece no topo do app e a
   página oferece **Criar equipe**. Depois de criar, a lista de leads continua mostrando os mesmos registros
   de antes (a migration moveu os dados para a equipe, não os duplicou).
2. Convide o e-mail real do segundo membro. A tela mostra o link `/convite/<token>` e o rascunho de e-mail —
   copie o link; **nenhum** e-mail é disparado pelo sistema.
3. Em janela anônima, abra o link sem estar logado: deve levar a `/login?next=/convite/<token>`. Se a conta
   não existe, o aceite empurra para `/criar-conta?email=…&invite=…`; depois de criar/entrar, a pessoa volta
   sozinha para o convite.
4. Aceite o convite. A conta B passa a ter papel `admin` e vê o nome da equipe em `/equipe`.
5. Conta B abre `/leads`: os leads da equipe aparecem com **Cadastrado por** = A; o filtro "Cadastrado por"
   lista os dois nomes.
6. B edita um lead; A recarrega a ficha e vê **Última alteração por** = B.
7. B tenta cadastrar um lead com telefone (ou e-mail, ou Instagram) já usado por A: o formulário bloqueia e
   mostra quem cadastrou. Nenhum registro novo aparece em `/leads`.
8. B cadastra um cliente a partir de um lead seu; A vê o cliente, a ficha dele com "Cadastrado por" = B e o
   financeiro do cliente normal (as FKs re-keyed por `team_id` permitem a derivação).
9. B abre `/projetos` → visão **Lista**: a coluna "Cadastrado por" aparece. `/financeiro` → **Despesas**:
   cada despesa mostra "· por <nome>".
10. B exporta o CSV de leads: a última coluna é `criado_por`, com nome de pessoa ou vazia. Reimporte o mesmo
    arquivo em uma conta sem equipe (ou em ambiente de teste) e confirme que o import não quebra por causa
    da coluna nova.
11. Um terceiro e-mail **fora** da equipe, logado, não enxerga nada da equipe A (lista vazia + convite
    expirado/usado recusado). Convidos usados: o mesmo token na segunda tentativa é recusado.
12. `/configuracoes` mostra o card-resumo de equipe com link para `/equipe`.

Se um item não puder ser executado (falta de segunda conta real, e-mail de teste, limite do plano gratuito),
escreva **pendente** com o motivo no relatório. Não declare o smoke como passado por inferência — é
exatamente a lacuna que o README carrega desde a Etapa 2.

- [x] **Step 5: Escrever a seção nova do README**

Insira antes do heading `## Estrutura do projeto` (`README.md:94`):

```markdown
## Equipe e colaboração

O CRM é compartilhado por uma equipe. A partir da migration `0011_etapa3_teams.sql` o isolamento deixou de
ser por usuário e passou a ser por equipe:

- Toda tabela de negócio tem `team_id` (a equipe dona do registro) e `owner_id` (quem cadastrou). Edições
  registram `updated_by` por trigger.
- As policies conferem associação por `public.is_team_member(team_id)` e `public.current_user_team_id()`
  (funções `security definer`), nunca por `owner_id = auth.uid()`.
- Leads, clientes, contratos, projetos, recebimentos e despesas são vistos por todos os membros.
  `profiles` e `user_settings` continuam pessoais: cada conta lê e edita só o próprio perfil e as próprias
  preferências.
- Na interface, quem cadastrou aparece como **Cadastrado por** e a última edição como **Última alteração
  por**. **Responsável** continua sendo o contato no estabelecimento (`responsible_name`).
- Convite: em `/equipe`, informe o e-mail da pessoa. O link `/convite/<token>` tem uso único e expira em
  7 dias (`TEAM_INVITE_TTL_DAYS`). A mensagem é montada como rascunho para envio manual — nada é disparado
  automaticamente e nenhum serviço de e-mail pago é usado.
- Se a conta convidada ainda não existe, o aceite leva a `/criar-conta?email=…&invite=…` e, depois de
  criar ou entrar, volta ao convite via `?next=`.
- `/criar-conta` é pública e usa a chave anônima com a confirmação de e-mail do Supabase ativa. Uma conta
  criada sem convite existe, mas não enxerga nenhum dado de equipe (fica sem `team_id`). Contas criadas
  contam no limite mensal de usuários do plano gratuito.
- Nesta versão todos os membros têm papel `admin`. Não existe papel somente-leitura.
- Duplicidade é bloqueada por equipe: telefone, e-mail ou Instagram já usados por outro membro são recusados
  no cadastro, e o formulário diz quem já cadastrou. O CSV de importação mantém o bloqueio sem duplicar.
- Autor desconhecido (registro anterior à equipe ou pessoa que saiu) aparece como **Autor anterior**; no CSV
  de exportação a célula fica vazia.
- Numa conta **sem equipe ativa** a lista de leads não mostra a coluna **Cadastrado por** nem o filtro por
  autor, enquanto o CSV continua exportando `criado_por` (vazio). É comportamento aceito desta versão: a
  coluna depende do roster da equipe para traduzir o autor em nome.
- Os dados existentes foram movidos para a equipe do titular da conta. `updated_by` fica nulo nos registros
  anteriores à equipe — ausência de edição registrada, não ausência de autor.
```

- [x] **Step 6: Atualizar `### Segurança`**

Substitua o segundo bullet (`README.md:89-90`) — ele ainda descreve o modelo antigo e afirma que a
validação com dois usuários está pendente:

```markdown
- RLS ativo nas tabelas privadas. Desde `0011_etapa3_teams.sql` o isolamento é por equipe: as policies usam
  `public.is_team_member(team_id)` (função `security definer`), e `owner_id` é apenas o autor da linha.
  `profiles` e `user_settings` mantêm escopo pessoal. A verificação com contas reais está descrita em
  **Equipe e colaboração** e no registro de smoke do WP4.
```

- [x] **Step 7: Atualizar `## Estrutura do projeto`**

Quatro ajustes na árvore (`README.md:96-130` — o bloco cercado fecha no fence de 130; a 131 é linha em
branco e 132 já é o parágrafo de rotas): em `components/` acrescente a linha
`    teams/          TeamProvider, teamContext, TeamNotice`; em `pages/` inclua `TeamPage, TeamInvitationPage,
SignupPage` na lista; em `hooks/` acrescente `useTeamContext`; em `services/` acrescente `teamService` e em
`lib/` acrescente `teams.ts, duplicate-checks.ts`. Em `types/` inclua `Team, TeamMember, TeamInvite`. E nas
duas linhas de `supabase/`:

```
supabase/
  migrations/   0001–0011 (profiles, leads, follow-ups, clientes, projetos, financeiro, relatórios e equipe)
  tests/        etapa3_clients.sql, etapa3_projects.sql, etapa3_task_concurrency.sql,
                etapa3_finance.sql, etapa3_reports.sql e etapa3_teams.sql
```

No parágrafo de rotas (`:132-136`), acrescente `/equipe` na lista protegida e as duas públicas novas:

```markdown
Rotas protegidas: `/` (dashboard) · `/leads` · `/leads/novo` · `/leads/:id` ·
`/leads/:id/editar` · `/oportunidades` · `/pipeline` · `/followups` · `/equipe` · `/configuracoes` ·
`/clientes` · `/clientes/novo` · `/clientes/:id` · `/projetos` · `/projetos/novo` ·
`/projetos/:id` · `/financeiro` · `/relatorios`. `/login`, `/status`, `/convite/<token>` e
`/criar-conta` são públicas; rotas desconhecidas exibem a página 404.
```

- [x] **Step 8: Atualizar `## Roadmap por etapas`**

Acrescente uma linha à tabela (`README.md:203-212` — cabeçalho em 203, separador 204, linhas 205-212; o
arquivo tem 212 linhas, a nova entra depois de `3 · Plano 3` que hoje é 211):

```markdown
| 3 · WP4 Equipe | Equipe compartilhada, convites por e-mail, autoria ("Cadastrado por") e bloqueio de duplicidade | implementado; SQL `0011` aplicado e smoke multiusuário registrado |
```

Não escreva "concluída" enquanto o Step 4 tiver qualquer item pendente — a coluna de status do README é a
fonte que o usuário lê para decidir a publicação. A linha escrita no README ficou mais detalhada que este
exemplo e foi reescrita em 2026-12-02: `0011` **e** `0012` aplicadas, os dois harnesses verdes no banco, e o
smoke multiusuário de duas sessões logadas continua declarado como pendente.

- [x] **Step 9: Gate final do WP4**

Run: `npm test && npm run build && npm run lint`
Expected: **PASS** nos três, com a suíte inteira verde (nenhum teste de página órfão do `TeamContext.Provider`
— os wraps das Tasks 12-14 cobrem LeadsPage, LeadDetailPage, ClientsPage, ClientDetailPage, ProjectsPage,
ProjectDetailPage, FinancePage e ClientFinancePanel; `ExpensePanel` fica de fora por receber `members` como
prop opcional). Rode também `git grep -n "useTeamContext()" src/` e confira que cada consumidor tem teste
com provider.

**Medido, um comando por vez** (o `&&` do exemplo é o defeito sistêmico registrado na pré-validação desta
task — ele esconde qual comando falhou): `t16-s9-suite-6cedba4.log` 89 arquivos / 1 485 casos exit 0;
`t16-s9-build-6cedba4.log` `✓ built in 5.58s` exit 0; `t16-s9-lint-6cedba4.log` 28 avisos / 0 erros exit 0;
`t16-s9-teamctx-6cedba4.log` 18 linhas, nenhum consumidor sem provider. Depois da Opção C o gate foi
repetido: `t16-d-full-suite-final.log` **89 arquivos / 1 495 casos**, `t16-d-gate-final.log` 2 arquivos /
37 casos focados.

- [x] **Step 10: Relatório final e commit (exige autorização explícita)**

Relatório do WP4, no mesmo formato usado nos WPs anteriores, contendo no mínimo: a migration aplicada e o
ponto de backup; as contagens do Step 3; o resultado caso a caso do Step 2; o smoke do Step 4 com
passou/falhou/pendente; o filtro de autor agregado de Relatórios que ficou **adiado** de propósito (as 8
funções de agregação têm ~1.450 linhas de corpo e `create or replace` não muda lista de argumentos —
doc `0010:393-1836`); as **15** igualdades de autor entre aliases re-keyed pelas Seções 9, 9.1 e 10 (13 de
`0010` na Seção 10, `0009:1486` na Seção 9, `0008:135` na Seção 9.1) mais as **5** igualdades
`owner_id = old.owner_id` / `owner_id = new.owner_id` — `0008:136` pertence só ao segundo balde, porque é
predicado `where` contra `old`/`new` e não join entre aliases, embora o regex de alias o conte; os **8**
joins re-keyed por `team_id` que a Seção 10 reescreve e o harness **não** asserta precisam ser exercitados
na sessão remota com duas contas da mesma equipe e autores distintos. Chame-os pelo que são — pares
`x.id = y.id and x.team_id = y.team_id`, não "joins de autoria": `0011` tem **zero** igualdades
`owner_id = <alias>.user_id` (meça com `grep -ac`), porque o nome do autor vem de `public.team_author_label`
e nunca de um join em `profiles`; os únicos joins a `auth.users`/`profiles` do arquivo são os 5 de nome de
membro (`0011:285`, `286`, `346`, `355`, `5312`). A distinção importa porque o risco é outro: um re-key
errado devolve **zero linhas em silêncio**, não um erro — é isso que exige duas contas, e não o `raise`.
Quais desses joins os casos atuais percorrem se decide **executando** (o harness chama os `get_report_*` por
`select`), não lendo o `.sql`. Meça as posições na hora —
`grep -an "\.team_id = " supabase/migrations/0011_etapa3_teams.sql` — e no estado deste plano o conjunto é:
4 em `get_report_prospecting` (`0011:3870`, `3882`, `3894`, `3905`), 1 em `get_report_financial`
(`0011:4518`, `p.id = a.payment_id and p.team_id = a.team_id` sobre `financial_payment_allocations`) e os
8 do bloco de views de dimensão `0011:3571-3694` — 3 em `report_client_dimensions` (`3590`, `3591`, `3598`)
e 5 em `report_financial_entries` (`3646`, `3668`, `3691`, `3692`, `3693`). A redação anterior colocava os 3
no trigger `enforce_contract_project_allocation`, que **não** tem nenhum join `team_id` no corpo
(`0011:3520-3570`), e citava linhas ~15 posições mais cedo do que o arquivo está hoje; `team_author_label` existir
porque `profiles` permanece pessoal; a escolha do rótulo "Cadastrado por" (colisão com `responsible_name`) e
o custo de harness (~40 pontos de `render`); e os arquivos de documentação que **não** existem no
repositório (`docs/supabase-schema.md`, `docs/TEST-PLAN.md`) — por isso a documentação foi para o README.

```bash
git add README.md
git commit -m "docs: registrar equipe, convites e verificação multiusuário no README"
```

Commit/push do restante do escopo e publicação na Vercel só depois de autorização explícita do usuário — a
Ber CRM é publicada manualmente no host real, não pelo Qoder Sites.

**Medido.** O relatório está em `.superpowers/sdd/2026-11-30-etapa3-equipe-colaboracao/wp4-closing-report.md`,
com o adendo de 2026-12-02 que conta a verdade da `0012` (o texto original é de 2026-12-01 e tratava a Opção C
como trabalho futuro). Commitos do WP4 publicados em `main`: `6c05b2f`, `e9dbc23`, `1176584`, `72ff990`,
`f383602` (harness) e o commit de docs que espelha README e este plano. O push é verificado por
`git ls-remote origin refs/heads/main`; o deploy na Vercel continua passo do usuário.

---
