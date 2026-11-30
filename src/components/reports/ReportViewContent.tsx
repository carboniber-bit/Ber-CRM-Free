import { lazy, Suspense, type ReactNode } from 'react'
import { formatReportDate, formatReportDateTime, formatReportMoney } from '../../lib/reports'
import { reportGroupLabel, reportNicheLabel, reportStatusLabel } from '../../types/report'
import type {
  ReportAttentionItem, ReportCrossBucket, ReportData, ReportGroup, ReportReceivable,
} from '../../types/report'
import { Card } from '../ui/Card'
import { Skeleton } from '../ui/Skeleton'
import { ReportMetric, ReportRateMetric } from './ReportMetric'

const ReportCharts = lazy(() => import('./ReportCharts').then((module) => ({ default: module.ReportCharts })))
const count = (value: number) => value.toLocaleString('pt-BR')
const money = (cents: number) => cents < 0
  ? `-R$ ${formatReportMoney(Math.abs(cents))}`
  : `R$ ${formatReportMoney(cents)}`

function Metrics({ children }: { children: ReactNode }) {
  return <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-3 xl:grid-cols-4">{children}</div>
}

function Charts({ data }: { data: ReportData }) {
  return (
    <Suspense fallback={<Card role="status"><Skeleton className="h-64" /><span className="sr-only">Carregando gráficos…</span></Card>}>
      <ReportCharts data={data} />
    </Suspense>
  )
}

function GroupTable({ title, rows, note, labelFor }: {
  title: string
  rows: ReportGroup[]
  note?: string
  labelFor?: (row: ReportGroup) => string
}) {
  return (
    <Card title={title}>
      {note && <p className="mb-3 text-xs text-muted">{note}</p>}
      {rows.length === 0 ? <p className="text-sm text-muted">Nenhum registro neste agrupamento.</p> : (
        <div className="overflow-x-auto">
          <table className="w-full border-collapse text-left text-sm">
            <thead><tr><th className="border-b border-line p-2">Categoria</th><th className="border-b border-line p-2">Quantidade</th><th className="border-b border-line p-2">Valor</th></tr></thead>
            <tbody>{rows.map((row) => (
              <tr key={row.key}>
                <td className="border-b border-line/60 p-2">{labelFor?.(row) ?? row.label}</td>
                <td className="border-b border-line/60 p-2">{count(row.count)}</td>
                <td className="border-b border-line/60 p-2">{row.amountCents === undefined ? '—' : money(row.amountCents)}</td>
              </tr>
            ))}</tbody>
          </table>
        </div>
      )}
    </Card>
  )
}

function Ranking({ rows, labelFor }: { rows: ReportGroup[]; labelFor?: (row: ReportGroup) => string }) {
  const rankedRows = rows.filter((row) => row.rank !== null && row.rank !== undefined)
  const recordCount = rows.reduce((total, row) => total + row.count, 0)
  return (
    <Card title="Ranking">
      {recordCount < 3 ? (
        <p className="text-sm text-muted">Dados insuficientes para conclusão: o ranking exige ao menos 3 registros; há {recordCount}.</p>
      ) : (
        <ol className="flex flex-col gap-2">
          {rankedRows.map((row) => (
            <li key={row.key} className="flex items-center justify-between gap-3 rounded-xl border border-line px-3 py-2 text-sm">
              <span>{row.rank}. {labelFor?.(row) ?? row.label}</span><strong>{count(row.count)}</strong>
            </li>
          ))}
        </ol>
      )}
    </Card>
  )
}

