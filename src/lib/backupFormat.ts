// src/lib/backupFormat.ts
import Papa from 'papaparse'
import { strFromU8, strToU8, Unzip, UnzipInflate, UnzipPassThrough, zipSync } from 'fflate'
import { BACKUP_LIMITS, type BackupManifest, type BackupPackage } from '../types/backup'
import { protectCsvCell } from '../lib/csv'

export { BACKUP_LIMITS }

// `strFromU8` descarta o BOM; o CSV do backup precisa preservá-lo para validar o conteúdo canônico.
function decodeCsv(bytes: Uint8Array): string {
  return new TextDecoder('utf-8', { ignoreBOM: true }).decode(bytes)
}

function concatBytes(chunks: Uint8Array[], size: number): Uint8Array {
  const result = new Uint8Array(size)
  let offset = 0
  for (const chunk of chunks) {
    result.set(chunk, offset)
    offset += chunk.byteLength
  }
  return result
}

export interface BackupTableDefinition {
  table: string
  file: string
  key: 'id' | 'owner_id'
  columns: readonly string[]
}

export const BACKUP_TABLES: readonly BackupTableDefinition[] = [
  { table: 'leads', file: 'leads.csv', key: 'id', columns: [
    'id','owner_id','name','responsible_name','niche','phone','whatsapp','email','cnpj','instagram','facebook','website','menu_url','catalog_url','maps_url',
    'country','state','city','district','address','zip_code','has_website','has_instagram','has_facebook','has_digital_menu','has_digital_catalog','has_landing_page','has_business_whatsapp',
    'status','offered_service','notes','source','next_contact_at','last_verified_at','estimated_value','negotiated_value','contracted_value','received_value','score','priority','needs','score_reasons','created_at','updated_at',
  ] },
  { table: 'lead_activities', file: 'lead_activities.csv', key: 'id', columns: ['id','lead_id','owner_id','type','description','user_id','created_at'] },
  { table: 'lead_followups', file: 'lead_followups.csv', key: 'id', columns: ['id','lead_id','owner_id','due_at','reason','note','status','completed_at','result','created_at','updated_at'] },
  { table: 'lead_digital_checks', file: 'checks.csv', key: 'id', columns: ['id','lead_id','owner_id','item','verified','verified_at','created_at'] },
  { table: 'clients', file: 'clients.csv', key: 'id', columns: [
    'id','owner_id','creation_key','name','responsible_name','phone','whatsapp','email','cnpj','website','instagram','address','city','district','zip_code','state','niche','status','source','converted_at','notes','archived_at','created_at','updated_at',
  ] },
  { table: 'lead_client_links', file: 'lead_client_links.csv', key: 'id', columns: ['id','owner_id','lead_id','client_id','converted_at','created_at'] },
  { table: 'contracts', file: 'contracts.csv', key: 'id', columns: ['id','owner_id','client_id','source_link_id','creation_key','service','total_value','contracted_at','due_date','payment_method','payment_terms','status','notes','cancelled_at','created_at','updated_at'] },
  { table: 'projects', file: 'projects.csv', key: 'id', columns: ['id','owner_id','client_id','contract_id','source_link_id','name','service','contracted_value','description','start_date','due_date','responsible_name','priority','status','completed_at','delivered_at','delivery_confirmed_at','delivery_url','files_url','final_notes','archived_at','created_at','updated_at'] },
  { table: 'client_activities', file: 'client_activities.csv', key: 'id', columns: ['id','owner_id','client_id','project_id','contract_id','type','description','metadata','created_by','created_at'] },
  { table: 'project_tasks', file: 'project_tasks.csv', key: 'id', columns: ['id','owner_id','project_id','title','description','status','responsible_name','start_date','due_date','priority','position','notes','completed_at','cancelled_at','category','created_at','updated_at'] },
  { table: 'project_revisions', file: 'project_revisions.csv', key: 'id', columns: ['id','owner_id','project_id','requested_at','description','responsible_name','status','completed_at','approved_at','notes','created_at','updated_at'] },
  { table: 'contract_installments', file: 'contract_installments.csv', key: 'id', columns: ['id','owner_id','contract_id','position','amount','due_date','notes','created_at','updated_at'] },
  { table: 'expense_categories', file: 'expense_categories.csv', key: 'id', columns: ['id','owner_id','name','archived_at','created_at','updated_at'] },
  { table: 'revenue_categories', file: 'revenue_categories.csv', key: 'id', columns: ['id','owner_id','name','archived_at','created_at','updated_at'] },
  { table: 'financial_payments', file: 'financial_payments.csv', key: 'id', columns: ['id','owner_id','contract_id','idempotency_key','related_payment_id','type','amount','received_at','payment_method','notes','revenue_category_id','created_by','created_at'] },
  { table: 'financial_payment_allocations', file: 'allocations.csv', key: 'id', columns: ['id','owner_id','contract_id','payment_id','installment_id','amount','created_at'] },
  { table: 'financial_expenses', file: 'expenses.csv', key: 'id', columns: ['id','owner_id','description','category_id','amount','expense_date','due_date','paid_at','payment_method','status','project_id','contract_id','notes','cancelled_at','created_at','updated_at'] },
  { table: 'user_settings', file: 'preferences.csv', key: 'owner_id', columns: ['owner_id','service_prices','whatsapp_template','preferences','created_at','updated_at'] },
]

