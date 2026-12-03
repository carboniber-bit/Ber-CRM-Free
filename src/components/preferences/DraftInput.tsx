import { useState } from 'react'
import { Input } from '../ui/Input'

type DraftInputProps = Omit<React.ComponentProps<typeof Input>, 'value' | 'onChange' | 'onFocus' | 'onBlur'> & {
  value: string
  /** Recebe o texto digitado. Devolver `false` recusa a edição. */
  onText: (text: string) => boolean | void
}

/**
 * Campo cujo valor canônico é derivado (lista, preço). Enquanto tem foco mostra o texto
 * como foi digitado; sem isso a vírgula some no meio da digitação ("1," vira "1").
 */
export function DraftInput({ value, onText, ...props }: DraftInputProps) {
  const [draft, setDraft] = useState<string | null>(null)
  return (
    <Input
      {...props}
      value={draft ?? value}
      onFocus={() => setDraft(value)}
      onBlur={() => setDraft(null)}
      onChange={(event) => {
        const text = event.target.value
        if (onText(text) !== false && draft !== null) setDraft(text)
      }}
    />
  )
}
