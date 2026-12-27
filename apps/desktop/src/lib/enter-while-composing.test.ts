import { globSync, readFileSync } from 'node:fs'
import { join } from 'node:path'
import { expect, it } from 'vitest'

// In Japanese or Chinese, Enter first accepts the word being composed. A field
// that sends or saves on Enter asks `getIsComposing` (`@meowdown/core`), or it
// takes half a word.
const source = join(import.meta.dirname, '..')

/** Acts on Enter with no words being typed: a row, a card, a list. Never add a field. */
const NOT_A_FIELD: readonly string[] = [
  'components/all-notes/use-all-notes-keyboard.ts',
  'components/link-peek.tsx',
  'components/notes/note-cover.tsx',
  'editor/pdf-card-dom.ts',
]

it('every field that acts on Enter waits for the word being composed', () => {
  const careless = globSync('**/*.{ts,tsx}', { cwd: source })
    .filter((file) => !file.includes('.test.'))
    .filter((file) => {
      const text = readFileSync(join(source, file), 'utf8')
      return /\bkey === 'Enter'/.test(text) && !/getIsComposing|isComposing/.test(text)
    })
  expect(careless.toSorted()).toEqual(NOT_A_FIELD)
})
