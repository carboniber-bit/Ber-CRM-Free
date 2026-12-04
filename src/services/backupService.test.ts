// src/services/backupService.test.ts
import { beforeEach, describe, expect, it, vi } from 'vitest'

const { getUser, from, rpc } = vi.hoisted(() => ({ getUser: vi.fn(), from: vi.fn(), rpc: vi.fn() }))
vi.mock('../lib/db', () => ({
  requireSupabase: () => ({ auth: { getUser }, from, rpc }),
  throwDbError: (error: unknown) => { if (error) throw error },
}))

import { BACKUP_LIMITS, type BackupPackage } from '../types/backup'
import { BACKUP_TABLES, backupRpcBytes, createBackupPackage, emptyBackupTables } from '../lib/backupFormat'
import { exportBackup, exportSnapshot, previewRestore, restoreBackup, getDiagnostics } from './backupService'

const owner = '11111111-1111-4111-8111-111111111111'
const team = '99999999-9999-4999-8999-999999999999'
const createdAt = '2026-11-26T12:00:00.000Z'
const previewHash = 'a'.repeat(64)

function leadRow(): Record<string, unknown> {
  return {
    id: '22222222-2222-4222-8222-222222222222', owner_id: owner, name: 'Lead real de teste',
    responsible_name: null, niche: null, phone: null, whatsapp: null, email: null, cnpj: null,
    instagram: null, facebook: null, website: null, menu_url: null, catalog_url: null, maps_url: null,
    country: 'Brasil', state: null, city: null, district: null, address: null, zip_code: null,
    has_website: 'unverified', has_instagram: 'unverified', has_facebook: 'unverified',
    has_digital_menu: 'unverified', has_digital_catalog: 'unverified', has_landing_page: 'unverified',
    has_business_whatsapp: 'unverified', status: 'novo', offered_service: null, notes: null,
    source: null, next_contact_at: null, last_verified_at: null, estimated_value: '0.00',
    negotiated_value: '0.00', contracted_value: '0.00', received_value: '0.00', score: 0,
    priority: 'baixa', needs: [], score_reasons: [], created_at: createdAt, updated_at: createdAt,
  }
}

async function canonicalPackage(): Promise<BackupPackage> {
  return createBackupPackage(emptyBackupTables(), owner, createdAt, team)
}

beforeEach(() => {
  vi.clearAllMocks()
  getUser.mockResolvedValue({ data: { user: { id: owner } }, error: null })
  rpc.mockReset()
  rpc.mockImplementation((name: string) => Promise.resolve({ data: name === 'current_user_team_id' ? team : null, error: null }))
})

