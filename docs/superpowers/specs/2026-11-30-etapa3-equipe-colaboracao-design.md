# Etapa 3 — Equipe e Colaboração (Design)

Data: 2026-11-30 · Status: aguardando revisão do usuário
Projeto: Ber CRM Free · Repo: carboniber-bit/Ber-CRM-Free

## 1. Objetivo

Adicionar uma equipe compartilhada ao Ber CRM para que os três usuários autorizados — o proprietário original, seu irmão e seu amigo — operem o mesmo CRM em uma única conta de negócio, sem expor dados de outras equipes ou usuários externos.

A equipe deve permitir:

- ver os mesmos leads, clientes, projetos e financeiro já cadastrados;
- reduzir duplicidade na prospecção;
- atribuir autoria de criação e atualização;
- manter segurança por RLS no Supabase Free;
- continuar sem serviço pago, sem API do WhatsApp e sem Service Role Key no frontend.

## 2. Precedência da regra de isolamento

A regra anterior do projeto era: “Cada usuário deve acessar somente seus próprios dados.”

Esta decisão do usuário amplia a regra para colaboração:

- usuários autenticados acessam apenas dados da equipe à qual pertencem;
- usuários de equipes diferentes continuam isolados;
- contas autenticadas fora da equipe não acessam registros da equipe;
- `owner_id` deixa de ser a fronteira de acesso e passa a significar origem/autoria do registro;
- a fronteira de acesso passa a ser `team_id` validada por associação em `team_members`.

## 3. Escopo

### Dentro do escopo

- Criação de uma equipe única por usuário fundador, sem exigir backend pago.
- Migração dos dados atuais do usuário fundador para a equipe.
- Convite de usuários por e-mail com link manual gerado pelo sistema.
- Lista de membros, convites pendentes, revogação de convite e aceite.
- Adição de `team_id` às tabelas comerciais, operacionais e financeiras.
- Substituição das policies individuais por policies baseadas em equipe.
- Auditoria básica de autoria: quem criou e quem alterou por último.
- Bloqueio de duplicidade de leads na equipe por telefone, e-mail e Instagram normalizados.
- Ajuste de Dashboard, listas, detalhe, financeiro, relatórios e exports para considerar a equipe.
- Filtro opcional por responsável/autor nas visões de relatório.
- Testes automatizados e gates de RLS com múltiplos usuários sintéticos antes do commit.

### Fora do escopo

- Multiempresa complexa, filiais, departamentos, permissões granulares por módulo ou papéis avançados.
- Cobrança automática, chat interno, notificações push, CRM público ou portal do cliente.
- API paga do WhatsApp, scraping, enriquecimento pago ou automação externa.
- Migração para Next.js, NestJS ou outra arquitetura.
- Uso do Service Role Key no frontend.
- Substituição do Supabase.
- Deploy, push, SQL remoto ou criação de dados em produção sem autorização específica.
- Exclusão destrutiva de registros duplicados sem confirmação e sem backup.

## 4. Decisões aprovadas nesta etapa de design

1. Escopo compartilhado: CRM completo.
2. Modelo de permissão: todos os membros da equipe são administradores.
3. Dados atuais: migrar tudo para a equipe.
4. Entrada de usuários: convite por e-mail.
5. Duplicidade: bloquear cadastro repetido quando um identificador normalizado já existir na equipe.

## 5. Restrições mantidas

- Stack atual: React 19, TypeScript, Vite, Tailwind CSS v4, React Router, Supabase Free e Recharts.
- Interface pt-BR e identidade visual existente.
- Nenhum segredo em código, nenhum `.env` commitado.
- Supabase Free: sem billing, sem serviço pago.
- Mensagens por WhatsApp permanecem manuais via `wa.me`.
- Nenhum número fictício.
- Nenhum teste, gate ou validação alegado sem evidência fresca.
- Campo vazio ou desconhecido não é ausência confirmada.
- Dados financeiros permanecem separados entre estimado, negociado, contratado, recebido e estornado.
- Registros financeiros dependentes não são apagados sem regra canônica de cancelamento/estorno.

