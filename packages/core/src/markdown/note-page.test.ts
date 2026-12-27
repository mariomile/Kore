import { describe, expect, it } from 'vitest'
import { outlineOf, pageOf, propertiesOf, sectionOf } from './note-page'

const NOTE = `---
status: active
---
# Bread

Flour and water.

## Steps

Mix it.

### Bake

One hour.

\`\`\`md
## Not a heading
\`\`\`

## Notes

Try rye.
`

describe('note pages', () => {
  it('cuts on a line and says where to read on', () => {
    const lines = { text: 'first line\nsecond line\nthird line\n', line: 1 }

    expect(pageOf(lines, 1, 6)).toEqual({ text: 'first line\nsecond line\n', nextLine: 3 })
    expect(pageOf(lines, 3, 6)).toEqual({ text: 'third line\n', nextLine: null })
  })

  it('always moves on by at least one line', () => {
    expect(pageOf({ text: 'a long line\nmore\n', line: 1 }, 1, 1)).toEqual({
      text: 'a long line\n',
      nextLine: 2,
    })
  })

  it('has nothing past the last line', () => {
    expect(pageOf({ text: 'one\n', line: 1 }, 9, 10)).toEqual({ text: '', nextLine: null })
  })

  it('lists the headings with their lines, and none from code', () => {
    expect(outlineOf(NOTE)).toBe('4 # Bread\n8 ## Steps\n12 ### Bake\n20 ## Notes')
  })

  it('reads one section with its subsections, in lines of the note', () => {
    const section = sectionOf(NOTE, '## steps')

    expect(section?.line).toBe(8)
    expect(section?.text.startsWith('## Steps\n')).toBe(true)
    expect(section?.text).toContain('One hour.')
    expect(section?.text).not.toContain('Try rye.')
    expect(section && pageOf(section, 1, 5)).toEqual({
      text: '## Steps\n\nMix it.\n\n',
      nextLine: 12,
    })
    expect(sectionOf(NOTE, 'Serving')).toBeNull()
  })

  it('reads the properties alone', () => {
    expect(propertiesOf(NOTE)).toBe('status: active')
    expect(propertiesOf('# Bare\n')).toBe('')
  })
})