function CrossTable({ title, rows }: { title: string; rows: ReportCrossBucket[] }) {
  return (
    <Card title={title}>
      {rows.length === 0 ? <p className="text-sm text-muted">Nenhum cruzamento no recorte.</p> : (
        <div className="overflow-x-auto">
          <table className="w-full border-collapse text-left text-sm">
            <thead><tr>
              {['Período', 'Nicho', 'Cidade', 'Serviço', 'Leads', 'Clientes', 'Projetos', 'Movimentos', 'Recebimentos', 'Estornos', 'Despesas pagas'].map((header) => (
                <th key={header} className="border-b border-line p-2">{header}</th>
              ))}
            </tr></thead>
            <tbody>{rows.map((row, index) => (
              <tr key={`${row.bucket}-${row.niche}-${row.city}-${row.service}-${index}`}>
                <td className="border-b border-line/60 p-2">{formatReportDate(row.bucket)}</td>
                <td className="border-b border-line/60 p-2">{reportNicheLabel(row.niche)}</td>
                <td className="border-b border-line/60 p-2">{row.city}</td>
                <td className="border-b border-line/60 p-2">{row.service}</td>
                <td className="border-b border-line/60 p-2">{count(row.leads)}</td>
                <td className="border-b border-line/60 p-2">{count(row.clients)}</td>
                <td className="border-b border-line/60 p-2">{count(row.projects)}</td>
                <td className="border-b border-line/60 p-2">{count(row.movements)}</td>
                <td className="border-b border-line/60 p-2">{money(row.receiptsCents)}</td>
                <td className="border-b border-line/60 p-2">{money(row.refundsCents)}</td>
                <td className="border-b border-line/60 p-2">{money(row.paidExpensesCents)}</td>
              </tr>
            ))}</tbody>
          </table>
        </div>
      )}
    </Card>
  )
}

function Receivables({ title, rows }: { title: string; rows: ReportReceivable[] }) {
  return (
    <Card title={title}>
      {rows.length === 0 ? <p className="text-sm text-muted">Nenhuma parcela ou vencimento nesta lista.</p> : (
        <ul className="flex flex-col gap-2">
          {rows.map((row) => (
            <li key={`${row.contractId}-${row.dueDate}`} className="rounded-xl border border-line px-3 py-2 text-sm">
              <div className="flex flex-wrap justify-between gap-2"><strong>{row.clientName}</strong><span>{money(row.remainingCents)}</span></div>
              <p className="text-xs text-muted">{row.service} · vence em {formatReportDate(row.dueDate)}</p>
            </li>
          ))}
        </ul>
      )}
    </Card>
  )
}

function Prospecting({ data }: { data: Extract<ReportData, { cohort: unknown }> }) {
  return (
    <div className="flex flex-col gap-5">
      <Metrics>
        <ReportMetric label="Coorte de cadastro" value={count(data.cohort.total)} hint="Leads criados no período" />
        <ReportMetric label="Contatos" value={count(data.events.contacts)} hint="Eventos primeiro_contato, mensagem ou ligacao" />
        <ReportMetric label="Leads contatados" value={count(data.events.contactedLeads)} hint="Distintos no período" />
        <ReportMetric label="Respostas" value={count(data.events.responses)} hint="Eventos de resposta" />
        <ReportMetric label="Leads que responderam" value={count(data.events.respondedLeads)} hint="Distintos no período" />
        <ReportMetric label="Conversões no período" value={count(data.events.conversions)} hint="lead_client_links.converted_at" />
        <ReportRateMetric label="Taxa de resposta" rate={data.rates.response} />
        <ReportRateMetric label="Conversão da coorte" rate={data.rates.conversion} />
      </Metrics>
      <Charts data={data} />
      <div className="grid gap-5 lg:grid-cols-2">
        <GroupTable title="Status atual da coorte (snapshot)" rows={data.byStatus} labelFor={(row) => reportGroupLabel('prospecting', 'status', row.key)} />
        <GroupTable title="Coorte por nicho" rows={data.byNiche} labelFor={(row) => reportGroupLabel('prospecting', 'niche', row.key)} />
        <GroupTable title="Coorte por cidade" rows={data.byCity} />
        <GroupTable title="Coorte por serviço" rows={data.byService} />
        <Ranking rows={data.ranking} labelFor={(row) => reportGroupLabel('prospecting', 'niche', row.key)} />
      </div>
    </div>
  )
}

