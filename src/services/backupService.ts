// src/services/backupService.ts
import { requireSupabase, throwDbError } from '../lib/db'
import { BACKUP_LIMITS, type BackupDiagnostics, type BackupPackage, type RestorePreview, type RestoreResult } from '../types/backup'
import { BACKUP_TABLES, backupRpcBytes, createBackupArchive, createBackupPackage, emptyBackupTables, parseBackupArchive } from '../lib/backupFormat'

function objectData<T>(data: unknown, message: string): T {
  const value = Array.isArray(data) ? data[0] : data
  if (!value || typeof value !== 'object' || Array.isArray(value)) throw new Error(message)
  return value as T
}

async function ownerId(): Promise<string> {
  const { data, error } = await requireSupabase().auth.getUser()
  if (error) throw new Error('Não foi possível validar sua sessão. Entre novamente.')
  const id = data.user?.id
  if (!id) throw new Error('Sua sessão expirou. Entre novamente.')
  return id
}

async function activeTeamId(): Promise<string> {
  const { data, error } = await requireSupabase().rpc('current_user_team_id')
  throwDbError(error)
  if (typeof data !== 'string' || !data) throw new Error('Equipe não ativa: crie sua equipe ou aceite um convite.')
  return data
}

function checkPackageSize(pkg: BackupPackage): void {
  if (backupRpcBytes(pkg) > BACKUP_LIMITS.rpcBytes) {
    throw new Error('Pacote excede 4 MiB. Exporte um backup menor.')
  }
}

export async function exportSnapshot(writesPaused: boolean): Promise<BackupPackage> {
  // A confirmação é declarativa; o operador mantém pausadas todas as escritas externas.
  if (writesPaused !== true) {
    throw new Error('Pause as escritas antes de exportar. A coleta multi-query não é um snapshot transacional.')
  }
  const owner = await ownerId()
  const team = await activeTeamId()
  const client = requireSupabase()
  const tables = emptyBackupTables()
  const collectedAtByTable: Record<string, string> = {}
  const startedAt = new Date().toISOString()
  let totalRows = 0
  for (const definition of BACKUP_TABLES) {
    const rows: Array<Record<string, unknown>> = []
    for (let offset = 0; ; offset += 1000) {
      const { data, error } = await client.from(definition.table)
        .select(definition.columns.join(','))
        // Dados do CRM são da equipe; as configurações incluídas são só as de quem exporta.
        .eq(definition.key === 'owner_id' ? 'owner_id' : 'team_id', definition.key === 'owner_id' ? owner : team)
        .order(definition.key)
        .range(offset, offset + 999)
      throwDbError(error)
      const page = (data ?? []) as unknown as Array<Record<string, unknown>>
      rows.push(...page)
      totalRows += page.length
      if (totalRows > BACKUP_LIMITS.rows) throw new Error('Backup excede 50.000 linhas.')
      if (page.length < 1000) break
    }
    tables[definition.table] = rows
    collectedAtByTable[definition.table] = new Date().toISOString()
  }
  if (await activeTeamId() !== team) throw new Error('A equipe ativa mudou durante a coleta. Exporte novamente.')
  return createBackupPackage(tables, owner, startedAt, team, collectedAtByTable)
}

export async function exportBackup(writesPaused: boolean): Promise<Blob> {
  const pkg = await exportSnapshot(writesPaused)
  const bytes = await createBackupArchive(pkg)
  return new Blob([bytes.slice()], { type: 'application/zip' })
}

export async function importBackupFile(file: File): Promise<BackupPackage> {
  const owner = await ownerId()
  if (file.size > BACKUP_LIMITS.zipBytes) throw new Error('ZIP excede o limite de 25 MiB.')
  const bytes = new Uint8Array(await file.arrayBuffer())
  return parseBackupArchive(bytes, owner, await activeTeamId())
}

export async function previewRestore(pkg: BackupPackage): Promise<RestorePreview> {
  checkPackageSize(pkg)
  const { data, error } = await requireSupabase().rpc('preview_backup_restore', { p_package: pkg })
  throwDbError(error)
  const row = objectData<{
    preview_id: string; package_hash: string; can_restore: boolean;
    totals: RestorePreview['totals']; tables: Array<{ table: string; new: number; identical: number; conflict: number }>; issues: string[];
  }>(data, 'Prévia de restore inválida.')
  if (row.preview_id !== row.package_hash || !/^[0-9a-f]{64}$/.test(row.package_hash)
    || !Array.isArray(row.issues) || !Array.isArray(row.tables)) throw new Error('Prévia de restore inválida.')
  return {
    previewId: row.preview_id, packageHash: row.package_hash, canRestore: row.can_restore,
    totals: row.totals, tables: row.tables, issues: row.issues,
  }
}

export async function restoreBackup(pkg: BackupPackage, previewHash: string): Promise<RestoreResult> {
  checkPackageSize(pkg)
  if (!/^[0-9a-f]{64}$/.test(previewHash)) throw new Error('Hash de prévia inválido.')
  const { data, error } = await requireSupabase().rpc('restore_backup', {
    p_package: pkg, p_preview_hash: previewHash, p_confirmation: 'RESTAURAR',
  })
  throwDbError(error)
  const row = objectData<{ inserted: Record<string, number>; audit_event_id?: string | null }>(data, 'Resposta de restore inválida.')
  const auditEventId = row.audit_event_id
  if (!row.inserted || typeof row.inserted !== 'object' || Array.isArray(row.inserted)
    || (auditEventId !== undefined && auditEventId !== null
      && (typeof auditEventId !== 'string'
        || !/^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(auditEventId)))) {
    throw new Error('Resposta de restore inválida.')
  }
  return { inserted: row.inserted, auditEventId }
}

export async function getDiagnostics(): Promise<BackupDiagnostics> {
  await ownerId()
  const { data, error } = await requireSupabase().rpc('get_backup_diagnostics')
  throwDbError(error)
  const row = objectData<{
    generated_at: string; schema_version: number;
    checks: Array<{ code: string; severity: 'info' | 'warning' | 'critical'; count: number; sample_ids: string[] }>;
    limits: BackupDiagnostics['limits'];
  }>(data, 'Diagnóstico inválido.')
  if (!Array.isArray(row.checks) || !row.limits || row.checks.some((check) =>
    typeof check.code !== 'string' || !['info', 'warning', 'critical'].includes(check.severity)
    || !Number.isSafeInteger(check.count) || check.count < 0 || !Array.isArray(check.sample_ids)
    || check.sample_ids.some((id) => typeof id !== 'string')
    || !Object.values(row.limits).every((limit) => Number.isSafeInteger(limit) && limit > 0))) {
    throw new Error('Diagnóstico inválido.')
  }
  return {
    generatedAt: row.generated_at, schemaVersion: row.schema_version,
    checks: row.checks.map((check) => ({ code: check.code, severity: check.severity,
      count: check.count, sampleIds: check.sample_ids })),
    limits: row.limits,
  }
}