## 6. Arquitetura proposta

### 6.1 Modelo de domínio

O sistema passa de “cada usuário tem seus próprios dados” para “a equipe tem dados compartilhados e cada usuário tem identidade própria”.

Tabelas novas:

```sql
create table public.teams (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  founder_user_id uuid not null references auth.users (id) on delete restrict,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table public.team_members (
  team_id uuid not null references public.teams (id) on delete cascade,
  user_id uuid not null unique references auth.users (id) on delete cascade,
  role text not null default 'admin' check (role in ('admin')),
  joined_at timestamptz not null default now(),
  invited_by uuid null references auth.users (id) on delete set null,
  primary key (team_id, user_id)
);

create table public.team_invites (
  id uuid primary key default gen_random_uuid(),
  team_id uuid not null references public.teams (id) on delete cascade,
  email text not null,
  role text not null default 'admin' check (role in ('admin')),
  token_hash text not null unique,
  status text not null default 'pending' check (status in ('pending', 'accepted', 'revoked')),
  expires_at timestamptz not null,
  invited_by uuid not null references auth.users (id) on delete cascade,
  accepted_user_id uuid null references auth.users (id) on delete set null,
  accepted_at timestamptz null,
  created_at timestamptz not null default now()
);
```

O estado `expired` não é um valor de `status`: convite expirado é um estado de exibição calculado (`inviteDisplayStatus` em `src/lib/teams.ts`, a partir de `expires_at`), nunca gravado na tabela. `team_invites.invited_by` usa `on delete cascade` porque o convite é efêmero e revogável: se o convidante sai da equipe, o convite pendente que ele criou perde o autor e deixa de fazer sentido, ao contrário do vínculo em `team_members`, que precisa sobreviver.

O campo `role` existe como `'admin'` apenas para registrar a decisão e facilitar evolução futura. Não será criada UI de papéis diferentes nesta task.

### 6.2 Relação com dados existentes

Todas as tabelas de negócio atuais passam a carregar `team_id`.

Tabelas que recebem `team_id`:

1. `leads`
2. `lead_activities`
3. `lead_followups`
4. `lead_digital_checks`
5. `clients`
6. `lead_client_links`
7. `contracts`
8. `projects`
9. `client_activities`
10. `project_tasks`
11. `project_revisions`
12. `expense_categories`
13. `contract_installments`
14. `financial_payments`
15. `financial_payment_allocations`
16. `financial_expenses`

Tabelas que permanecem pessoais:

- `profiles`: identidade de login do usuário.
- `user_settings`: preferências individuais de interface e valores locais do usuário.

As preferências comerciais compartilhadas serão tratadas no WP5/Configurações com uma tabela nova de equipe, por exemplo `team_settings`, preservando a separação entre preferências pessoais e configuração do time.

### 6.3 Autoria e auditoria

Em cada tabela listada acima serão adicionados campos de autoria:

```sql
created_by uuid null references auth.users (id),
updated_by uuid null references auth.users (id)
```

Regras:

- Na migração inicial, `created_by = owner_id`.
- `owner_id` permanece preenchido e imutável para compatibilidade com código existente.
- Novos inserts preenchem `created_by` com `auth.uid()` e `team_id` com a equipe ativa do usuário autenticado.
- Updates preenchem `updated_by` com `auth.uid()` e `updated_at` com `now()`.
- A UI exibe “Criado por” e “Última alteração por” nos registros principais.
- A auditoria append-only completa continua no WP de Segurança/Auditoria; esta task cria a base mínima de autoria.

### 6.4 RLS

Toda leitura e escrita de registros de negócio passa a verificar se o usuário autenticado pertence à equipe do registro.

Policy base:

```sql
create policy team_select on public.leads
for select to authenticated
using (
  exists (
    select 1
    from public.team_members as member
    where member.team_id = leads.team_id
      and member.user_id = auth.uid()
  )
);
```