function Opportunities({ data }: { data: Extract<ReportData, { totalLeads: number }> }) {
  return (
    <div className="flex flex-col gap-5">
      <Metrics>
        <ReportMetric label="Leads no período" value={count(data.totalLeads)} />
        <ReportMetric label="Oportunidades elegíveis" value={count(data.qualified)} hint="Necessidade confirmada e status elegível" />
        <ReportMetric label="Não prospectadas" value={count(data.notProspected)} hint="Status novo sem contato" />
        <ReportMetric label="Instagram sem site confirmado" value={count(data.instagramWithoutSiteConfirmed)} hint="Site = no" />
        <ReportMetric label="Instagram sem site não verificado" value={count(data.instagramWithoutSiteUnverified)} hint="Site = unverified" />
        <ReportMetric label="Potencial estimado" value={money(data.estimatedCents)} />
        <ReportMetric label="Negociado" value={money(data.negotiatedCents)} />
        <ReportMetric label="Contratado (snapshot comercial)" value={money(data.contractedSnapshotCents)} />
        <ReportMetric label="Recebido do ledger" value={money(data.receivedLedgerCents)} hint="Pagamentos menos estornos" />
        <ReportRateMetric label="Conversão" rate={data.conversionRate} />
      </Metrics>
      <Charts data={data} />
      <div className="grid gap-5 lg:grid-cols-2">
        <GroupTable title="Oportunidades por necessidade" rows={data.byNeed} labelFor={(row) => reportGroupLabel('opportunities', 'need', row.key)} />
        <GroupTable title="Oportunidades por prioridade" rows={data.byPriority} labelFor={(row) => reportGroupLabel('opportunities', 'priority', row.key)} />
        <GroupTable title="Distribuição por nicho" rows={data.byNiche} labelFor={(row) => reportGroupLabel('opportunities', 'niche', row.key)} />
        <GroupTable title="Distribuição por cidade" rows={data.byCity} />
        <GroupTable title="Distribuição por estado" rows={data.byState} />
        <GroupTable title="Potencial por serviço" rows={data.byService} />
        <Ranking rows={data.ranking} />
      </div>
    </div>
  )
}

function Clients({ data }: { data: Extract<ReportData, { historyTruncated: boolean }> }) {
  const sources = { client: 'Cliente', lead: 'Lead vinculado', contract: 'Contrato' }
  return (
    <div className="flex flex-col gap-5">
      <Metrics>
        <ReportMetric label="Total de clientes" value={count(data.total)} hint="Snapshot do recorte" />
        <ReportMetric label="Clientes ativos" value={count(data.active)} />
        <ReportMetric label="Clientes inativos" value={count(data.inactive)} />
        <ReportMetric label="Em projeto" value={count(data.inProject)} hint="Projeto não cancelado e não concluído/entregue" />
        <ReportMetric label="Com pagamento pendente" value={count(data.pendingPayment)} />
        <ReportMetric label="Pendência atual" value={money(data.pendingCents)} hint="Saldo ativo, nunca negativo" />
        <ReportMetric label="Novos clientes" value={count(data.newInPeriod)} hint="created_at no período" />
        <ReportMetric label="Conversões no período" value={count(data.conversionsInPeriod)} hint="converted_at no período" />
      </Metrics>
      <Charts data={data} />
      <div className="grid gap-5 lg:grid-cols-2">
        <GroupTable title="Clientes por status" rows={data.byStatus} labelFor={(row) => reportGroupLabel('clients', 'status', row.key)} />
        <GroupTable title="Clientes por nicho" rows={data.byNiche} note="Cliente convertido usa o nicho do lead vinculado." labelFor={(row) => reportGroupLabel('clients', 'niche', row.key)} />
        <GroupTable title="Clientes por cidade" rows={data.byCity} />
        <GroupTable title="Clientes por serviço" rows={data.byService} note="Contrato mais recente do cliente." />
      </div>
      <Card title="Histórico do período">
        {data.historyTruncated && <p role="status" className="text-xs text-muted">Histórico limitado aos 100 eventos mais recentes.</p>}
        {data.history.length === 0 ? <p className="text-sm text-muted">Nenhum evento no histórico do período.</p> : (
          <div className="overflow-x-auto">
            <table className="w-full border-collapse text-left text-sm">
              <thead><tr><th className="border-b border-line p-2">Quando</th><th className="border-b border-line p-2">Cliente</th><th className="border-b border-line p-2">Origem</th><th className="border-b border-line p-2">Evento</th></tr></thead>
              <tbody>{data.history.map((entry) => (
                <tr key={`${entry.source}-${entry.id}`}>
                  <td className="border-b border-line/60 p-2">{formatReportDateTime(entry.createdAt)}</td>
                  <td className="border-b border-line/60 p-2">{entry.clientName}</td>
                  <td className="border-b border-line/60 p-2">{sources[entry.source]}</td>
                  <td className="border-b border-line/60 p-2">{entry.type}: {entry.description}</td>
                </tr>
              ))}</tbody>
            </table>
          </div>
        )}
      </Card>
    </div>
  )
}

