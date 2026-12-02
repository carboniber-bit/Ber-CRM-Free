# Ber CRM — CRM de Prospecção Comercial

CRM profissional construído por etapas, 100% em planos gratuitos.

**Etapa atual: 3 — Planos 1 (Clientes), 2 (Projetos) e 3 (Financeiro) implementados.**
O CRM inclui Leads / Prospecção, Oportunidades, Pipeline Kanban, Follow-ups, Dashboard,
Configurações, Clientes com contratos, Projetos com tarefas, revisões, histórico e entrega,
e Financeiro com contratos, parcelas, recebimentos, estornos, despesas, categorias e fluxo de caixa.
Relatórios já é página real (`/relatorios`, seis visões e exportação) e Equipe também (`/equipe`,
convites e autoria). As migrations `0006_etapa3_clients.sql`, `0007_lead_maps_url.sql`,
`0008_etapa3_projects.sql`, `0009_etapa3_finance.sql`, `0010_etapa3_reports.sql`,
`0011_etapa3_teams.sql` e `0012_etapa3_leave_team.sql` e seus testes SQL estão no repositório. O histórico anterior registra as
migrations `0001`–`0008` como aplicadas no ambiente Supabase atual; `0009` e `0010` estão aplicadas
(objetos confirmados no catálogo em 2026-12-02) e `0011_etapa3_teams.sql` foi aplicada nesse mesmo dia,
com o harness `etapa3_teams.sql` rodando verde no banco. A `0012_etapa3_leave_team.sql` — saída voluntária
da própria equipe — foi aplicada em 2026-12-02, depois de snapshot lógico (`backup_0012`: 2 tabelas /
4 membros / 3 convites), e o harness `etapa3_leave_team.sql` rodou verde na sequência: os dez casos em
`savepoint` sem raise e o inventário read-only de antes e de depois idêntico
(`team_members` = 4, `team_invites` = 3, zero linhas de fixture). A validação autenticada completa — inclusive o
isolamento RLS entre dois usuários com duas sessões logadas — continua pendente até execução real, com
evidência registrada.

## Stack

- React 19 + TypeScript + Vite
- Tailwind CSS v4
- React Router v7
- Supabase Free (PostgreSQL + Auth)
- Lucide Icons · Montserrat (títulos) + Roboto (texto)
- Deploy: Vercel Hobby + GitHub

## Execução local

Pré-requisitos: Node.js 20+ e npm.

```bash
npm install
npm run dev
```

O app abre em `http://localhost:5173`. Sem as chaves do Supabase, o app funciona
em modo diagnóstico: a página `/status` mostra o que falta configurar.

Outros comandos:

```bash
npm test          # testes unitários (Vitest)
npm run build     # typecheck + build de produção (dist/)
npm run preview   # serve o build localmente
npm run lint      # lint
```

## Configuração do Supabase (obrigatório para login)

Projeto Supabase: `nuzjlizqdldhygsliwwc`

