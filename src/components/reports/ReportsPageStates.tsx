import { AlertTriangle, BarChart3 } from 'lucide-react'
import { Button } from '../ui/Button'
import { Card } from '../ui/Card'
import { EmptyState } from '../ui/EmptyState'
import { Skeleton } from '../ui/Skeleton'
import { Spinner } from '../ui/Spinner'

export function ReportLoading() {
  return (
    <Card role="status">
      <div className="flex items-center gap-2 text-sm text-muted"><Spinner className="h-4 w-4" /> Carregando relatório…</div>
      <div className="mt-4 grid gap-3 sm:grid-cols-2 lg:grid-cols-3">
        {Array.from({ length: 6 }, (_, index) => <Skeleton key={index} className="h-24" />)}
      </div>
    </Card>
  )
}

export function ReportEmpty({ title, description }: { title: string; description: string }) {
  return <EmptyState icon={BarChart3} title={title} description={description} />
}

export function ReportError({ message, onRetry }: { message: string; onRetry: () => void }) {
  return (
    <Card className="border-danger/40" role="alert">
      <div className="flex items-start gap-3">
        <AlertTriangle className="mt-0.5 h-5 w-5 shrink-0 text-danger" />
        <div>
          <p className="text-sm text-danger">{message}</p>
          <Button variant="outline" className="mt-3" onClick={onRetry}>Tentar novamente</Button>
        </div>
      </div>
    </Card>
  )
}