A mesma estrutura será aplicada para `insert`, `update` e `delete`, com `new.team_id` ou `old.team_id`.

Para tabelas filhas, a policy pode validar `team_id` diretamente e a consistência relacional é revalidada por trigger ou helper da própria tabela:

```sql
create policy child_select on public.lead_activities
for select to authenticated
using (
  exists (
    select 1
    from public.team_members as member
    where member.team_id = lead_activities.team_id
      and member.user_id = auth.uid()
  )
);
```

Funções auxiliares:

```sql
create function public.current_user_team_id()
returns uuid
language sql
stable
security definer
set search_path = ''
as $$
  select member.team_id
  from public.team_members as member
  where member.user_id = auth.uid()
$$;
```

A função é `security definer` (com `set search_path = ''`) porque ela mesma é chamada dentro de policies de `leads`, `clients` e demais tabelas de negócio: se corresse como invoker, o `select` em `team_members` reavaliaria a policy de `team_members`, que por sua vez chama `current_user_team_id()`, e o PostgreSQL abortaria com recursão infinita de policy. Como definer, a leitura do vínculo ignora RLS e a cadeia de avaliação fecha num único nível.

Para evitar ambiguidade com múltiplas equipes:

- o MVP aceita uma equipe por usuário;
- `team_members.user_id` é único;
- se `current_user_team_id()` retornar nulo, o usuário entra em modo “equipe não ativada” e não cria registros compartilhados;
- a UI impede cadastro até a ativação ou convite aceito;
- writes não aceitam `team_id` arbitrário enviado pelo cliente; serviços e RPCs usam `current_user_team_id()`.

### 6.5 Migração dos dados atuais

A migration inicial cria uma equipe para cada usuário autenticado que já possui registros. Isso permite que `team_id` seja `not null` sem deixar contas de teste ou contas pré-existentes sem acesso aos próprios dados.

A equipe do usuário fundador é a única equipe compartilhada no MVP. As demais contas permanecem isoladas até serem convidadas.

Fluxo:

1. `0011_etapa3_teams.sql` cria `teams`, `team_members`, `team_invites`, `team_id`, `created_by` e `updated_by`.
2. A migration cria uma equipe para cada `owner_id` distinto encontrado nas tabelas de negócio.
3. A migration insere esse dono como membro admin na própria equipe.
4. A migration preenche `team_id = equipe do owner_id`, `created_by = owner_id` e `updated_by = owner_id` nos registros existentes.
5. A UI de Configurações → Equipe mostra a equipe ativa, permite renomear, convidar irmãos/amigos e revisar conflitos de duplicidade.

Nenhum registro de outro usuário é tocado pela migração além da criação da própria equipe isolada para aquele usuário.

Se o ambiente remoto já tiver contas de teste com dados, o plano de execução deve primeiro produzir um relatório de contagens por usuário. O usuário decide antes do gate final se alguma conta de teste deve ser excluída manualmente; a feature não apaga contas nem registros automaticamente.

### 6.6 Convites

O convite usa um token forte gerado no banco, armazenado apenas como hash.

RPCs principais:

```text
create_team_invite(email)
list_team_invites()
revoke_team_invite(invite_id)
get_team_invite(token)
accept_team_invite(token, auth_uid)
```

Regras:

- Qualquer admin da equipe pode criar convite.
- O convite expira em 7 dias.
- O token é aceito apenas para o e-mail convidado.
- O convite não cria usuário automaticamente no Supabase Auth sem confirmação.
- Se o e-mail ainda não tiver conta, o convite leva ao cadastro e depois vincula o usuário ao aceitar.
- Se o e-mail já tiver conta, o link pede login e aceita o convite.
- A UI gera um link pronto e abre um rascunho de e-mail para envio manual.
- Nenhum link é enviado automaticamente por serviço pago neste escopo.
- Service Role Key não é usada no frontend.
- Se o usuário autenticado já pertence a outra equipe, a aceitação é rejeitada com erro claro “você já pertence a uma equipe”.
- Convite revogado ou expirado não autoriza entrada.