const JSON_COLUMNS = new Set(['needs','score_reasons','metadata','service_prices','preferences'])

const HEADER_OVERRIDES: Record<string, string> = {
  id: 'ID', owner_id: 'Proprietário', lead_id: 'Lead', client_id: 'Cliente', project_id: 'Projeto',
  contract_id: 'Contrato', user_id: 'Usuário', created_by: 'Criado por', created_at: 'Criado em',
  updated_at: 'Atualizado em', name: 'Nome', responsible_name: 'Responsável', status: 'Status',
  notes: 'Notas', description: 'Descrição', type: 'Tipo', amount: 'Valor', total_value: 'Valor total',
  position: 'Posição', priority: 'Prioridade', category: 'Categoria', source: 'Origem',
  due_date: 'Vencimento', start_date: 'Início', phone: 'Telefone', whatsapp: 'WhatsApp', email: 'E-mail',
  cnpj: 'CNPJ', niche: 'Nicho', city: 'Cidade', state: 'Estado', district: 'Bairro', address: 'Endereço',
  zip_code: 'CEP', service: 'Serviço', payment_method: 'Forma de pagamento', preferences: 'Preferências',
  service_prices: 'Preços de serviço', whatsapp_template: 'Template do WhatsApp',
}

function headerFor(column: string): string {
  if (HEADER_OVERRIDES[column]) return HEADER_OVERRIDES[column]
  const words = column.split('_')
  return words.map((word, index) => index === 0
    ? word.charAt(0).toLocaleUpperCase('pt-BR') + word.slice(1)
    : word).join(' ')
}

function exactKeys(value: Record<string, unknown>, keys: readonly string[]): boolean {
  return Object.keys(value).length === keys.length && keys.every((key) => Object.hasOwn(value, key))
}

export function emptyBackupTables(): Record<string, Array<Record<string, unknown>>> {
  return Object.fromEntries(BACKUP_TABLES.map((definition) => [definition.table, []]))
}

function compareUtf8(left: string, right: string): number {
  const a = new TextEncoder().encode(left)
  const b = new TextEncoder().encode(right)
  for (let index = 0; index < Math.min(a.length, b.length); index += 1) {
    if (a[index] !== b[index]) return a[index] - b[index]
  }
  return a.length - b.length
}

function expandNumberExponent(text: string): string {
  const [coefficient, exponentText] = text.toLowerCase().split('e')
  if (exponentText === undefined) return text
  const exponent = Number(exponentText)
  const negative = coefficient.startsWith('-')
  const unsigned = negative ? coefficient.slice(1) : coefficient
  const [integer, fraction = ''] = unsigned.split('.')
  const digits = integer + fraction
  const decimalIndex = integer.length + exponent
  const expanded = decimalIndex <= 0
    ? `0.${'0'.repeat(-decimalIndex)}${digits}`
    : decimalIndex >= digits.length
      ? `${digits}${'0'.repeat(decimalIndex - digits.length)}`
      : `${digits.slice(0, decimalIndex)}.${digits.slice(decimalIndex)}`
  return negative ? `-${expanded}` : expanded
}