function AttentionTable({ items }: { items: ReportAttentionItem[] }) {
  return (
    <Card title="Projetos que exigem atenção">
      {items.length === 0 ? <p className="text-sm text-muted">Nenhum projeto exige atenção.</p> : (
        <ul className="flex flex-col gap-2">
          {items.map((item) => (
            <li key={item.projectId} className="rounded-xl border border-line px-3 py-2 text-sm">
              <div className="flex flex-wrap justify-between gap-2"><strong>{item.projectName}</strong><span>{item.clientName}</span></div>
              <p className="text-xs text-muted">{item.service} · {reportStatusLabel('projects', item.status)} · {item.reasons.join(', ')}</p>
              {item.dueDate && <p className="text-xs text-muted">Prazo: {formatReportDate(item.dueDate)}</p>}
            </li>
          ))}
        </ul>
      )}
    </Card>
  )
}

function Projects({ data }: { data: Extract<ReportData, { productivity: unknown }> }) {
  return (
    <div className="flex flex-col gap-5">
      <Metrics>
        <ReportMetric label="Total de projetos" value={count(data.total)} hint="Snapshot dos filtros; a taxa de conclusão usa a coorte criada no período" />
        <ReportMetric label="Atrasados" value={count(data.delayed)} hint="Prazo vencido sem conclusão/entrega/cancelamento" tone="danger" />
        <ReportMetric label="Prazo médio" value={data.averageDurationDays === null ? 'Sem amostra' : `${data.averageDurationDays.toLocaleString('pt-BR', { maximumFractionDigits: 1 })} dias`} />
        <ReportRateMetric label="Taxa de conclusão da coorte" rate={data.completionRate} />
        <ReportMetric label="Em revisão" value={count(data.attention.pendingReview)} />
        <ReportMetric label="Aguardando aprovação" value={count(data.attention.pendingApproval)} />
        <ReportMetric label="Tarefas vencidas" value={count(data.attention.overdueTasks)} />
        <ReportMetric label="Total em atenção" value={count(data.attention.total)} />
      </Metrics>
      <Charts data={data} />
      <div className="grid gap-5 lg:grid-cols-2">
        <GroupTable title="Projetos por status canônico" rows={data.byStatus} labelFor={(row) => reportGroupLabel('projects', 'status', row.key)} />
        <AttentionTable items={data.attention.items} />
      </div>
      {data.attention.truncated && <p role="status" className="text-xs text-muted">Lista de atenção limitada aos 50 projetos mais urgentes.</p>}
    </div>
  )
}