### 6.7 Bloqueio de duplicidade

O CRM passa a impedir duplicidade dentro da equipe com identificadores normalizados.

Normalização:

- Telefone: remove tudo que não for dígito. Se o resultado começar com `55` e tiver 12 ou 13 dígitos no total, remove o `55` inicial. Valores resultantes com 10 ou 11 dígitos são indexados como chave de identidade; valores com menos de 10 dígitos não são bloqueados por telefone para evitar falsos positivos.
- WhatsApp: usa exatamente a mesma normalização de telefone. Telefone e WhatsApp que resultarem na mesma chave pertencem à mesma chave de identidade.
- E-mail: trim, minúsculas e presença de `@` com pelo menos um `.` após o `@`. Valores inválidos não recebem chave única, mas a UI mantém validação normal do formulário.
- Instagram: trim, remove `https://www.instagram.com/`, `http://www.instagram.com/`, `instagram.com/`, `@` inicial e espaços internos; minúsculas. Se o resultado tiver menos de 3 caracteres, não recebe chave única.

Campos derivados em `leads`:

```sql
phone_normalized text null,
email_normalized text null,
instagram_normalized text null
```

Comportamento:

- Novos cadastros são bloqueados quando telefone, e-mail ou Instagram normalizado já existir em um lead ativo da mesma equipe.
- Edição ignora o próprio lead ao verificar duplicidade.
- Leads em status `perdido` ou `nao_interessado` continuam bloqueando duplicidade bruta, mas a UI informa qual lead existente causou o bloqueio.
- Se já existir cliente convertido para o mesmo identificador, a UI leva ao cliente/vínculo existente.
- O erro é pt-BR e mostra o motivo sem expor dados além do necessário.
- Índices únicos por equipe e chave normalizada bloqueiam conflitos novos mesmo se o frontend falhar. A migration cria esses índices com `not valid` quando existirem duplicidades históricas, para não travar o upgrade, e cria uma view de conflitos para revisão manual.
- A validação final do índice único é executada apenas depois que o relatório de conflitos da equipe for zerado ou resolvido manualmente com confirmação do usuário.
- Duplicidades históricas não são apagadas automaticamente.

## 7. Impacto no frontend

### 7.1 Novos arquivos previstos

```text
src/types/team.ts
src/lib/teams.ts
src/lib/duplicate-checks.ts
src/services/teamService.ts
src/hooks/useTeamContext.ts
src/hooks/useTeamContext.test.tsx
src/components/teams/TeamSettingsPanel.tsx
src/components/teams/TeamMembersList.tsx
src/components/teams/TeamInviteList.tsx
src/pages/TeamInvitationPage.tsx
src/pages/TeamInvitationPage.test.tsx
src/components/teams/TeamComponents.test.tsx
```

### 7.2 Arquivos existentes impactados

- `src/auth/AuthContext.tsx`: expõe ou consome equipe ativa.
- `src/routes/AppRoutes.tsx`: rota pública `/convite/:token` e rota interna `/equipe` dentro do layout protegido.
- `src/layouts/AppLayout.tsx` e sidebar: item “Equipe”.
- `src/pages/SettingsPage.tsx`: painel Equipe.
- `src/services/leadService.ts`: cria registros com `team_id` e `created_by`.
- `src/pages/LeadsPage.tsx`, `LeadNewPage.tsx`, `LeadDetailPage.tsx`, `LeadEditPage.tsx`: erros de duplicidade e autoria.
- `src/services/clientService.ts`, `projectService.ts`, `financialService.ts`: inserts e updates com `team_id`/`created_by`/`updated_by`.
- `src/pages/ClientsPage.tsx`, `ProjectsPage.tsx`, `FinancePage.tsx`: autor e última alteração.
- `src/pages/DashboardPage.tsx`: visão da equipe e atividade do time.
- `src/lib/reports.ts`, `src/services/reportService.ts` e componentes de relatórios: filtro opcional por responsável/autor.
- `src/lib/csv.ts` e exports: colunas de autor quando aplicável.
- `supabase/migrations/0011_etapa3_teams.sql`: banco, RLS, migração de dados, convites e duplicidade.