function canonicalJson(value: unknown): string {
  if (value === null) return 'null'
  if (Array.isArray(value)) return `[${value.map(canonicalJson).join(',')}]`
  if (typeof value === 'object') {
    const record = value as Record<string, unknown>
    return `{${Object.keys(record).sort(compareUtf8)
      .map((key) => `${JSON.stringify(key)}:${canonicalJson(record[key])}`).join(',')}}`
  }
  if (typeof value === 'number') {
    if (!Number.isFinite(value)) throw new Error('Número JSON não finito.')
    return expandNumberExponent(JSON.stringify(value))
  }
  if (typeof value === 'string' || typeof value === 'boolean') return JSON.stringify(value)
  throw new Error('Valor JSON não serializável.')
}

export function backupRpcBytes(pkg: BackupPackage): number {
  return new TextEncoder().encode(canonicalJson(pkg)).byteLength
}

export function backupUncompressedBytes(manifest: BackupManifest, csvText: Record<string, string>): number {
  const csvBytes = BACKUP_TABLES.reduce((total, definition) => {
    const text = csvText[definition.file]
    if (typeof text !== 'string') throw new Error(`CSV ausente em ${definition.file}.`)
    return total + new TextEncoder().encode(text).byteLength
  }, 0)
  return csvBytes + new TextEncoder().encode(canonicalJson(manifest)).byteLength
}

function assertFieldBytes(text: string): void {
  if (new TextEncoder().encode(text).byteLength > BACKUP_LIMITS.fieldBytes) {
    throw new Error('Campo textual excede 1 MiB.')
  }
}

export function toCsvCell(value: unknown): string {
  if (value === null || value === undefined) return '\\N'
  const text = typeof value === 'object'
    ? canonicalJson(value)
    : typeof value === 'number'
      ? Number.isFinite(value) ? expandNumberExponent(JSON.stringify(value)) : (() => { throw new Error('Número não finito.') })()
      : typeof value === 'string' || typeof value === 'boolean' ? String(value) : (() => { throw new Error('Valor CSV não serializável.') })()
  assertFieldBytes(text)
  if (text === '\\N') return '\\\\N'
  return protectCsvCell(text)
}

export function fromCsvCell(value: string): unknown {
  if (value === '\\N') return null
  if (value === '\\\\N') return '\\N'
  // Remove somente o apóstrofo que a política canônica de proteção adicionaria.
  const textoRestante = value.startsWith("'") ? value.slice(1) : value
  const decoded = textoRestante !== value && protectCsvCell(textoRestante) !== textoRestante
    ? textoRestante
    : value
  assertFieldBytes(decoded)
  return decoded
}

export async function sha256Hex(bytes: Uint8Array): Promise<string> {
  const copy = bytes.slice()
  const digest = await globalThis.crypto.subtle.digest('SHA-256', copy)
  return Array.from(new Uint8Array(digest)).map((byte) => byte.toString(16).padStart(2, '0')).join('')
}

function encodeCsv(definition: BackupTableDefinition, rows: Array<Record<string, unknown>>): { text: string; bytes: Uint8Array } {
  const ordered = rows.map((row) => {
    if (!exactKeys(row, definition.columns)) throw new Error(`Colunas inválidas em ${definition.file}.`)
    if (typeof row[definition.key] !== 'string') throw new Error(`Chave textual ausente em ${definition.file}.`)
    return row
  }).sort((left, right) => compareUtf8(left[definition.key] as string, right[definition.key] as string))
  const data = ordered.map((row) => definition.columns.map((column) => toCsvCell(row[column])))
  const csv = Papa.unparse({
    fields: definition.columns.map(headerFor), data,
  }, { delimiter: ';', quotes: true, quoteChar: '"', escapeChar: '"', newline: '\n', header: true })
  const text = `\uFEFF${csv}\n`
  return { text, bytes: strToU8(text) }
}

