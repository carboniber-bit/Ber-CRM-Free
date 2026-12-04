// src/lib/backupFormat.test.ts
import { describe, expect, it } from 'vitest'
import { strFromU8, strToU8, zipSync } from 'fflate'
import {
  BACKUP_LIMITS, BACKUP_TABLES, backupRpcBytes, backupUncompressedBytes,
  createBackupArchive, createBackupPackage, emptyBackupTables,
  parseBackupArchive, sha256Hex, toCsvCell, fromCsvCell,
} from './backupFormat'
import { protectCsvCell } from '../lib/csv'
import type { BackupPackage } from '../types/backup'

const OWNER = '11111111-1111-4111-8111-111111111111'
const TEAM = '99999999-9999-4999-8999-999999999999'

function tables() {
  const value = emptyBackupTables()
  value.leads = [{
    id: '22222222-2222-4222-8222-222222222222', owner_id: OWNER, name: '=COMANDO()',
    responsible_name: null, niche: null, phone: null, whatsapp: null, email: null, cnpj: null,
    instagram: null, facebook: null, website: null, menu_url: null, catalog_url: null,
    maps_url: 'https://www.google.com/maps/place/?q=placeid:ChIJ-exemplo',
    country: 'Brasil', state: null, city: null, district: null, address: null, zip_code: null,
    has_website: 'unverified', has_instagram: 'unverified', has_facebook: 'unverified',
    has_digital_menu: 'unverified', has_digital_catalog: 'unverified', has_landing_page: 'unverified',
    has_business_whatsapp: 'unverified', status: 'novo', offered_service: null, notes: 'linha 1\nlinha 2',
    source: null, next_contact_at: null, last_verified_at: null, estimated_value: '0.00',
    negotiated_value: '0.00', contracted_value: '0.00', received_value: '0.00', score: 0,
    priority: 'baixa', needs: [], score_reasons: [], created_at: '2026-11-26T00:00:00Z',
    updated_at: '2026-11-26T00:00:00Z',
  }]
  return value
}

function archiveEntries(pkg: BackupPackage): Record<string, Uint8Array> {
  return {
    ...Object.fromEntries(BACKUP_TABLES.map((definition) => [definition.file, strToU8(pkg.csvText[definition.file])])),
    'manifest.json': strToU8(JSON.stringify(pkg.manifest)),
  }
}

function forgeUncompressedSize(bytes: Uint8Array, fileName: string, size: number): Uint8Array {
  const forged = bytes.slice()
  const view = new DataView(forged.buffer)
  let end = forged.byteLength - 22
  while (end >= 0 && view.getUint32(end, true) !== 0x06054b50) end -= 1
  if (end < 0) throw new Error('Fixture ZIP inválida.')
  const count = view.getUint16(end + 10, true)
  let offset = view.getUint32(end + 16, true)
  for (let index = 0; index < count; index += 1) {
    const nameLength = view.getUint16(offset + 28, true)
    const extraLength = view.getUint16(offset + 30, true)
    const commentLength = view.getUint16(offset + 32, true)
    const name = strFromU8(forged.subarray(offset + 46, offset + 46 + nameLength))
    if (name === fileName) {
      const localOffset = view.getUint32(offset + 42, true)
      view.setUint32(offset + 24, size, true)
      view.setUint32(localOffset + 22, size, true)
      return forged
    }
    offset += 46 + nameLength + extraLength + commentLength
  }
  throw new Error('Arquivo não encontrado na fixture ZIP.')
}