## 8. Roadmap ajustado

A sequência recomendada passa a ser:

1. WP3 — Relatórios e exports.
2. WP4 — Equipe e colaboração.
3. WP5 — Configurações, Backup e Restore, já considerando `teams`, `team_members`, `team_invites`, `team_settings` e `team_id`.
4. WP6 — Segurança, Auditoria e integração final, testando dois ou mais usuários reais/sintéticos, convite aceito, RLS e isolamento entre equipes.
5. Etapa 3 integrada.
6. Radar, Prospex e prospecção.

Essa ordem evita retrabalho porque backup, auditoria e prospecção enxergam o modelo final de equipe.

## 9. Plano de migrations

A migration `0010_etapa3_reports.sql` já foi aplicada remotamente e permanece como base.

Nova sequência planejada:

```text
0011_etapa3_teams.sql
0012_etapa3_leave_team.sql
0013_etapa3_settings.sql
0014_etapa3_backup.sql
0015_etapa3_security_audit.sql
```

> **Atualização da Task 16 (Opção C).** O WP4 foi aplicado no banco com `0011_etapa3_teams.sql` e, ao
> convidar uma pessoa que já tinha participado de outra equipe, o `create_team_invite` recusou com
> "Esta conta já pertence a outra equipe." sem existir caminho para sair. A correção ocupa a `0012`
> (`leave_team()`), então settings/backup/auditoria sobem um número: `0013`, `0014`, `0015`. A renumeração
> seguiu o mesmo procedimento da task que reservou o `0011` para o WP4, e a lista acima é agora a
> numeração canônica deste projeto.

A migration `0011_etapa3_teams.sql` será aditiva e reversível em transação quando o ambiente permitir reset local. O plano executável deve proibir qualquer operação destrutiva no remoto sem backup e confirmação.

Conteúdo da migration:

- cria `teams`, `team_members` e `team_invites`;
- adiciona `team_id`, `created_by` e `updated_by` nas 16 tabelas de negócio;
- cria colunas normalizadas em `leads`;
- cria helpers de equipe;
- cria RPCs de ativação, convites e verificação de duplicidade;
- substitui policies de `owner_id = auth.uid()` por policies de equipe;
- mantém compatibilidade de `owner_id` para código existente;
- cria índices de performance por equipe;
- cria views de conflitos de duplicidade sem apagar registros.

## 10. Segurança

- RLS continua obrigatória em todas as tabelas privadas.
- Nenhum frontend recebe Service Role Key.
- Nenhum convite é aceito apenas pelo e-mail; o token é obrigatório e expira.
- O token é armazenado como hash.
- Convites não retornam dados além do necessário para aceitar.
- Usuários fora da equipe não conseguem ler, inserir, atualizar ou excluir registros da equipe.
- Registros de outra equipe não aparecem em listas, dashboard, relatórios ou exports.
- A UI não revela telefone/e-mail/Instagram completo de outro lead bloqueante; mostra apenas o mínimo para reconhecer duplicidade, como “Lead já cadastrado por Fulano” e link quando o usuário tiver permissão de ver aquele lead. Como todos são admins, o link é aceitável.
- Backup e restore precisam preservar `team_id`, `created_by` e `updated_by`.
- Restore não aceita `team_id` arbitrário do pacote; só restaura na equipe do usuário autenticado.

## 11. Estratégia de testes

### 11.1 Testes unitários e de serviço

- Normalização de telefone, e-mail e Instagram.
- Detecção de duplicidade por cada identificador.
- Edição do próprio lead não gera falso positivo.
- Erro de duplicidade mostra autor e link quando disponível.
- `current_user_team_id()` nulo bloqueia escrita compartilhada.
- Inserts e updates preenchem `team_id`, `created_by` e `updated_by`.

