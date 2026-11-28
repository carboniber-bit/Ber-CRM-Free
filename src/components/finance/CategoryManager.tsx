import { useEffect, useState } from 'react'
import { archiveCategory, createCategory, listCategories } from '../../services/expenseService'
import type { ExpenseCategory } from '../../types/finance'

export interface CategoryManagerProps { onChanged: () => void | Promise<void> }
const CATEGORY_SUGGESTIONS = [
  'Hospedagem', 'Domínio', 'Ferramentas', 'Software', 'Marketing',
  'Publicidade', 'Serviços terceirizados', 'Equipamentos', 'Outros',
]
const fieldClass = 'w-full rounded-lg border border-line bg-elevated px-3 py-2 text-sm text-ink'

export function CategoryManager({ onChanged }: CategoryManagerProps) {
  const [categories, setCategories] = useState<ExpenseCategory[]>([])
  const [name, setName] = useState('')
  const [loading, setLoading] = useState(true)
  const [saving, setSaving] = useState(false)
  const [error, setError] = useState('')
  async function load() {
    setLoading(true)
    try { setCategories(await listCategories(true)); setError('') }
    catch (cause) { setError(cause instanceof Error ? cause.message : 'Não foi possível carregar as categorias.') }
    finally { setLoading(false) }
  }
  useEffect(() => { void load() }, [])
  async function create() {
    if (!name.trim()) { setError('Informe o nome da categoria.'); return }
    setSaving(true); setError('')
    try { await createCategory(name); setName(''); await load(); await onChanged() }
    catch (cause) { setError(cause instanceof Error ? cause.message : 'Não foi possível criar a categoria.') }
    finally { setSaving(false) }
  }
  async function archive(category: ExpenseCategory) {
    setSaving(true); setError('')
    try { await archiveCategory(category.id); await load(); await onChanged() }
    catch (cause) { setError(cause instanceof Error ? cause.message : 'Não foi possível arquivar a categoria.') }
    finally { setSaving(false) }
  }
  return <section aria-label="Categorias de despesas" className="rounded-xl border border-line bg-surface p-4">
    <h2 className="font-semibold text-ink">Categorias</h2>
    <form className="mt-3 flex gap-2" onSubmit={(event) => { event.preventDefault(); void create() }}>
      <label className="sr-only" htmlFor="new-category">Nova categoria</label><input id="new-category" className={fieldClass} value={name} onChange={(event) => setName(event.target.value)} />
      <button type="submit" className="rounded-lg bg-primary px-3 py-2 text-sm font-semibold text-bg" disabled={saving}>Criar categoria</button>
    </form>
    <div className="mt-3">
      <p className="text-xs text-muted">Sugestões: selecione um nome para preencher o campo; a categoria só é criada ao confirmar.</p>
      <div className="mt-2 flex flex-wrap gap-2">
        {CATEGORY_SUGGESTIONS.map((suggestion) => <button
          key={suggestion}
          type="button"
          className="rounded-full border border-line px-3 py-1 text-xs text-muted hover:text-ink disabled:opacity-50"
          disabled={saving || categories.some((category) => !category.archived_at && category.name.toLowerCase() === suggestion.toLowerCase())}
          onClick={() => { setName(suggestion); setError('') }}
        >{suggestion}</button>)}
      </div>
    </div>
    {error && <p role="alert" className="mt-3 text-sm text-danger">{error}</p>}
    {loading ? <p className="mt-3 text-sm text-muted">Carregando categorias...</p> : <ul className="mt-3 space-y-2">
      {categories.map((category) => <li key={category.id} className="flex items-center justify-between gap-3 rounded-lg bg-elevated/60 px-3 py-2 text-sm">
        <span>{category.name}{category.archived_at && <span className="ml-2 text-xs text-muted">Arquivada</span>}</span>
        {!category.archived_at && <button type="button" aria-label={`Arquivar ${category.name}`} className="text-xs text-danger" disabled={saving} onClick={() => void archive(category)}>Arquivar</button>}
      </li>)}
    </ul>}
    <p className="mt-3 text-xs text-muted">Categorias arquivadas deixam de aparecer em novos lançamentos e preservam o histórico.</p>
  </section>
}