function zipDirectory(bytes: Uint8Array): Array<{ name: string; size: number }> {
  if (bytes.byteLength < 22) throw new Error('ZIP inválido.')
  let end = -1
  for (let index = bytes.length - 22; index >= Math.max(0, bytes.length - 65_557); index -= 1) {
    if (bytes[index] === 0x50 && bytes[index + 1] === 0x4b && bytes[index + 2] === 0x05 && bytes[index + 3] === 0x06) {
      end = index
      break
    }
  }
  if (end < 0 || bytes.length - (end + 22) !== viewUint16(bytes, end + 20)) throw new Error('ZIP inválido.')
  const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength)
  const count = view.getUint16(end + 10, true)
  const centralSize = view.getUint32(end + 12, true)
  let offset = view.getUint32(end + 16, true)
  if (count === 0xffff || offset === 0xffffffff || centralSize === 0xffffffff) throw new Error('ZIP64 não é suportado.')
  if (view.getUint16(end + 4, true) !== 0 || view.getUint16(end + 6, true) !== 0
    || view.getUint16(end + 8, true) !== count || offset + centralSize !== end) {
    throw new Error('Diretório ZIP inválido ou multi-volume.')
  }
  if (count > BACKUP_LIMITS.files) throw new Error('ZIP excede o limite de arquivos.')
  const result: Array<{ name: string; size: number }> = []
  const names = new Set<string>()
  let total = 0
  for (let index = 0; index < count; index += 1) {
    if (offset + 46 > end || bytes[offset] !== 0x50 || bytes[offset + 1] !== 0x4b
      || bytes[offset + 2] !== 0x01 || bytes[offset + 3] !== 0x02) {
      throw new Error('Diretório ZIP inválido.')
    }
    const flags = view.getUint16(offset + 8, true)
    const method = view.getUint16(offset + 10, true)
    const crc = view.getUint32(offset + 16, true)
    const compressedSize = view.getUint32(offset + 20, true)
    const size = view.getUint32(offset + 24, true)
    const localOffset = view.getUint32(offset + 42, true)
    const nameLength = view.getUint16(offset + 28, true)
    const extraLength = view.getUint16(offset + 30, true)
    const commentLength = view.getUint16(offset + 32, true)
    const recordEnd = offset + 46 + nameLength + extraLength + commentLength
    if (recordEnd > end || compressedSize === 0xffffffff || size === 0xffffffff
      || (flags & 0x0009) !== 0 || (method !== 0 && method !== 8)) {
      throw new Error('Entrada ZIP não suportada.')
    }
    const name = strFromU8(bytes.subarray(offset + 46, offset + 46 + nameLength))
    if (names.has(name)) throw new Error(`Entrada duplicada no ZIP: ${name}.`)
    if (localOffset + 30 > offset || bytes[localOffset] !== 0x50 || bytes[localOffset + 1] !== 0x4b
      || bytes[localOffset + 2] !== 0x03 || bytes[localOffset + 3] !== 0x04
      || view.getUint16(localOffset + 6, true) !== flags || view.getUint16(localOffset + 8, true) !== method
      || view.getUint32(localOffset + 14, true) !== crc || view.getUint32(localOffset + 18, true) !== compressedSize
      || view.getUint32(localOffset + 22, true) !== size) {
      throw new Error('Cabeçalho local e central divergentes no ZIP.')
    }
    const localNameLength = view.getUint16(localOffset + 26, true)
    const localExtraLength = view.getUint16(localOffset + 28, true)
    if (localOffset + 30 + localNameLength + localExtraLength + compressedSize > offset
      || strFromU8(bytes.subarray(localOffset + 30, localOffset + 30 + localNameLength)) !== name) {
      throw new Error('Cabeçalho local e central divergentes no ZIP.')
    }
    names.add(name)
    total += size
    if (total > BACKUP_LIMITS.uncompressedBytes) throw new Error('ZIP excede o limite descompactado.')
    result.push({ name, size })
    offset = recordEnd
  }
  if (offset !== end) throw new Error('Diretório ZIP inválido.')
  return result
}

function viewUint16(bytes: Uint8Array, offset: number): number {
  return bytes[offset] | (bytes[offset + 1] << 8)
}