### 11.2 Testes SQL e RLS

- Usuário A fundador acessa seus registros após migração.
- Usuário B membro acessa os mesmos registros.
- Usuário C sem vínculo não acessa nada da equipe.
- Usuário de outra equipe não acessa a primeira equipe.
- Insert sem `team_id` válido é rejeitado.
- Update que tenta mover um registro para outra equipe é rejeitado.
- Delete respeita RLS.
- Convite expirado, revogado e já aceito são rejeitados.
- Token duplicado não autoriza nova entrada.
- Índices únicos de duplicidade bloqueiam conflitos entre membros.

### 11.3 Testes de UI

- Ativar equipe com confirmação.
- Ver contagem de registros migrados.
- Criar convite e copiar link.
- Aceitar convite.
- Listar membros.
- Revogar convite pendente.
- Tentar cadastrar lead duplicado e ver o bloqueio.
- Ver autor em listas e detalhe.
- Dashboard exibe atividade da equipe, não apenas do usuário.
- Relatórios filtram por equipe e permitem filtro opcional por responsável.
- Exports CSV incluem autor/última alteração quando aplicável.

### 11.4 Smoke autenticado

Quando houver ambiente autorizado, o smoke deve usar pelo menos duas contas sintéticas membros e uma conta sintética externa:

1. Conta fundadora ativa equipe e migra dados.
2. Conta externa recebe convite e entra.
3. Conta externa vê o lead fundadora.
4. Conta fundadora vê lead criado pela conta externa.
5. Conta sem vínculo não vê registros.
6. Cadastro duplicado entre membros é bloqueado.
7. Relatórios e exports mostram a equipe inteira.
8. Filtro por responsável funciona.

## 12. Critérios de aceite

A task só pode ser considerada concluída quando:

- todos os dados atuais do usuário fundador ficam visíveis para os membros da equipe;
- usuários sem vínculo não acessam nenhum registro;
- equipes diferentes permanecem isoladas;
- convite por e-mail funciona sem Service Role Key no frontend;
- duplicidade por telefone, e-mail ou Instagram é bloqueada na equipe;
- autor e última alteração aparecem nos registros principais;
- Dashboard, listas, detalhe, financeiro, relatórios e exports respeitam a equipe;
- a suíte completa, build e lint passam;
- os gates SQL/RLS autenticados passam com evidência fresca;
- nenhuma alteração destrutiva ocorre sem backup e confirmação;
- o commit/push/deploy só acontece após aprovação específica.

## 13. Arriscabilidade e mitigação

| Risco | Impacto | Mitigação |
| --- | --- | --- |
| Errar RLS e expor dados | Alto | Gates SQL/RLS com 2+ usuários e conta externa antes de commit |
| Migrar dados errados | Alto | Transação única, backup remoto prévio e contagem revisada |
| Convite automático exigir backend | Médio | Link manual gerado pelo app no MVP |
| Duplicidade histórica impedir unique constraint | Médio | Migration cria relatório de conflitos e aplica proteção parcial antes de limpeza manual |
| Retrabalho em backup/config | Médio | WP4 entra antes do WP5 |
| UI vira multiusuário incompleta | Médio | Escopo limitado a CRM completo com todos admin, sem papéis avançados |

## 14. Próximo passo após aprovação

Com esta spec aprovada, o próximo passo é criar o plano de implementação executável para o WP4, dividido em tasks pequenas:

1. Tipos e helpers de equipe.
2. Migration base de `teams`, `team_members`, `team_invites`.
3. Migration de `team_id`, autoria e policies.
4. RPCs de ativação e migração.
5. Convites.
6. Normalização e bloqueio de duplicidade.
7. UI de equipe.
8. Adaptação de leads, clientes, projetos e financeiro.
9. Adaptação de Dashboard, relatórios e exports.
10. Gates SQL/RLS, smoke autenticado e revisão final.
