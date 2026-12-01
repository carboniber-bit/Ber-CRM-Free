// @vitest-environment jsdom
import { cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react'
import { MemoryRouter } from 'react-router-dom'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { TeamContext, type TeamContextValue } from '../components/teams/teamContext'
import { ToastContext } from '../hooks/useToast'
import { listLeads } from '../services/leadService'
import { FIRST_MEMBER_ID, SECOND_MEMBER_ID, teamValueFixture } from '../test/teamFixtures'
import { emptyLeadDraft, type Lead } from '../types/lead'
import { LeadsPage } from './LeadsPage'

vi.mock('../services/leadService', () => ({
  listLeads: vi.fn(),
  deleteLead: vi.fn(),
}))

// `CsvImportModal` consome `parseLeadsCsv` do mesmo módulo — daí o spread do `importOriginal` em vez de
// um mock fechado: só `leadsToCsv` é espiado.
const csvLeadsToCsv = vi.hoisted(() => vi.fn())
vi.mock('../lib/csv', async (importOriginal) => {
  const actual = await importOriginal<typeof import('../lib/csv')>()
  return { ...actual, leadsToCsv: csvLeadsToCsv }
})

const lead: Lead = {
  ...emptyLeadDraft(),
  id: '00000000-0000-0000-0000-000000000401',
  owner_id: FIRST_MEMBER_ID,
  name: 'Estabelecimento de teste',
  score: 50,
  priority: 'media',
  needs: [],
  score_reasons: [],
  next_contact_at: null,
  last_verified_at: null,
  created_at: '2026-11-25T12:00:00.000Z',
  updated_at: '2026-11-25T12:00:00.000Z',
}

function renderPage(value: TeamContextValue = teamValueFixture()) {
  return render(
    <ToastContext.Provider value={{ toast: vi.fn() }}>
      <TeamContext.Provider value={value}>
        <MemoryRouter>
          <LeadsPage />
        </MemoryRouter>
      </TeamContext.Provider>
    </ToastContext.Provider>,
  )
}

afterEach(cleanup)

const createUrlDescriptor = Object.getOwnPropertyDescriptor(URL, 'createObjectURL')
const revokeUrlDescriptor = Object.getOwnPropertyDescriptor(URL, 'revokeObjectURL')
let anchorClick: ReturnType<typeof vi.spyOn>
let downloadName = ''

afterEach(() => {
  anchorClick.mockRestore()
  if (createUrlDescriptor) Object.defineProperty(URL, 'createObjectURL', createUrlDescriptor)
  else Reflect.deleteProperty(URL, 'createObjectURL')
  if (revokeUrlDescriptor) Object.defineProperty(URL, 'revokeObjectURL', revokeUrlDescriptor)
  else Reflect.deleteProperty(URL, 'revokeObjectURL')
})

beforeEach(() => {
  vi.resetAllMocks()
  vi.mocked(listLeads).mockResolvedValue({ leads: [lead], total: 1 })
})

// O `vi.resetAllMocks()` do hook anterior limpa o `mockReturnValue` aplicado a `csvLeadsToCsv` aqui,
// então este hook precisa vir depois. O pin do texto do Blob, que depende desse valor, é o que
// quebra a suíte se a ordem dos dois hooks for invertida (sonda `c15-mut-P1-invert.log`).
beforeEach(() => {
  csvLeadsToCsv.mockReset().mockReturnValue('nome,criado_por\nEstabelecimento de teste,Bernardo')
  Object.defineProperty(URL, 'createObjectURL', { configurable: true, value: vi.fn(() => 'blob:leads') })
  Object.defineProperty(URL, 'revokeObjectURL', { configurable: true, value: vi.fn() })
  downloadName = ''
  anchorClick = vi.spyOn(HTMLAnchorElement.prototype, 'click').mockImplementation(function (this: HTMLAnchorElement) {
    downloadName = this.download
  })
})

describe('LeadsPage tabela responsiva', () => {
  it('mantém a rolagem horizontal da tabela sem o padding do Card', async () => {
    renderPage()

    const table = await screen.findByRole('table')
    const container = table.parentElement

    expect(container?.classList.contains('overflow-x-auto')).toBe(true)
    expect(container?.classList.contains('md:block')).toBe(true)
    expect(container?.classList.contains('p-5')).toBe(false)
  })

  it('mostra quem cadastrou cada lead', async () => {
    renderPage()
    await screen.findByRole('table')

    expect(screen.getByRole('columnheader', { name: 'Cadastrado por' })).toBeTruthy()
    expect(screen.getByRole('cell', { name: 'Bernardo' })).toBeTruthy()
  })

  it('aplica o filtro do autor escolhido', async () => {
    renderPage()
    const status = await screen.findByLabelText('Status')
    fireEvent.change(status, { target: { value: 'negociando' } })

    const select = await screen.findByLabelText('Cadastrado por')
    expect(screen.getByRole('option', { name: 'Bernardo' })).toBeTruthy()
    expect(screen.getByRole('option', { name: 'irmao@ber.dev' })).toBeTruthy()
    fireEvent.change(select, { target: { value: SECOND_MEMBER_ID } })

    await waitFor(() => expect(listLeads).toHaveBeenLastCalledWith(
      { status: 'negociando', ownerId: SECOND_MEMBER_ID }, 'created_desc', 0, 20,
    ))
  })

  it('não oferece o filtro de autor antes de existir equipe', async () => {
    const { container } = renderPage(teamValueFixture({ members: [] }))
    await screen.findByRole('table')

    expect(screen.queryByLabelText('Cadastrado por')).toBeNull()
    expect(screen.queryByRole('columnheader', { name: 'Cadastrado por' })).toBeNull()
    // Contar oito células não segurava nada: o número saía igual se a coluna do autor sumisse do
    // cabeçalho e continuasse no corpo, se duas colunas trocassem de lugar, ou se a linha perdesse
    // um dado e ganhasse outro. A ordem do cabeçalho e o conteúdo de cada célula é que são o assert.
    expect(screen.getAllByRole('columnheader').map((th) => th.textContent)).toEqual([
      'Estabelecimento', 'Nicho', 'Cidade', 'Status', 'Pontuação', 'Valor est.', 'Cadastro', 'Ações',
    ])
    const cells = screen.getAllByRole('cell')
    expect(cells).toHaveLength(8)
    expect(cells.map((cell) => cell.textContent?.replace(/\u00a0/g, ' ').trim())).toEqual([
      'Estabelecimento de teste', '—', '—', 'Novo', '50', 'R$ 0,00', '25/11/2026', '',
    ])
    expect(container.querySelector('.md\\:hidden')?.textContent).not.toContain('Autor anterior')
  })

  it('repete o autor no card da versão mobile', async () => {
    const { container } = renderPage()
    await screen.findByRole('table')

    // O `:` do prefixo responsivo do Tailwind precisa de escape: '.md:hidden' lança SyntaxError.
    expect(container.querySelector('.md\\:hidden')?.textContent).toContain('Bernardo')
  })

  it('exporta o CSV com o mapa de autores da equipe', async () => {
    renderPage()
    await screen.findByRole('table')

    fireEvent.click(screen.getByRole('button', { name: 'Exportar CSV' }))

    await waitFor(() => expect(csvLeadsToCsv).toHaveBeenCalledWith([lead], {
      [FIRST_MEMBER_ID]: 'Bernardo', [SECOND_MEMBER_ID]: 'irmao@ber.dev',
    }))
    await waitFor(() => expect(URL.createObjectURL).toHaveBeenCalledTimes(1))
    const [blobArg] = vi.mocked(URL.createObjectURL).mock.calls[0]
    expect(blobArg).toBeInstanceOf(Blob)
    const blob = blobArg as Blob
    expect(blob.type).toBe('text/csv;charset=utf-8')
    expect(await blob.text()).toContain('criado_por')
    expect(anchorClick).toHaveBeenCalledTimes(1)
    expect(downloadName).toBe('leads.csv')
    expect(URL.revokeObjectURL).toHaveBeenCalledWith('blob:leads')
  })
})
