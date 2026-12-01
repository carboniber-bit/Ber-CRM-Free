import { describe, expect, it } from 'vitest'
import { DUPLICATE_FIELD_LABELS, duplicateErrorMessage, parseDuplicateError } from './duplicate-checks'

describe('parseDuplicateError', () => {
  it('extrai campo, nome e autor da mensagem estruturada do trigger', () => {
    const parsed = parseDuplicateError(
      'Lead duplicado na equipe: phone já cadastrado como "Barbearia Norte" por Carlos.'
    )
    expect(parsed).toEqual({ field: 'phone', leadName: 'Barbearia Norte', ownerName: 'Carlos' })
  })

  it('traduz instagram e email para rótulos pt-BR', () => {
    expect(DUPLICATE_FIELD_LABELS.instagram).toBe('Instagram')
    expect(DUPLICATE_FIELD_LABELS.email).toBe('E-mail')
    expect(DUPLICATE_FIELD_LABELS.phone).toBe('Telefone ou WhatsApp')
  })

  it('retorna null quando a mensagem não é de duplicidade (não engole outros erros)', () => {
    expect(parseDuplicateError('Equipe não ativa: crie sua equipe ou aceite um convite.')).toBeNull()
    expect(parseDuplicateError(null)).toBeNull()
  })

  it('mantém (desconhecido) no parse e troca pelo rótulo amigável na mensagem', () => {
    const parsed = parseDuplicateError(
      'Lead duplicado na equipe: email já cadastrado como "clínica" por (desconhecido).'
    )
    expect(parsed?.ownerName).toBe('(desconhecido)')
    expect(duplicateErrorMessage(parsed!)).toContain('Autor anterior')
  })

  it('monta a mensagem final com campo, nome do lead e autor', () => {
    expect(duplicateErrorMessage({ field: 'instagram', leadName: 'Studio Pilates', ownerName: 'Ana' })).toBe(
      'Já existe um lead com este Instagram: "Studio Pilates" (cadastrado por Ana). ' +
        'Edite o registro existente em vez de criar um novo.'
    )
  })

  // Fix round 1 da Task 6 (I4): dois inserts simultâneos passam os dois no lookup do trigger e o
  // segundo morre no índice único. O 23505 cru não tem a frase do trigger nem o autor, então o
  // parse degrada para o sentinel de autor já existente em vez de devolver null e engolir o erro.
  it('reconhece o 23505 cru do índice de telefone e reusa o sentinel de autor', () => {
    const parsed = parseDuplicateError(
      'duplicate key value violates unique constraint "leads_team_phone_key"'
    )
    expect(parsed).toEqual({ field: 'phone', leadName: '', ownerName: '(desconhecido)' })
    expect(duplicateErrorMessage(parsed!)).toContain('na equipe')
    expect(duplicateErrorMessage(parsed!)).not.toContain('""')
  })

  it('reconhece o 23505 cru do índice de e-mail', () => {
    expect(parseDuplicateError('duplicate key value violates unique constraint "leads_team_email_key"')).toEqual({
      field: 'email',
      leadName: '',
      ownerName: '(desconhecido)',
    })
  })

  it('reconhece o 23505 cru do índice de Instagram mesmo com texto antes e depois', () => {
    expect(
      parseDuplicateError(
        'error: duplicate key value violates unique constraint "leads_team_instagram_key" ' +
          'Detail: Key (team_id, instagram_canonical)=(4d0..., studio) already exists.'
      )
    ).toEqual({ field: 'instagram', leadName: '', ownerName: '(desconhecido)' })
  })

  it('não casa 23505 de índice que não é de duplicidade de lead', () => {
    expect(parseDuplicateError('duplicate key value violates unique constraint "clients_team_cnpj_idx"')).toBeNull()
  })
})