function unzipBounded(bytes: Uint8Array, directory: Array<{ name: string; size: number }>): Record<string, Uint8Array> {
  const declared = new Map(directory.map((entry) => [entry.name, entry]))
  const entries: Record<string, Uint8Array> = {}
  const seen = new Set<string>()
  let completed = 0
  let totalActual = 0
  const unzipper = new Unzip((file) => {
    const expected = declared.get(file.name)
    if (!expected || seen.has(file.name)) throw new Error('Entrada ZIP inválida ou duplicada.')
    seen.add(file.name)
    if (file.originalSize !== undefined && file.originalSize !== expected.size) {
      throw new Error('Tamanho descompactado divergente no ZIP.')
    }
    const chunks: Uint8Array[] = []
    let fileSize = 0
    file.ondata = (error, chunk, final) => {
      if (error) throw error
      const nextSize = fileSize + chunk.byteLength
      if (nextSize > expected.size || totalActual + chunk.byteLength > BACKUP_LIMITS.uncompressedBytes) {
        throw new Error(nextSize > expected.size
          ? 'Tamanho descompactado divergente no ZIP.'
          : 'ZIP excede o limite descompactado.')
      }
      fileSize = nextSize
      totalActual += chunk.byteLength
      chunks.push(chunk)
      if (final) {
        if (fileSize !== expected.size) throw new Error('Tamanho descompactado divergente no ZIP.')
        entries[file.name] = concatBytes(chunks, fileSize)
        completed += 1
      }
    }
    file.start()
  })
  unzipper.register(UnzipInflate)
  unzipper.register(UnzipPassThrough)
  for (let offset = 0; offset < bytes.byteLength; offset += 1024) {
    unzipper.push(bytes.subarray(offset, Math.min(offset + 1024, bytes.byteLength)), offset + 1024 >= bytes.byteLength)
  }
  if (seen.size !== directory.length || completed !== directory.length) throw new Error('ZIP inválido ou incompleto.')
  return entries
}

export async function createBackupPackage(
  tables: Record<string, Array<Record<string, unknown>>>,
  ownerId: string,
  createdAt: string,
  teamId: string,
  collectedAtByTable: Record<string, string> = Object.fromEntries(
    BACKUP_TABLES.map((definition) => [definition.table, createdAt]),
  ),
): Promise<BackupPackage> {
  if (Number.isNaN(Date.parse(createdAt))) throw new Error('Timestamp inicial inválido.')
  const files: BackupManifest['files'] = []
  const csvText: Record<string, string> = {}
  let totalRows = 0
  for (const definition of BACKUP_TABLES) {
    const rows = tables[definition.table] ?? []
    if (rows.length > BACKUP_LIMITS.rows) throw new Error('Backup excede o limite de linhas.')
    totalRows += rows.length
    if (totalRows > BACKUP_LIMITS.rows) throw new Error('Backup excede o limite de linhas.')
    const encoded = encodeCsv(definition, rows)
    const collectedAt = collectedAtByTable[definition.table] ?? createdAt
    if (Number.isNaN(Date.parse(collectedAt))) throw new Error(`Timestamp inválido para ${definition.table}.`)
    files.push({ name: definition.file, rows: rows.length, sha256: await sha256Hex(encoded.bytes), columns: [...definition.columns], collectedAt })
    csvText[definition.file] = encoded.text
  }
  const manifest: BackupManifest = {
    format: 'ber-crm-backup', version: 1, createdAt, ownerId, teamId,
    snapshotMode: 'logical_multi_query', writesPaused: true, files, totalRows,
  }
  if (backupUncompressedBytes(manifest, csvText) > BACKUP_LIMITS.uncompressedBytes) {
    throw new Error('Backup excede o limite descompactado de 50 MiB.')
  }
  return { manifest, tables, csvText }
}

export async function createBackupArchive(pkg: BackupPackage): Promise<Uint8Array> {
  const entries = Object.fromEntries(BACKUP_TABLES.map((definition) => [definition.file, strToU8(pkg.csvText[definition.file])]))
  entries['manifest.json'] = strToU8(canonicalJson(pkg.manifest))
  if (backupUncompressedBytes(pkg.manifest, pkg.csvText) > BACKUP_LIMITS.uncompressedBytes) {
    throw new Error('Backup excede o limite descompactado de 50 MiB.')
  }
  const result = zipSync(entries, { level: 6 })
  if (result.byteLength > BACKUP_LIMITS.zipBytes) throw new Error('ZIP excede o limite de 25 MiB.')
  return result
}