function Financial({ data }: { data: Extract<ReportData, { cashFlow: unknown }> }) {
  return (
    <div className="flex flex-col gap-5">
      <Metrics>
        <ReportMetric label="Contratado ativo" value={money(data.contractedActiveCents)} hint="Contratos não cancelados" />
        <ReportMetric label="Recebido líquido histórico" value={money(data.receivedHistoricalCents)} />
        <ReportMetric label="Pendente" value={money(data.pendingCents)} hint="Saldo ativo, nunca negativo" />
        <ReportMetric label="Recebimentos do período" value={money(data.periodReceiptsCents)} />
        <ReportMetric label="Estornos do período" value={money(data.periodRefundsCents)} />
        <ReportMetric label="Recebido líquido do período" value={money(data.periodNetReceiptsCents)} />
        <ReportMetric label="Despesas pagas do período" value={money(data.periodPaidExpensesCents)} />
        <ReportMetric label="Despesas pendentes" value={money(data.pendingExpensesCents)} />
        <ReportMetric label="Lucro realizado do período" value={money(data.periodProfitCents)} hint="Recebido líquido menos despesas pagas" tone="accent" />
        <ReportMetric label="Recebíveis vencidos" value={money(data.overdueCents)} tone="danger" />
        <ReportMetric label="Despesas vencidas" value={money(data.overdueExpensesCents)} tone="danger" />
      </Metrics>
      <Charts data={data} />
      <div className="grid gap-5 lg:grid-cols-2">
        <Card title="Despesas pagas por categoria">
          {data.categories.length === 0 ? <p className="text-sm text-muted">Nenhuma despesa paga no período.</p> : (
            <ul className="flex flex-col gap-2">{data.categories.map((item, index) => (
              <li key={`${item.categoryId ?? 'sem-categoria'}-${index}`} className="flex justify-between gap-3 border-b border-line/60 py-2 text-sm">
                <span>{item.name}</span><strong>{money(item.amountCents)}</strong>
              </li>
            ))}</ul>
          )}
        </Card>
        <Card title="Formas de pagamento">
          {data.paymentMethods.length === 0 ? <p className="text-sm text-muted">Nenhum recebimento ou estorno no período.</p> : (
            <ul className="flex flex-col gap-2">{data.paymentMethods.map((item) => (
              <li key={item.method} className="border-b border-line/60 py-2 text-sm">
                <div className="flex justify-between gap-3"><strong>{item.method}</strong><span>{money(item.receiptsCents)}</span></div>
                <p className="text-xs text-muted">Estornos: {money(item.refundsCents)}</p>
              </li>
            ))}</ul>
          )}
        </Card>
        <Receivables title="Parcelas e vencimentos em atraso" rows={data.overdue} />
        <Receivables title="Próximos vencimentos" rows={data.upcoming} />
      </div>
      {data.listsTruncated && <p role="status" className="text-xs text-muted">As listas de vencimentos estão limitadas a 50 registros cada; os totais permanecem completos.</p>}
    </div>
  )
}

function Consolidated({ data }: { data: Extract<ReportData, { crossBuckets: unknown }> }) {
  const totals = data.totals
  return (
    <div className="flex flex-col gap-5">
      <Metrics>
        <ReportMetric label="Leads" value={count(totals.leads)} />
        <ReportMetric label="Clientes" value={count(totals.clients)} />
        <ReportMetric label="Projetos" value={count(totals.projects)} />
        <ReportMetric label="Movimentos financeiros" value={count(totals.movements)} />
        <ReportMetric label="Recebimentos" value={money(totals.receiptsCents)} />
        <ReportMetric label="Estornos" value={money(totals.refundsCents)} />
        <ReportMetric label="Despesas pagas" value={money(totals.paidExpensesCents)} />
        <ReportMetric label="Líquido" value={money(totals.netCents)} tone="accent" />
        <ReportMetric label="Leads estimados" value={money(totals.leadEstimatedCents)} />
        <ReportMetric label="Leads negociados" value={money(totals.leadNegotiatedCents)} />
        <ReportMetric label="Leads contratados (snapshot)" value={money(totals.leadContractedSnapshotCents)} />
        <ReportMetric label="Contratos ativos" value={money(totals.contractContractedCents)} />
        <ReportMetric label="Projetos contratados" value={money(totals.projectContractedCents)} />
      </Metrics>
      <Charts data={data} />
      <div className="grid gap-5">
        <CrossTable title="Consolidado por período" rows={data.byPeriod} />
        <CrossTable title="Consolidado por nicho" rows={data.byNiche} />
        <CrossTable title="Consolidado por cidade" rows={data.byCity} />
        <CrossTable title="Consolidado por serviço" rows={data.byService} />
        <CrossTable title="Cruzamento período/nicho/cidade/serviço" rows={data.crossBuckets} />
      </div>
      {(data.crossBucketsTruncated || data.groupsTruncated) && (
        <p role="status" className="text-xs text-muted">Agrupamentos extensos estão limitados; os totais exatos permanecem acima. Use o CSV consolidado para o cruzamento completo, sujeito ao limite de 10.000 registros.</p>
      )}
    </div>
  )
}

export function ReportViewContent({ data }: { data: ReportData }) {
  if ('cohort' in data) return <Prospecting data={data} />
  if ('totalLeads' in data) return <Opportunities data={data} />
  if ('historyTruncated' in data) return <Clients data={data} />
  if ('productivity' in data) return <Projects data={data} />
  if ('cashFlow' in data) return <Financial data={data} />
  return <Consolidated data={data} />
}