describe('backupService', () => {
  it('exporta em páginas, paginação por equipe e nunca seleciona profiles/auth', async () => {
    let currentTable = ''
    const range = vi.fn(() => Promise.resolve({
      data: currentTable === 'leads' && range.mock.calls.length === 1
        ? Array.from({ length: 1000 }, (_, index) => ({
          ...leadRow(), id: `22222222-2222-4222-8222-${String(index).padStart(12, '0')}`,
        }))
        : [], error: null,
    }))
    const query = { select: vi.fn(), eq: vi.fn(), order: vi.fn(), range }
    query.select.mockReturnValue(query)
    query.eq.mockReturnValue(query)
    query.order.mockReturnValue(query)
    from.mockImplementation((table: string) => { currentTable = table; return query })
    await expect(exportSnapshot(false)).rejects.toThrow('Pause as escritas')
    expect(from).not.toHaveBeenCalled()
    const pkg = await exportSnapshot(true)
    expect(pkg.manifest.snapshotMode).toBe('logical_multi_query')
    expect(pkg.manifest.writesPaused).toBe(true)
    expect(pkg.manifest.files.map((file) => file.name)).toEqual(BACKUP_TABLES.map((definition) => definition.file))
    expect(pkg.manifest.files.every((file) => typeof file.collectedAt === 'string'
      && !Number.isNaN(Date.parse(file.collectedAt)))).toBe(true)
    expect(pkg.tables.leads).toHaveLength(1000)
    const blob = await exportBackup(true)
    expect(blob.type).toBe('application/zip')
    await expect(exportBackup(false)).rejects.toThrow('Pause as escritas')
    expect(pkg.manifest.teamId).toBe(team)
    const filters = new Map(from.mock.calls.map(([table], index) => [table, query.eq.mock.calls[index]]))
    for (const definition of BACKUP_TABLES) {
      expect(filters.get(definition.table)).toEqual(
        definition.table === 'user_settings' ? ['owner_id', owner] : ['team_id', team])
    }
    expect(range).toHaveBeenNthCalledWith(1, 0, 999)
    expect(range).toHaveBeenNthCalledWith(2, 1000, 1999)
    expect(from.mock.calls.every(([table]) => table !== 'profiles' && table !== 'auth.users')).toBe(true)
    expect(query.select.mock.calls.every(([columns]) => !String(columns).includes('access_token'))).toBe(true)
  })

  it('envia manifest, tabelas e CSV canônicos à prévia e exige hash/confirmação no restore', async () => {
    const pkg = await canonicalPackage()
    expect(pkg.manifest.files.length).toBeGreaterThan(0)
    expect(pkg.csvText['leads.csv'].startsWith('\uFEFF')).toBe(true)
    rpc.mockResolvedValueOnce({ data: { preview_id: previewHash, package_hash: previewHash, can_restore: true,
      totals: { new: 1, identical: 0, conflict: 0 }, tables: [], issues: [] }, error: null })
    const preview = await previewRestore(pkg)
    expect(preview.canRestore).toBe(true)
    expect(preview.packageHash).toBe(previewHash)
    expect(rpc).toHaveBeenCalledWith('preview_backup_restore', { p_package: pkg })

    const auditEventId = '00000000-0000-4000-8000-000000000501'
    rpc.mockResolvedValueOnce({ data: { inserted: { leads: 1 }, audit_event_id: auditEventId }, error: null })
    await expect(restoreBackup(pkg, preview.packageHash)).resolves.toEqual({ inserted: { leads: 1 }, auditEventId })
    expect(rpc).toHaveBeenLastCalledWith('restore_backup', {
      p_package: pkg, p_preview_hash: previewHash, p_confirmation: 'RESTAURAR',
    })
  })

  it('aceita auditoria ausente ou nula e rejeita identificador inválido no restore', async () => {
    const pkg = await canonicalPackage()
    rpc.mockResolvedValueOnce({ data: { inserted: { leads: 0 } }, error: null })
    await expect(restoreBackup(pkg, previewHash)).resolves.toEqual({ inserted: { leads: 0 }, auditEventId: undefined })
    rpc.mockResolvedValueOnce({ data: { inserted: { leads: 0 }, audit_event_id: null }, error: null })
    await expect(restoreBackup(pkg, previewHash)).resolves.toEqual({ inserted: { leads: 0 }, auditEventId: null })
    rpc.mockResolvedValueOnce({ data: { inserted: { leads: 0 }, audit_event_id: 'identificador-invalido' }, error: null })
    await expect(restoreBackup(pkg, previewHash)).rejects.toThrow('Resposta de restore inválida.')
  })

  it('aplica 4 MiB ao payload RPC canônico exato e valida o hash da prévia', async () => {
    const pkg = await canonicalPackage()
    pkg.csvText['leads.csv'] = ''
    pkg.csvText['leads.csv'] = 'x'.repeat(BACKUP_LIMITS.rpcBytes - backupRpcBytes(pkg))
    expect(backupRpcBytes(pkg)).toBe(BACKUP_LIMITS.rpcBytes)
    rpc.mockResolvedValueOnce({ data: { preview_id: previewHash, package_hash: previewHash,
      can_restore: true, totals: { new: 0, identical: 0, conflict: 0 }, tables: [], issues: [] }, error: null })
    await expect(previewRestore(pkg)).resolves.toMatchObject({ packageHash: previewHash })
    pkg.csvText['leads.csv'] += 'x'
    expect(backupRpcBytes(pkg)).toBe(BACKUP_LIMITS.rpcBytes + 1)
    await expect(previewRestore(pkg)).rejects.toThrow('4 MiB')
    expect(rpc).toHaveBeenCalledTimes(1)
    await expect(restoreBackup(await canonicalPackage(), 'invalid')).rejects.toThrow('Hash de prévia inválido')
    expect(rpc).toHaveBeenCalledTimes(1)
  })

  it('recusa exportar sem equipe ativa ou se a equipe mudar durante a coleta', async () => {
    rpc.mockResolvedValueOnce({ data: null, error: null })
    await expect(exportSnapshot(true)).rejects.toThrow('Equipe não ativa')
    expect(from).not.toHaveBeenCalled()
    const query = { select: vi.fn(), eq: vi.fn(), order: vi.fn(), range: vi.fn() }
    query.select.mockReturnValue(query)
    query.eq.mockReturnValue(query)
    query.order.mockReturnValue(query)
    query.range.mockResolvedValue({ data: [], error: null })
    from.mockReturnValue(query)
    rpc.mockResolvedValueOnce({ data: team, error: null })
    rpc.mockResolvedValueOnce({ data: '88888888-8888-4888-8888-888888888888', error: null })
    await expect(exportSnapshot(true)).rejects.toThrow('A equipe ativa mudou')
  })

  it('converte diagnóstico snake_case e rejeita sessão ausente', async () => {
    const limits = { rows: 50_000, zipBytes: 1, uncompressedBytes: 1, rpcBytes: 1, fieldBytes: 1, files: 1, columns: 1 }
    rpc.mockResolvedValue({ data: { generated_at: 'now', schema_version: 3,
      checks: [{ code: 'orphan.leads', severity: 'critical', count: 1, sample_ids: ['22222222-2222-4222-8222-222222222222'] }],
      limits }, error: null })
    const result = await getDiagnostics()
    expect(result.generatedAt).toBe('now')
    expect(result.checks).toEqual([{ code: 'orphan.leads', severity: 'critical', count: 1,
      sampleIds: ['22222222-2222-4222-8222-222222222222'] }])
    expect(result.limits).toEqual(limits)
    getUser.mockResolvedValueOnce({ data: { user: null }, error: null })
    await expect(exportBackup(true)).rejects.toThrow('Sua sessão expirou')
  })
})
