// @vitest-environment jsdom
import { cleanup, fireEvent, render, screen } from '@testing-library/react'
import { MemoryRouter, Route, Routes } from 'react-router-dom'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { ModulePlaceholderPage } from './ModulePlaceholderPage'

const modules = [
  {
    moduleKey: 'relatorios',
    title: 'Relatórios',
    stage: 'Etapa 3',
    description: 'Relatórios de conversão, nichos e desempenho serão entregues no plano incremental de finalização desta Etapa 3.',
    actionLabel: 'Ir para Financeiro',
    actionTo: '/financeiro',
  },
] as const

function renderModule() {
  return render(
    <MemoryRouter initialEntries={['/modulos/relatorios']}>
      <Routes>
        <Route path="/modulos/:moduleKey" element={<ModulePlaceholderPage moduleKey="relatorios" />} />
        <Route path="/financeiro" element={<h1>Módulo financeiro</h1>} />
      </Routes>
    </MemoryRouter>,
  )
}

let consoleError: ReturnType<typeof vi.spyOn>
let consoleWarn: ReturnType<typeof vi.spyOn>

beforeEach(() => {
  consoleError = vi.spyOn(console, 'error')
  consoleWarn = vi.spyOn(console, 'warn')
})

afterEach(() => {
  cleanup()
  expect(consoleError).not.toHaveBeenCalled()
  expect(consoleWarn).not.toHaveBeenCalled()
  consoleError.mockRestore()
  consoleWarn.mockRestore()
})

describe('ModulePlaceholderPage', () => {
  it.each(modules)('$title usa a chave $moduleKey, explica a $stage e possui o CTA correto', ({ title, stage, description, actionLabel, actionTo }) => {
    const { container } = renderModule()
    expect(screen.getByRole('heading', { level: 1, name: title })).toBeTruthy()
    expect(screen.getByRole('heading', { level: 3, name: `${title} — disponível na ${stage}` })).toBeTruthy()
    expect(screen.getByText(description)).toBeTruthy()
    const link = screen.getByRole('link', { name: actionLabel })
    expect(link.getAttribute('href')).toBe(actionTo)
    expect(link.classList.contains('inline-flex')).toBe(true)
    expect(link.classList.contains('h-10')).toBe(true)
    expect(link.classList.contains('rounded-xl')).toBe(true)
    expect(container.querySelectorAll('a button, a a, button a, a input, a select, a textarea')).toHaveLength(0)
  })

  it('somente Relatórios possui CTA para o módulo financeiro', async () => {
    renderModule()
    fireEvent.click(screen.getByRole('link', { name: 'Ir para Financeiro' }))
    expect(await screen.findByRole('heading', { name: 'Módulo financeiro' })).toBeTruthy()
  })
})