describe('backupFormat', () => {
  it('faz round-trip com BOM, delimitador, null, JSON e proteção de fórmula', async () => {
    expect(toCsvCell('=cmd')).toBe("'=cmd")
    expect(fromCsvCell("'=cmd")).toBe('=cmd')
    expect(toCsvCell('  =cmd')).toBe("'  =cmd")
    expect(toCsvCell('\t=cmd')).toBe("'\t=cmd")
    expect(toCsvCell('\r=cmd')).toBe("'\r=cmd")
    expect(toCsvCell('\n=cmd')).toBe("'\n=cmd")
    expect(toCsvCell('  +cmd')).toBe("'  +cmd")
    expect(toCsvCell('\t@cmd')).toBe("'\t@cmd")
    expect(toCsvCell("'=cmd")).toBe("''=cmd")
    expect(toCsvCell('-1')).toBe("'-1")
    expect(toCsvCell('@cmd')).toBe("'@cmd")
    expect(toCsvCell('texto normal')).toBe('texto normal')
    expect(toCsvCell(null)).toBe('\\N')
    expect(fromCsvCell('\\N')).toBeNull()
    expect(toCsvCell('\\N')).toBe('\\\\N')
    expect(fromCsvCell('\\\\N')).toBe('\\N')
    expect(fromCsvCell('[]')).toBe('[]')
    expect(toCsvCell({ b: 2, a: ['á', null, 1e21] })).toBe('{"a":["á",null,1000000000000000000000],"b":2}')
    expect(fromCsvCell("''=cmd")).toBe("'=cmd")
    expect(fromCsvCell("'-1")).toBe('-1')
    expect(fromCsvCell("'texto normal")).toBe("'texto normal")
    expect(fromCsvCell("''texto normal")).toBe("'texto normal")
    for (const value of [
      '=cmd', '  =cmd', '\t=cmd', '\r=cmd', '\n=cmd', '  +cmd', '\t@cmd', "'=cmd", '-1', '@cmd', 'texto normal', '\\N',
    ]) {
      expect(fromCsvCell(toCsvCell(value))).toBe(value)
    }
    expect(toCsvCell('ab')).toBe(protectCsvCell('ab'))
    expect(fromCsvCell(protectCsvCell('ab'))).toBe('ab')
    expect(() => toCsvCell('x'.repeat(BACKUP_LIMITS.fieldBytes + 1))).toThrow('1 MiB')
    const maxProtected = `'=${'x'.repeat(BACKUP_LIMITS.fieldBytes - 1)}`
    expect(fromCsvCell(maxProtected)).toBe(`=${'x'.repeat(BACKUP_LIMITS.fieldBytes - 1)}`)
    expect(() => fromCsvCell(`'${'x'.repeat(BACKUP_LIMITS.fieldBytes)}`)).toThrow('1 MiB')

    const pkg = await createBackupPackage(tables(), OWNER, '2026-11-26T12:00:00.000Z', TEAM)
    expect(pkg.csvText['leads.csv']).toContain('Maps url')
    expect(pkg.csvText['leads.csv'].endsWith('\n')).toBe(true)
    expect(pkg.csvText['checks.csv'].endsWith('\n')).toBe(true)
    const bytes = await createBackupArchive(pkg)
    const parsed = await parseBackupArchive(bytes, OWNER, TEAM)
    expect(parsed.tables.leads[0].name).toBe('=COMANDO()')
    expect(parsed.tables.leads[0].notes).toBe('linha 1\nlinha 2')
    expect(parsed.tables.leads[0].needs).toEqual([])
    expect(parsed.tables.leads[0].maps_url).toBe('https://www.google.com/maps/place/?q=placeid:ChIJ-exemplo')
    expect(parsed.csvText).toEqual(pkg.csvText)
    expect(parsed.manifest.files).toHaveLength(BACKUP_TABLES.length)
    expect(parsed.manifest.totalRows).toBe(1)
  })

  it('preserva exatamente os vetores de proteção CSV do WP3', () => {
    const protectedCells: Array<[string, string]> = [
      ["'inicio", "''inicio"], ['=1+1', "'=1+1"], ['+1', "'+1"], ['-1', "'-1"],
      ['@SUM(A1)', "'@SUM(A1)"], ['\t=1', "'\t=1"], ['  =1', "'  =1"], ['\n=1', "'\n=1"],
      ['linha\nquebra', "'linha\nquebra"], ['\u001F', "'\u001F"], ['\u007F', "'\u007F"],
      ['\u00A0=1', "'\u00A0=1"], ['\u2003=1', "'\u2003=1"], ['\u2028=1', "'\u2028=1"],
      ['\u2029=1', "'\u2029=1"], ['\u3000=1', "'\u3000=1"], ['\uFEFF=1', "'\uFEFF=1"],
    ]
    for (const [input, expected] of protectedCells) {
      expect(toCsvCell(input)).toBe(expected)
      expect(toCsvCell(input)).toBe(protectCsvCell(input))
    }
    for (const input of ['', 'Maria', '\u0085=1', '\u009F', '\u200B=1']) {
      expect(toCsvCell(input)).toBe(input)
      expect(toCsvCell(input)).toBe(protectCsvCell(input))
    }
  })

  it('ordena uma cópia por bytes UTF-8 e rejeita chave ausente ou não textual', async () => {
    const input = emptyBackupTables()
    const base = tables().leads[0]
    input.leads = [
      { ...base, id: '\u{10000}', name: 'segundo' },
      { ...base, id: '\uE000', name: 'primeiro' },
    ]
    const originalIds = input.leads.map((row) => row.id)
    const pkg = await createBackupPackage(input, OWNER, '2026-11-26T12:00:00.000Z', TEAM)
    expect(input.leads.map((row) => row.id)).toEqual(originalIds)
    expect(pkg.csvText['leads.csv'].indexOf('"primeiro"')).toBeLessThan(pkg.csvText['leads.csv'].indexOf('"segundo"'))

    const absent = tables()
    absent.leads[0].id = undefined
    await expect(createBackupPackage(absent, OWNER, '2026-11-26T12:00:00.000Z', TEAM))
      .rejects.toThrow('Chave textual ausente')
    const nonTextual = tables()
    nonTextual.leads[0].id = 123
    await expect(createBackupPackage(nonTextual, OWNER, '2026-11-26T12:00:00.000Z', TEAM))
      .rejects.toThrow('Chave textual ausente')
  })

  it('rejeita CSV alterado sem recalcular o hash do manifesto', async () => {
    const pkg = await createBackupPackage(tables(), OWNER, '2026-11-26T12:00:00.000Z', TEAM)
    pkg.csvText['leads.csv'] = pkg.csvText['leads.csv'].replace("'=COMANDO()", "'=OUTRO()")
    await expect(parseBackupArchive(await createBackupArchive(pkg), OWNER, TEAM)).rejects.toThrow('Hash do arquivo')
  })

  it('rejeita manifest de outro proprietário e chave de credencial', async () => {
    await expect(parseBackupArchive(
      await createBackupArchive(await createBackupPackage(tables(), OWNER, '2026-11-26T12:00:00.000Z', TEAM)),
      '33333333-3333-4333-8333-333333333333', TEAM,
    )).rejects.toThrow('proprietário')

    const malicious = await createBackupPackage(tables(), OWNER, '2026-11-26T12:00:00.000Z', TEAM)
    malicious.manifest.files[0].columns = ['access_token']
    await expect(parseBackupArchive(zipSync(archiveEntries(malicious)), OWNER, TEAM)).rejects.toThrow('Colunas')
  })

  it('rejeita ZIP acima do limite e hash zerado', async () => {
    await expect(parseBackupArchive(new Uint8Array(BACKUP_LIMITS.zipBytes + 1), OWNER, TEAM))
      .rejects.toThrow('ZIP')

    const pkg = await createBackupPackage(tables(), OWNER, '2026-11-26T12:00:00.000Z', TEAM)
    pkg.manifest.files[0].sha256 = '0'.repeat(64)
    await expect(parseBackupArchive(zipSync(archiveEntries(pkg)), OWNER, TEAM)).rejects.toThrow('Hash')
  })

  it('limita a expansão real e rejeita tamanhos descompactados forjados', async () => {
    const pkg = await createBackupPackage(tables(), OWNER, '2026-11-26T12:00:00.000Z', TEAM)
    pkg.csvText['leads.csv'] = pkg.csvText['leads.csv'].replace('linha 1\nlinha 2', 'x'.repeat(BACKUP_LIMITS.uncompressedBytes))
    pkg.manifest.files.find((file) => file.name === 'leads.csv')!.sha256 =
      await sha256Hex(strToU8(pkg.csvText['leads.csv']))
    const bomb = zipSync(archiveEntries(pkg), { level: 6 })
    expect(bomb.byteLength).toBeLessThanOrEqual(BACKUP_LIMITS.zipBytes)
    await expect(parseBackupArchive(bomb, OWNER, TEAM)).rejects.toThrow('ZIP excede o limite descompactado')

    const forged = forgeUncompressedSize(bomb, 'leads.csv', 1)
    await expect(parseBackupArchive(forged, OWNER, TEAM)).rejects.toThrow('Tamanho descompactado divergente no ZIP')
  }, 30_000)

  it('rejeita arquivo ausente, ordem divergente e conteúdo não canônico mesmo com hash atualizado', async () => {
    const pkg = await createBackupPackage(tables(), OWNER, '2026-11-26T12:00:00.000Z', TEAM)
    const missing = archiveEntries(pkg)
    delete missing['checks.csv']
    await expect(parseBackupArchive(zipSync(missing), OWNER, TEAM)).rejects.toThrow('somente o manifesto')

    const leadId = String(pkg.tables.leads[0].id)
    pkg.tables.lead_digital_checks = [
      { id: '44444444-4444-4444-8444-444444444444', lead_id: leadId, owner_id: OWNER,
        item: 'instagram', verified: false, verified_at: null, created_at: '2026-11-26T00:00:00Z' },
      { id: '55555555-5555-4555-8555-555555555555', lead_id: leadId, owner_id: OWNER,
        item: 'website', verified: true, verified_at: '2026-11-26T01:00:00Z', created_at: '2026-11-26T00:00:00Z' },
    ]
    const ordered = await createBackupPackage(pkg.tables, OWNER, '2026-11-26T12:00:00.000Z', TEAM)
    const lines = ordered.csvText['checks.csv'].split('\n').filter((line, index) => index === 0 || line.length > 0)
    ordered.csvText['checks.csv'] = [lines[0], lines[2], lines[1]].join('\n') + '\n'
    ordered.manifest.files.find((file) => file.name === 'checks.csv')!.sha256 =
      await sha256Hex(strToU8(ordered.csvText['checks.csv']))
    await expect(parseBackupArchive(zipSync(archiveEntries(ordered)), OWNER, TEAM))
      .rejects.toThrow('Ordem ou conteúdo canônico')

    const noncanonical = await createBackupPackage(pkg.tables, OWNER, '2026-11-26T12:00:00.000Z', TEAM)
    noncanonical.csvText['leads.csv'] = noncanonical.csvText['leads.csv'].replace('\uFEFF"ID"', '\uFEFF" ID"')
    expect(noncanonical.csvText['leads.csv']).toContain('" ID"')
    noncanonical.manifest.files.find((file) => file.name === 'leads.csv')!.sha256 =
      await sha256Hex(strToU8(noncanonical.csvText['leads.csv']))
    await expect(parseBackupArchive(zipSync(archiveEntries(noncanonical)), OWNER, TEAM))
      .rejects.toThrow('Ordem ou conteúdo canônico')
  })

  it('aplica a métrica canônica de bytes no limite exato de 50 MiB descompactados', async () => {
    const pkg = await createBackupPackage(emptyBackupTables(), OWNER, '2026-11-26T12:00:00.000Z', TEAM)
    pkg.csvText['leads.csv'] = ''
    const padding = BACKUP_LIMITS.uncompressedBytes - backupUncompressedBytes(pkg.manifest, pkg.csvText)
    pkg.csvText['leads.csv'] = 'x'.repeat(padding)
    expect(backupUncompressedBytes(pkg.manifest, pkg.csvText)).toBe(BACKUP_LIMITS.uncompressedBytes)
    await expect(createBackupArchive(pkg)).resolves.toBeInstanceOf(Uint8Array)
    pkg.csvText['leads.csv'] += 'x'
    expect(backupUncompressedBytes(pkg.manifest, pkg.csvText)).toBe(BACKUP_LIMITS.uncompressedBytes + 1)
    await expect(createBackupArchive(pkg)).rejects.toThrow('50 MiB')
  }, 30_000)

  it('mede o pacote enviado à RPC em bytes UTF-8 do JSON canônico', async () => {
    const pkg = await createBackupPackage(emptyBackupTables(), OWNER, '2026-11-26T12:00:00.000Z', TEAM)
    const base = backupRpcBytes(pkg)
    pkg.csvText['leads.csv'] += 'á'
    expect(backupRpcBytes(pkg)).toBe(base + 2)
  })

  it('rejeita backup de outra equipe', async () => {
    const pkg = await createBackupPackage(emptyBackupTables(), OWNER, '2026-11-26T12:00:00.000Z', TEAM)
    await expect(parseBackupArchive(await createBackupArchive(pkg), OWNER, 'outra')).rejects.toThrow('outra equipe')
  })

  it('calcula SHA-256 hexadecimal', async () => {
    expect(await sha256Hex(strToU8('abc'))).toBe('ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad')
  })
})
