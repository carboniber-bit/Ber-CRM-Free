// @vitest-environment jsdom
import { act, cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react'
import { createRoot, type Root } from 'react-dom/client'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import type { ReportFilterOptions } from '../../types/report'
import { ReportExportButton } from './ReportExportButton'
import { ReportFiltersBar } from './ReportFiltersBar'
import { ReportMetric, ReportRateMetric } from './ReportMetric'
import { ReportEmpty, ReportError, ReportLoading } from './ReportsPageStates'

const { exportReport } = vi.hoisted(() => ({ exportReport: vi.fn() }))
vi.mock('../../services/reportService', () => ({ exportReport }))
const emptyOptions: ReportFilterOptions = {
  cities: [], services: [], citiesTotal: 0, servicesTotal: 0,
  citiesTruncated: false, servicesTruncated: false,
}

const createUrlDescriptor = Object.getOwnPropertyDescriptor(URL, 'createObjectURL')
const revokeUrlDescriptor = Object.getOwnPropertyDescriptor(URL, 'revokeObjectURL')
let createObjectURL: ReturnType<typeof vi.fn>
let revokeObjectURL: ReturnType<typeof vi.fn>
let anchorClick: ReturnType<typeof vi.spyOn>
let consoleError: ReturnType<typeof vi.spyOn>
let consoleWarn: ReturnType<typeof vi.spyOn>

beforeEach(() => {
  exportReport.mockReset()
  createObjectURL = vi.fn(() => 'blob:relatorio')
  revokeObjectURL = vi.fn()
  Object.defineProperty(URL, 'createObjectURL', { configurable: true, value: createObjectURL })
  Object.defineProperty(URL, 'revokeObjectURL', { configurable: true, value: revokeObjectURL })
  anchorClick = vi.spyOn(HTMLAnchorElement.prototype, 'click').mockImplementation(() => {})
  consoleError = vi.spyOn(console, 'error')
  consoleWarn = vi.spyOn(console, 'warn')
})

afterEach(() => {
  cleanup()
  expect(consoleError).not.toHaveBeenCalled()
  expect(consoleWarn).not.toHaveBeenCalled()
  consoleError.mockRestore()
  consoleWarn.mockRestore()
  anchorClick.mockRestore()
  if (createUrlDescriptor) Object.defineProperty(URL, 'createObjectURL', createUrlDescriptor)
  else Reflect.deleteProperty(URL, 'createObjectURL')
  if (revokeUrlDescriptor) Object.defineProperty(URL, 'revokeObjectURL', revokeUrlDescriptor)
  else Reflect.deleteProperty(URL, 'revokeObjectURL')
})

describe('controles de relatórios', () => {
  it('desabilita status inaplicável e usa opções reais de cidade e serviço', () => {
    const onChange = vi.fn()
    render(
      <ReportFiltersBar
        view="financial"
        filters={{ period: 'today', status: 'active' }}
        options={{ cities: ['Santos'], services: ['Consultoria'], citiesTotal: 1, servicesTotal: 1, citiesTruncated: false, servicesTruncated: false }}
        onChange={onChange}
      />,
    )

    expect((screen.getByLabelText('Status') as HTMLSelectElement).disabled).toBe(true)
    expect((screen.getByLabelText('Status') as HTMLSelectElement).value).toBe('')
    expect(screen.getByRole('option', { name: 'Santos' })).toBeTruthy()
    expect(screen.getByRole('option', { name: 'Consultoria' })).toBeTruthy()
    fireEvent.change(screen.getByLabelText('Cidade'), { target: { value: 'Santos' } })
    expect(onChange).toHaveBeenCalledWith({ period: 'today', status: 'active', city: 'Santos' })
  })

  it('exibe totais e aviso quando cidades ou serviços são truncados', () => {
    render(<ReportFiltersBar view="clients" filters={{ period: 'today' }} options={{
      cities: ['Santos'], services: ['Site'], citiesTotal: 201, servicesTotal: 250,
      citiesTruncated: true, servicesTruncated: true,
    }} onChange={vi.fn()} />)
    expect(screen.getByText(/Cidades: 1 de 201; serviços: 1 de 250/)).toBeTruthy()
    expect(screen.getByRole('status').textContent).toContain('limitada a 200 valores')
  })

  it('mostra datas inicial e final somente no período personalizado', () => {
    const { rerender } = render(
      <ReportFiltersBar
        view="clients"
        filters={{ period: 'custom', startDate: '2026-11-20', endDate: '2026-11-26' }}
        options={emptyOptions}
        onChange={vi.fn()}
      />,
    )
    expect((screen.getByLabelText('Data inicial') as HTMLInputElement).value).toBe('2026-11-20')
    expect((screen.getByLabelText('Data final') as HTMLInputElement).value).toBe('2026-11-26')

    rerender(
      <ReportFiltersBar
        view="clients"
        filters={{ period: 'today' }}
        options={emptyOptions}
        onChange={vi.fn()}
      />,
    )
    expect(screen.queryByLabelText('Data inicial')).toBeNull()
    expect(screen.queryByLabelText('Data final')).toBeNull()
  })

  it('exibe rótulos pt-BR de nicho e status sem exibir códigos crus', () => {
    const { rerender } = render(
      <ReportFiltersBar view="prospecting" filters={{ period: 'today' }} options={emptyOptions} onChange={vi.fn()} />,
    )
    expect(screen.getByRole('option', { name: 'Barbearia' })).toBeTruthy()
    expect(screen.getByRole('option', { name: 'Contato realizado' })).toBeTruthy()
    expect(screen.queryByRole('option', { name: 'barbearia' })).toBeNull()
    expect(screen.queryByRole('option', { name: 'contato_realizado' })).toBeNull()

    rerender(<ReportFiltersBar view="projects" filters={{ period: 'today' }} options={emptyOptions} onChange={vi.fn()} />)
    expect(screen.getByRole('option', { name: 'Em desenvolvimento' })).toBeTruthy()
  })

  it('não conclui percentual sem amostra mínima e mantém a contagem', () => {
    const { rerender } = render(
      <ReportRateMetric label="Conversão" rate={{ numerator: 1, denominator: 4, value: 0.25, sufficient: false }} />,
    )
    expect(screen.getByText('Dados insuficientes para conclusão')).toBeTruthy()
    expect(screen.getByText('1 de 4 registros')).toBeTruthy()
    expect(screen.queryByText('25%')).toBeNull()

    rerender(<ReportRateMetric label="Conversão" rate={{ numerator: 1, denominator: 5, value: 0.2, sufficient: true }} />)
    expect(screen.getByText('20%')).toBeTruthy()
    expect(screen.queryByText('Dados insuficientes para conclusão')).toBeNull()

    rerender(<ReportRateMetric label="Conversão" rate={{ numerator: 0, denominator: 0, value: null, sufficient: false }} />)
    expect(screen.getByText('Sem base de cálculo')).toBeTruthy()
  })

  it('renderiza loading, vazio e erro com retry', () => {
    const onRetry = vi.fn()
    const { rerender } = render(<ReportLoading />)
    expect(screen.getByRole('status').textContent).toContain('Carregando relatório')

    rerender(<ReportEmpty title="Nenhum lead no período" description="Ajuste os filtros." />)
    expect(screen.getByRole('heading', { name: 'Nenhum lead no período' })).toBeTruthy()

    rerender(<ReportError message="Falha ao consultar." onRetry={onRetry} />)
    expect(screen.getByRole('alert').textContent).toContain('Falha ao consultar')
    fireEvent.click(screen.getByRole('button', { name: 'Tentar novamente' }))
    expect(onRetry).toHaveBeenCalledTimes(1)
  })

  it('mantém unidade monetária em centavos sem conversão flutuante', () => {
    render(<ReportMetric label="Recebido" value={123456} hint="Ledger financeiro" />)
    expect(screen.getByRole('group', { name: 'Recebido' }).textContent).toContain('1.234,56')
    expect(screen.getByText('Ledger financeiro')).toBeTruthy()
  })
})

describe('ReportExportButton', () => {
  it('oferece recebimentos e despesas no Financeiro e só baixa ao concluir', async () => {
    let resolve!: (file: { csv: string; fileName: string; total: number }) => void
    exportReport.mockImplementation((_module, _filters, onProgress) => {
      onProgress(1000, 2000)
      return new Promise((done) => { resolve = done })
    })
    render(<ReportExportButton view="financial" filters={{ period: 'today' }} />)

    expect(screen.getByRole('option', { name: 'Recebimentos e estornos' })).toBeTruthy()
    expect(screen.getByRole('option', { name: 'Despesas' })).toBeTruthy()
    fireEvent.click(screen.getByRole('button', { name: 'Exportar CSV' }))

    await waitFor(() => expect(screen.getByRole('status').textContent).toContain('1000 de 2000 registros'))
    expect((screen.getByRole('button', { name: 'Exportar CSV' }) as HTMLButtonElement).disabled).toBe(true)
    expect(anchorClick).not.toHaveBeenCalled()
    expect(createObjectURL).not.toHaveBeenCalled()

    await act(async () => {
      resolve({
        csv: '\uFEFFNome;Valor\r\nLead;1,00\r\n',
        fileName: 'ber-relatorio-receipts-2026-11-20-a-2026-11-26.csv', total: 1,
      })
    })
    expect(exportReport).toHaveBeenCalledWith('receipts', { period: 'today' }, expect.any(Function))
    expect(anchorClick).toHaveBeenCalledTimes(1)
    expect(createObjectURL).toHaveBeenCalledWith(expect.any(Blob))
    expect(revokeObjectURL).toHaveBeenCalledWith('blob:relatorio')
    expect(screen.getByRole('status').textContent).toContain('1 registro')
    expect((screen.getByRole('button', { name: 'Exportar CSV' }) as HTMLButtonElement).disabled).toBe(false)
  })

  it('descarta a exportação anterior quando qualquer filtro muda', async () => {
    let resolve!: (file: { csv: string; fileName: string; total: number }) => void
    exportReport.mockReturnValue(new Promise((done) => { resolve = done }))
    const { rerender } = render(<ReportExportButton view="prospecting" filters={{ period: 'today' }} />)
    fireEvent.click(screen.getByRole('button', { name: 'Exportar CSV' }))

    rerender(<ReportExportButton view="prospecting" filters={{ period: 'today', city: 'Santos' }} />)
    await act(async () => {
      resolve({ csv: 'conteudo', fileName: 'relatorio-antigo.csv', total: 1 })
    })

    expect(anchorClick).not.toHaveBeenCalled()
    expect(createObjectURL).not.toHaveBeenCalled()
    expect(screen.queryByText(/Download de/)).toBeNull()
    expect((screen.getByRole('button', { name: 'Exportar CSV' }) as HTMLButtonElement).disabled).toBe(false)
  })

  it('não cria Blob nem baixa parcial quando a exportação falha', async () => {
    exportReport.mockRejectedValue(new Error('Falha na segunda página.'))
    render(<ReportExportButton view="consolidated" filters={{ period: 'today' }} />)
    fireEvent.click(screen.getByRole('button', { name: 'Exportar CSV' }))

    await waitFor(() => expect(screen.getByRole('alert').textContent).toContain('Falha na segunda página'))
    expect(createObjectURL).not.toHaveBeenCalled()
    expect(anchorClick).not.toHaveBeenCalled()
    expect((screen.getByRole('button', { name: 'Exportar CSV' }) as HTMLButtonElement).disabled).toBe(false)
  })

  it('cancela a exportação antes do primeiro microtask após trocar o escopo', async () => {
    let resolve!: (file: { csv: string; fileName: string; total: number }) => void
    exportReport.mockReturnValue(new Promise((done) => { resolve = done }))
    const host = document.createElement('div')
    document.body.appendChild(host)
    const root: Root = createRoot(host)
    const previousActEnvironment = (globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT
    const Harness = ({ filters }: { filters: { period: 'today'; city?: string } }) => (
      <>
        <span data-testid="scope">{JSON.stringify(filters)}</span>
        <ReportExportButton view="prospecting" filters={filters} />
      </>
    )

    try {
      act(() => root.render(<Harness filters={{ period: 'today' }} />))
      act(() => host.querySelector('button')?.click())
      ;(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = false
      const mutated = new Promise<void>((done) => {
        const observer = new MutationObserver(() => { observer.disconnect(); done() })
        observer.observe(host, { childList: true, subtree: true, characterData: true })
        root.render(<Harness filters={{ period: 'today', city: 'Santos' }} />)
      })
      await mutated
      resolve({ csv: 'conteudo', fileName: 'relatorio-antigo.csv', total: 1 })
      await Promise.resolve()
      await Promise.resolve()
    } finally {
      ;(globalThis as { IS_REACT_ACT_ENVIRONMENT?: boolean }).IS_REACT_ACT_ENVIRONMENT = previousActEnvironment
      act(() => root.unmount())
      host.remove()
    }

    expect(anchorClick).not.toHaveBeenCalled()
    expect(createObjectURL).not.toHaveBeenCalled()
  })
})