function parseCsv(bytes: Uint8Array, definition: BackupTableDefinition): Array<Record<string, unknown>> {
  const text = decodeCsv(bytes)
  if (!text.startsWith('\uFEFF')) throw new Error(`BOM ausente em ${definition.file}.`)
  const parsed = Papa.parse(text.slice(1), {
    delimiter: ';', header: true, skipEmptyLines: 'greedy', transformHeader: (header) => header.trim(),
  })
  if (parsed.errors.length > 0) throw new Error(`CSV inválido em ${definition.file}.`)
  const headers = definition.columns.map(headerFor)
  if (!Array.isArray(parsed.meta.fields) || parsed.meta.fields.length !== headers.length
    || parsed.meta.fields.some((field, index) => field !== headers[index])) {
    throw new Error(`Colunas inválidas em ${definition.file}.`)
  }
  return parsed.data.map((raw) => {
    const values = raw as Record<string, string>
    const row: Record<string, unknown> = {}
    for (let index = 0; index < definition.columns.length; index += 1) {
      const column = definition.columns[index]
      const value = fromCsvCell(values[headers[index]])
      try {
        row[column] = JSON_COLUMNS.has(column) && value !== null ? JSON.parse(String(value)) : value
      } catch {
        throw new Error(`JSON inválido em ${definition.file}, coluna ${column}.`)
      }
    }
    return row
  })
}

export async function parseBackupArchive(bytes: Uint8Array, expectedOwnerId: string, expectedTeamId: string): Promise<BackupPackage> {
  if (bytes.byteLength > BACKUP_LIMITS.zipBytes) throw new Error('ZIP excede o limite de 25 MiB.')
  const directory = zipDirectory(bytes)
  const expectedNames = new Set(['manifest.json', ...BACKUP_TABLES.map((definition) => definition.file)])
  if (directory.some((entry) => !expectedNames.has(entry.name)) || directory.length !== expectedNames.size) {
    throw new Error('O ZIP deve conter somente o manifesto e os CSV allowlisted.')
  }
  const entries = unzipBounded(bytes, directory)
  const manifest = JSON.parse(strFromU8(entries['manifest.json'])) as BackupManifest
  if (manifest.format !== 'ber-crm-backup' || manifest.version !== 1
    || manifest.snapshotMode !== 'logical_multi_query' || manifest.writesPaused !== true
    || Number.isNaN(Date.parse(manifest.createdAt))
    || manifest.ownerId !== expectedOwnerId || !Number.isSafeInteger(manifest.totalRows)
    || manifest.totalRows < 0 || manifest.totalRows > BACKUP_LIMITS.rows
    || !Array.isArray(manifest.files) || manifest.files.length !== BACKUP_TABLES.length) {
    throw new Error('Manifesto inválido ou de outro proprietário.')
  }
  if (manifest.teamId !== expectedTeamId) throw new Error('Este backup é de outra equipe.')
  const tables = emptyBackupTables()
  const csvText: Record<string, string> = {}
  const seen = new Set<string>()
  let totalRows = 0
  for (const [index, file] of manifest.files.entries()) {
    const definition = BACKUP_TABLES[index]
    if (!definition || file.name !== definition.file || seen.has(file.name) || file.rows !== Math.trunc(file.rows) || file.rows < 0
      || typeof file.collectedAt !== 'string' || Number.isNaN(Date.parse(file.collectedAt))
      || !Array.isArray(file.columns) || file.columns.length !== definition.columns.length
      || file.columns.some((column, index) => column !== definition.columns[index])) {
      throw new Error(`Colunas ou metadados inválidos em ${file.name}.`)
    }
    if (typeof file.sha256 !== 'string' || file.sha256 === '0'.repeat(64) || !/^[0-9a-f]{64}$/.test(file.sha256)) {
      throw new Error(`Hash inválido no manifesto para ${file.name}.`)
    }
    seen.add(file.name)
    const csv = entries[file.name]
    if (!csv) throw new Error(`Arquivo ausente: ${file.name}.`)
    if (await sha256Hex(csv) !== file.sha256) throw new Error(`Hash do arquivo ${file.name} não confere.`)
    const text = decodeCsv(csv)
    const rows = parseCsv(csv, definition)
    if (rows.length !== file.rows) throw new Error(`Contagem de linhas inválida em ${file.name}.`)
    if (encodeCsv(definition, rows).text !== text) throw new Error(`Ordem ou conteúdo canônico divergente em ${file.name}.`)
    totalRows += rows.length
    tables[definition.table] = rows
    csvText[file.name] = text
  }
  if (totalRows !== manifest.totalRows || totalRows > BACKUP_LIMITS.rows) throw new Error('Limite total de linhas excedido.')
  return { manifest, tables, csvText }
}