1. **Copie a chave pública**: acesse
   [Dashboard → Settings → API Keys](https://supabase.com/dashboard/project/nuzjlizqdldhygsliwwc/settings/api-keys)
   e copie a chave **anon public** (ou a **publishable key**).
2. **Preencha o `.env.local`** na raiz do projeto (já criado, fora do git):

   ```env
   VITE_SUPABASE_URL=https://nuzjlizqdldhygsliwwc.supabase.co
   VITE_SUPABASE_ANON_KEY=<sua chave pública aqui>
   ```

   Reinicie o dev server após editar.
3. **Execute o schema em um novo ambiente**: abra o [SQL Editor](https://supabase.com/dashboard/project/nuzjlizqdldhygsliwwc/sql/new)
   e execute, nesta ordem, [`0001_profiles.sql`](supabase/migrations/0001_profiles.sql),
   [`0002_etapa2.sql`](supabase/migrations/0002_etapa2.sql),
   [`0003_duplicate_canonical.sql`](supabase/migrations/0003_duplicate_canonical.sql),
   [`0004_followup_atomic.sql`](supabase/migrations/0004_followup_atomic.sql),
   [`0005_followup_rpc_json.sql`](supabase/migrations/0005_followup_rpc_json.sql),
   [`0006_etapa3_clients.sql`](supabase/migrations/0006_etapa3_clients.sql),
   [`0007_lead_maps_url.sql`](supabase/migrations/0007_lead_maps_url.sql),
   [`0008_etapa3_projects.sql`](supabase/migrations/0008_etapa3_projects.sql),
   [`0009_etapa3_finance.sql`](supabase/migrations/0009_etapa3_finance.sql),
   [`0010_etapa3_reports.sql`](supabase/migrations/0010_etapa3_reports.sql),
   [`0011_etapa3_teams.sql`](supabase/migrations/0011_etapa3_teams.sql) e
   [`0012_etapa3_leave_team.sql`](supabase/migrations/0012_etapa3_leave_team.sql).
   As migrations criam tabelas privadas, índices, políticas RLS, triggers e RPCs transacionais.
   `0001`–`0012` estão aplicadas no projeto Supabase deste repositório. A `0011_etapa3_teams.sql`
   — que cria as tabelas de equipe e de convites — foi aplicada em 2026-12-02, com snapshot lógico
   `backup_wp4` tirado antes, e validada pelo harness [`etapa3_teams.sql`](supabase/tests/etapa3_teams.sql)
   e pelas verificações de catálogo do WP4. `0009` e `0010` seguem sem smoke autenticado registrado.
   A `0012_etapa3_leave_team.sql` só adiciona a RPC `public.leave_team()` sobre objetos da `0011` e foi aplicada
   nesse mesmo dia, depois do snapshot lógico `backup_0012` (2 tabelas / 4 membros / 3 convites) e em duas
   execuções separadas no SQL Editor (a migration e o harness, porque o harness termina em `rollback;`). A
   reversão documentada é `drop function public.leave_team();` — ainda não exercida neste banco.
   Dos dois snapshots lógicos tirados para esse gate, só `backup_0012` (2 tabelas) continua no projeto: o
   `backup_wp4` foi descartado em 2026-12-02 com `drop schema backup_wp4 cascade;` por autorização explícita,
   depois de medir no catálogo que os 34 dependentes do schema eram todos internos (`deptype 'i'`: 16 TOAST
   em `pg_toast` + 18 rowtypes em `pg_type`) e que nenhum objeto de `public` dependia dele. O plano gratuito
   não tem backup automático, então a recuperação de um schema hoje depende de reapply das migrations.
4. **Crie seu usuário**: Dashboard → Authentication → Users → *Add user* → informe e-mail e senha,
   **deixe *Auto Confirm User* desligado** e confirme o e-mail pelo link do Supabase. Manter a
   confirmação ligada é parte do desenho da equipe: com ela desligada, `/criar-conta` vira
   auto-cadastro aberto no plano gratuito. Desde o WP4 existe a rota pública `/criar-conta`, criada para
   quem recebe convite de equipe — ela cria linha em `auth.users` e conta para a cota de MAU/e-mails do
   plano gratuito; a conta nova fica sem equipe e sem acesso a dado de terceiros até aceitar um convite.
5. Acesse `/status` no app para validar configuração, conexão, sessão e schema de perfis; depois faça login em `/login`.
6. Com uma sessão autenticada, execute os testes SQL
   [`etapa3_clients.sql`](supabase/tests/etapa3_clients.sql),
   [`etapa3_projects.sql`](supabase/tests/etapa3_projects.sql),
   [`etapa3_task_concurrency.sql`](supabase/tests/etapa3_task_concurrency.sql) e
   [`etapa3_finance.sql`](supabase/tests/etapa3_finance.sql),
   [`etapa3_reports.sql`](supabase/tests/etapa3_reports.sql),
   [`etapa3_teams.sql`](supabase/tests/etapa3_teams.sql) e
   [`etapa3_leave_team.sql`](supabase/tests/etapa3_leave_team.sql) — os três últimos só fazem sentido depois de
   aplicar `0010_etapa3_reports.sql`, `0011_etapa3_teams.sql` e `0012_etapa3_leave_team.sql`. Dos três,
   `etapa3_teams.sql` rodou verde nesse banco em 2026-12-02 com 1 337 linhas, 27 blocos em `savepoint` com
   rollback e zero `ERROR`; `etapa3_leave_team.sql` rodou verde no mesmo dia com 10 casos em `savepoint` sem
   raise e o inventário read-only de antes e de depois idêntico — inclusive em `auth.users` —, o que prova que
   nenhuma linha das duas baterias ficou no banco. `etapa3_reports.sql` continua sem execução registrada.
   Os harnesses com `dblink` só devem
   rodar em um banco Supabase descartável. Só marque a validação de RLS entre dois usuários
   como concluída após testar duas sessões distintas e registrar data, ambiente e resultado.

### Segurança

- Apenas a chave **pública** (anon/publishable) é usada no frontend.
  **Nunca** coloque a `service_role` key no `.env.local` ou no código.
- RLS ativo nas tabelas privadas. Desde `0011_etapa3_teams.sql` o isolamento é por equipe: as policies usam
  `public.is_team_member(team_id)` (função `security definer`), e `owner_id` é apenas o autor da linha.
  `profiles` e `user_settings` mantêm escopo pessoal. A verificação com **duas contas reais** continua
  pendente: o gate desta versão é o harness `etapa3_teams.sql` verde no banco aplicado mais as verificações
  de catálogo do WP4; os itens de tela que exigem duas sessões logadas estão registrados como pendentes no
  fechamento do WP4.
- Rotas internas protegidas por sessão; sem sessão → redireciona para `/login`.
- `.env.local` está no `.gitignore` — credenciais nunca vão para o GitHub.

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
- Nesta versão todos os membros têm papel `admin`. Não existe papel somente-leitura, e **remover outra
  pessoa** continua indisponível: excluir contas afetaria o histórico das linhas que ela criou, e isso entra
  no pacote de Segurança. **A própria pessoa sai** pela tela `/equipe` — botão **Sair da equipe**, com
  confirmação. A saída apaga a linha de membership dela e revoga os convites pendentes que ela emitiu; nada
  do que ela cadastrou é apagado, mas ela perde a leitura dessas linhas, que ficam com quem ficou. Se ela
  era o último membro, a equipe sobrevive vazia e o cadastro dela continua no `team_id` antigo.
- Duplicidade é bloqueada por equipe: telefone, e-mail ou Instagram já usados por outro membro são recusados
  no cadastro, e o formulário diz quem já cadastrou. O CSV de importação mantém o bloqueio sem duplicar.
- Autor desconhecido (registro anterior à equipe ou pessoa que saiu) aparece como **Autor anterior**; no CSV
  de exportação a célula fica vazia.
- Numa conta **sem equipe ativa** a lista de leads não mostra a coluna **Cadastrado por** nem o filtro por
  autor, enquanto o CSV continua exportando `criado_por` (vazio). É comportamento aceito desta versão: a
  coluna depende do roster da equipe para traduzir o autor em nome.
- Os dados existentes foram movidos para a equipe do titular da conta. `updated_by` fica nulo nos registros
  anteriores à equipe — ausência de edição registrada, não ausência de autor.

## Estrutura do projeto

```
src/
  components/
    ui/           Button, Input, Select, Card, Modal, ConfirmDialog, Toast, Spinner…
    auth/         telas de autenticação
    leads/        LeadForm, LeadFiltersBar, LeadChecklist, OpportunityPanel, LeadTimeline,
                  LeadFollowups, FollowupDialog, ContactDialog, WhatsAppDialog, CsvImportModal
    clients/      ClientForm, ClientHistory e ClientFinancePanel
    projects/     ProjectForm, badges, cards, Kanban, tarefas, revisões e entrega
    finance/      ContractPanel, ExpensePanel, categorias, pagamentos e gráficos financeiros
    pipeline/     KanbanCard e KanbanColumn
    followups/    FollowupItem
    teams/        TeamProvider, teamContext, TeamNotice
  pages/          LoginPage, DashboardPage, StatusPage, NotFoundPage, LeadsPage,
                  LeadNewPage, LeadDetailPage, LeadEditPage, OpportunitiesPage,
                  PipelinePage, FollowUpsPage, SettingsPage, ClientsPage, ClientNewPage,
                  ClientDetailPage, ProjectsPage, ProjectNewPage, ProjectDetailPage,
                  FinancePage, ModulePlaceholderPage, TeamPage, TeamInvitationPage, SignupPage
  layouts/        AuthLayout (login) e AppLayout (app autenticado, sidebar + drawer mobile)
  hooks/          useAuth, useToast, useProjectStatusQueue, useTeamContext
  services/       authService, leadService, activityService, followupService,
                  digitalCheckService, dashboardService, settingsService, clientService,
                  projectService, projectTaskService, projectRevisionService,
                  contractService, expenseService, financialService, teamService
  lib/            supabase.ts (cliente único), db.ts, csv.ts, format.ts, leadForm.ts,
                  opportunity.ts, whatsapp.ts, dashboard.ts, pipeline.ts, money.ts,
                  finance.ts, projectProgress.ts, teams.ts, duplicate-checks.ts (+ testes próprios)
  types/          Profile, Lead, Activity, Followup, Check, Settings, Client, Contract,
                  Project, ProjectTask, ProjectRevision, ClientActivity, finance,
                  Team, TeamMember, TeamInvite
  utils/          helpers
  routes/         AppRoutes + ProtectedRoute
supabase/
  migrations/   0001–0012 (profiles, leads, follow-ups, clientes, projetos, financeiro,
               relatórios, equipe e saída da equipe); 0009–0010 sem smoke autenticado registrado,
               0011 e 0012 aplicadas com harness verde no banco e smoke multiusuário pendente
  tests/        etapa3_clients.sql, etapa3_projects.sql, etapa3_task_concurrency.sql,
               etapa3_finance.sql, etapa3_reports.sql, etapa3_teams.sql e etapa3_leave_team.sql
```

Rotas protegidas: `/` (dashboard) · `/leads` · `/leads/novo` · `/leads/:id` ·
`/leads/:id/editar` · `/oportunidades` · `/pipeline` · `/followups` · `/equipe` ·
`/configuracoes` · `/clientes` · `/clientes/novo` · `/clientes/:id` · `/projetos` ·
`/projetos/novo` · `/projetos/:id` · `/financeiro` · `/relatorios`.
`/login` · `/criar-conta` · `/convite/:token` · `/status` são públicas (mesma lista e ordem de
`src/routes/AppRoutes.tsx`); rotas desconhecidas exibem a página 404.

## Fluxo de prospecção

1. **Cadastre o lead** com os dados conhecidos. Presença digital usa três estados:
   `sim`, `não` e `não verificado`; desconhecido nunca é tratado como ausência confirmada.
2. **Verifique a presença digital** e edite o lead quando houver nova informação. O score,
   a prioridade e o valor estimado são recalculados a partir dos dados cadastrados.
3. **Consulte Oportunidades** e use filtros combinados para priorizar o trabalho.
4. **Inicie a prospecção** pela ficha do lead existente. O WhatsApp abre um link `wa.me`
   com mensagem editável; o envio continua sendo manual.
5. **Mova o lead no Pipeline** por arraste ou pelo seletor “Mover para”, no desktop e no
   mobile. A mudança fica registrada no histórico.
6. **Agende Follow-ups**, conclua com resultado e acompanhe os atrasados pelo dashboard
   e pelo sino do cabeçalho.
7. **Converta em cliente**, mantenha contrato e histórico e cadastre projetos vinculados.
8. **Acompanhe projetos** em cards, lista paginada ou Kanban. Tarefas canceladas/excluídas
   ficam fora do denominador; sem tarefas ativas o progresso é `null` (“Sem tarefas ativas”).
9. **Registre revisões e entregas** com confirmação explícita. Concluir ou entregar um projeto
   não cria receita e não altera contrato ou pagamento.
10. **Acompanhe o Financeiro** em `/financeiro` ou na aba Financeiro do cliente. Contratos,
    parcelas, recebimentos, estornos e despesas são independentes da execução dos projetos.

## Semântica financeira

- **Contratado ativo** soma somente o valor total de contratos ativos.
- **Recebido líquido histórico** subtrai estornos dos recebimentos e preserva o histórico,
  inclusive de contratos cancelados; não é sinônimo de valor contratado.
- **Pendente ativo** considera apenas o saldo pendente de contratos ativos.
- **Despesas pagas** inclui somente despesas com status pago; pendentes e canceladas não entram nesse total.
- **Fluxo de caixa e lucro** são resultados do período selecionado, com datas em
  `America/Sao_Paulo` e fim exclusivo; não recebem estimativas de projetos.
- **Parcelas vencidas** são parcelas atrasadas de contratos ativos, com seu saldo restante.
- Conclusão, entrega ou confirmação de entrega de projeto **não cria receita** nem grava pagamento.

Limites atuais dos planos gratuitos:

- Supabase Free e Vercel Hobby, sem billing, APIs pagas ou automação de mensagens.
- O dashboard usa a contagem exata de leads, mas seus gráficos e indicadores de leads
  (exceto o total) trabalham sobre uma janela de até 1000 registros.
- A lista principal de Oportunidades mostra até 200 registros por consulta; a contagem
  e o potencial indicam quando são parciais. A fila “Prospectar hoje” percorre as páginas
  da consulta elegível antes de ordenar e priorizar. Como usa paginação por offset, escrita
  concorrente durante a leitura pode alterar o conjunto retornado.
- O Pipeline carrega até 500 leads por consulta e a exportação CSV inclui até 1000
  registros do view filtrada; a interface avisa quando há mais resultados.
- Projetos usam 24 itens por página na lista. O Kanban carrega até 500 projetos não
  arquivados e não cancelados e avisa explicitamente quando o resultado é parcial.
- Valores estimados, contratados e recebidos são conceitos distintos. O módulo Financeiro
  está implementado, e projetos não efetuam mutações financeiras.

## Deploy na Vercel (plano Hobby, gratuito)

1. Suba o código para o GitHub: repositório
   [carboniber-bit/Ber-CRM-Free](https://github.com/carboniber-bit/Ber-CRM-Free).
2. Em [vercel.com](https://vercel.com) → *Add New → Project* → importe o repositório.
3. Framework preset: **Vite** (detectado automaticamente). Build: `npm run build`,
   output: `dist`. O `vercel.json` já cuida do roteamento SPA.
4. Em *Environment Variables*, adicione as mesmas variáveis do `.env.local`:
   `VITE_SUPABASE_URL` e `VITE_SUPABASE_ANON_KEY` (chave pública).
5. Deploy. Não é necessário nenhum serviço pago nem ativar billing.

> No Supabase, em Authentication → URL Configuration, adicione a URL da Vercel
> em *Site URL* quando o deploy estiver no ar.

## Roadmap por etapas

| Etapa | Escopo | Status |
| ----- | ------ | ------ |
| 1 | Fundação, auth, Supabase, deploy | concluída |
| 2 · Plano 1 | Fundação do CRM: vitest, migration `0002`, types, services, kit UI, sidebar | concluída |
| 2 · Plano 2 | Leads / prospecção: lista, ficha, follow-ups, WhatsApp, CSV | concluída |
| 2 · Plano 3 | Oportunidades, pipeline Kanban, follow-ups, dashboard, configurações | implementado; validação RLS entre 2 usuários pendente |
| 3 · Plano 1 | Clientes, contratos, conversão e histórico | implementado; validação SQL autenticada/RLS pendente |
| 3 · Plano 2 | Projetos, tarefas, revisões, Kanban e entrega | implementado; validação SQL autenticada/RLS pendente |
| 3 · Plano 3 | Financeiro | implementado; validação SQL autenticada/RLS pendente |
| 3 · WP4 Equipe | Equipe compartilhada, convites por e-mail, autoria ("Cadastrado por"), bloqueio de duplicidade e saída da própria equipe | implementado; `0011` e `0012` aplicadas no banco e verificadas por catálogo, com os harnesses `etapa3_teams.sql` e `etapa3_leave_team.sql` verdes; smoke multiusuário (duas sessões logadas) pendente |
| 3 · Finalização | Relatórios, configurações, backup, segurança e auditoria | pendente |
