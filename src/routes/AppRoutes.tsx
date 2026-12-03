import { lazy, Suspense } from 'react'
import { Route, Routes } from 'react-router-dom'
import { AuthLayout } from '../layouts/AuthLayout'
import { AppLayout } from '../layouts/AppLayout'
import { ProtectedRoute } from './ProtectedRoute'
import { LoginPage } from '../pages/LoginPage'
import { DashboardPage } from '../pages/DashboardPage'
import { LeadsPage } from '../pages/LeadsPage'
import { OpportunitiesPage } from '../pages/OpportunitiesPage'
import { PipelinePage } from '../pages/PipelinePage'
import { LeadNewPage } from '../pages/LeadNewPage'
import { LeadDetailPage } from '../pages/LeadDetailPage'
import { LeadEditPage } from '../pages/LeadEditPage'
import { FollowUpsPage } from '../pages/FollowUpsPage'
import { StatusPage } from '../pages/StatusPage'
import { SettingsPage } from '../pages/SettingsPage'
import { ClientsPage } from '../pages/ClientsPage'
import { ClientNewPage } from '../pages/ClientNewPage'
import { ClientDetailPage } from '../pages/ClientDetailPage'
import { ProjectsPage } from '../pages/ProjectsPage'
import { ProjectNewPage } from '../pages/ProjectNewPage'
import { ProjectDetailPage } from '../pages/ProjectDetailPage'
import { FinancePage } from '../pages/FinancePage'
import { NotFoundPage } from '../pages/NotFoundPage'
import { TeamPage } from '../pages/TeamPage'
import { SignupPage } from '../pages/SignupPage'
import { TeamInvitationPage } from '../pages/TeamInvitationPage'
import { PreferencesProvider } from '../components/preferences/PreferencesProvider'

const ReportsPage = lazy(() => import('../pages/ReportsPage').then((module) => ({ default: module.ReportsPage })))

export function AppRoutes() {
  return (
    <Routes>
      <Route element={<AuthLayout />}>
        <Route path="/login" element={<LoginPage />} />
        <Route path="/criar-conta" element={<SignupPage />} />
        <Route path="/convite/:token" element={<TeamInvitationPage />} />
      </Route>
      <Route path="/status" element={<StatusPage />} />
      <Route element={<ProtectedRoute />}>
        <Route element={<PreferencesProvider><AppLayout /></PreferencesProvider>}>
          <Route path="/" element={<DashboardPage />} />
          <Route path="/leads" element={<LeadsPage />} />
          <Route path="/oportunidades" element={<OpportunitiesPage />} />
          <Route path="/pipeline" element={<PipelinePage />} />
          <Route path="/clientes" element={<ClientsPage />} />
          <Route path="/clientes/novo" element={<ClientNewPage />} />
          <Route path="/clientes/:id" element={<ClientDetailPage />} />
          <Route path="/projetos" element={<ProjectsPage />} />
          <Route path="/projetos/novo" element={<ProjectNewPage />} />
          <Route path="/projetos/:id" element={<ProjectDetailPage />} />
          <Route path="/financeiro" element={<FinancePage />} />
          <Route path="/relatorios" element={(
            <Suspense fallback={<div role="status" className="p-5 text-sm text-muted">Carregando relatórios…</div>}>
              <ReportsPage />
            </Suspense>
          )} />
          <Route path="/equipe" element={<TeamPage />} />
          <Route path="/configuracoes" element={<SettingsPage />} />
          <Route path="/followups" element={<FollowUpsPage />} />
          <Route path="/leads/novo" element={<LeadNewPage />} />
          <Route path="/leads/:id" element={<LeadDetailPage />} />
          <Route path="/leads/:id/editar" element={<LeadEditPage />} />
        </Route>
      </Route>
      <Route path="*" element={<NotFoundPage />} />
    </Routes>
  )
}
