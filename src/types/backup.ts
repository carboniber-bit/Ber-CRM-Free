// src/types/backup.ts
export const BACKUP_LIMITS = {
  zipBytes: 25 * 1024 * 1024,
  uncompressedBytes: 50 * 1024 * 1024,
  files: 32,
  rows: 50_000,
  rpcBytes: 4 * 1024 * 1024,
  columns: 64,
  fieldBytes: 1024 * 1024,
} as const

export interface BackupFileManifest {
  name: string
  rows: number
  sha256: string
  columns: string[]
  /** Timestamp do fim da coleta desta tabela, não do pacote inteiro. */
  collectedAt: string
}

export interface BackupManifest {
  format: 'ber-crm-backup'
  version: 1
  createdAt: string
  ownerId: string
  /** Equipe cujos registros foram coletados; o pacote só é aceito nela. */
  teamId: string
  /** Coleta lógica multi-query; não é snapshot transacional do PostgreSQL. */
  snapshotMode: 'logical_multi_query'
  /** Afirmativa operacional do exportador após confirmação da pausa de escritas. */
  writesPaused: true
  files: BackupFileManifest[]
  totalRows: number
}

export interface BackupPackage {
  manifest: BackupManifest
  tables: Record<string, Array<Record<string, unknown>>>
  csvText: Record<string, string>
}

export interface RestorePreview {
  previewId: string
  packageHash: string
  canRestore: boolean
  totals: { new: number; identical: number; conflict: number }
  tables: Array<{ table: string; new: number; identical: number; conflict: number }>
  issues: string[]
}

export interface BackupDiagnosticCheck {
  code: string
  severity: 'info' | 'warning' | 'critical'
  count: number
  sampleIds: string[]
}

export interface BackupDiagnostics {
  generatedAt: string
  schemaVersion: number
  checks: BackupDiagnosticCheck[]
  limits: {
    rows: number
    zipBytes: number
    uncompressedBytes: number
    rpcBytes: number
    fieldBytes: number
    files: number
    columns: number
  }
}

export interface RestoreResult {
  inserted: Record<string, number>
  auditEventId?: string | null
}
