// @vitest-environment jsdom
import { cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'

const mocks = vi.hoisted(() => ({ listCategories: vi.fn(), createCategory: vi.fn(), archiveCategory: vi.fn() }))
vi.mock('../../services/expenseService', () => mocks)
import { CategoryManager } from './CategoryManager'

afterEach(cleanup)
describe('CategoryManager', () => {
  beforeEach(() => {
    Object.values(mocks).forEach((mock) => mock.mockReset())
    mocks.listCategories.mockResolvedValue([{ id: 'cat-1', owner_id: 'owner', name: 'Hospedagem', archived_at: null, created_at: '', updated_at: '' }])
  })

  it('cria categoria personalizada sem persistir sugestões automaticamente', async () => {
    mocks.createCategory.mockResolvedValue({ id: 'cat-2', owner_id: 'owner', name: 'Marketing', archived_at: null, created_at: '', updated_at: '' })
    render(<CategoryManager onChanged={vi.fn()} />)
    await screen.findByText('Hospedagem')
    fireEvent.change(screen.getByLabelText('Nova categoria'), { target: { value: 'Marketing' } })
    fireEvent.click(screen.getByRole('button', { name: 'Criar categoria' }))
    await waitFor(() => expect(mocks.createCategory).toHaveBeenCalledWith('Marketing'))
    expect(mocks.createCategory).toHaveBeenCalledTimes(1)
  })

  it('oferece nove sugestões e apenas preenche o nome sem persistir', async () => {
    render(<CategoryManager onChanged={vi.fn()} />)
    await screen.findByText('Hospedagem')
    for (const name of [
      'Hospedagem', 'Domínio', 'Ferramentas', 'Software', 'Marketing',
      'Publicidade', 'Serviços terceirizados', 'Equipamentos', 'Outros',
    ]) {
      expect(screen.getByRole('button', { name })).not.toBeNull()
    }
    expect(mocks.createCategory).not.toHaveBeenCalled()
    fireEvent.click(screen.getByRole('button', { name: 'Marketing' }))
    expect((screen.getByLabelText('Nova categoria') as HTMLInputElement).value).toBe('Marketing')
    expect(mocks.createCategory).not.toHaveBeenCalled()
  })

  it('arquiva em vez de excluir', async () => {
    mocks.archiveCategory.mockResolvedValue({ id: 'cat-1', archived_at: '2026-11-25T12:00:00Z' })
    render(<CategoryManager onChanged={vi.fn()} />)
    await screen.findByText('Hospedagem')
    fireEvent.click(screen.getByRole('button', { name: 'Arquivar Hospedagem' }))
    await waitFor(() => expect(mocks.archiveCategory).toHaveBeenCalledWith('cat-1'))
  })

  it('exige nome antes de criar uma categoria', async () => {
    render(<CategoryManager onChanged={vi.fn()} />)
    await screen.findByText('Hospedagem')
    fireEvent.click(screen.getByRole('button', { name: 'Criar categoria' }))
    expect((await screen.findByRole('alert')).textContent).toBe('Informe o nome da categoria.')
    expect(mocks.createCategory).not.toHaveBeenCalled()
  })

  it('preserva o nome e permite retry quando a criação falha', async () => {
    mocks.createCategory.mockRejectedValueOnce(new Error('Falha ao criar categoria')).mockResolvedValueOnce({ id: 'cat-2', owner_id: 'owner', name: 'Marketing', archived_at: null, created_at: '', updated_at: '' })
    const onChanged = vi.fn()
    render(<CategoryManager onChanged={onChanged} />)
    await screen.findByText('Hospedagem')
    fireEvent.change(screen.getByLabelText('Nova categoria'), { target: { value: 'Marketing' } })
    fireEvent.click(screen.getByRole('button', { name: 'Criar categoria' }))
    expect((await screen.findByRole('alert')).textContent).toBe('Falha ao criar categoria')
    expect((screen.getByLabelText('Nova categoria') as HTMLInputElement).value).toBe('Marketing')
    expect((screen.getByRole('button', { name: 'Criar categoria' }) as HTMLButtonElement).disabled).toBe(false)
    fireEvent.click(screen.getByRole('button', { name: 'Criar categoria' }))
    await waitFor(() => expect(mocks.createCategory).toHaveBeenCalledTimes(2))
    await waitFor(() => expect(onChanged).toHaveBeenCalledTimes(1))
  })
})
