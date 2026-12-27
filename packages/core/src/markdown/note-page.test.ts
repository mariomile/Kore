import { describe, expect, it } from 'vitest'
import { outlineOf, pageOf, propertiesOf, sectionHolding, sectionOf } from './note-page'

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

    expect(pageOf(lines, 1, 6)).toMatchObject({
      text: 'first line\nsecond line\n',
      nextLine: 3,
    })
    expect(pageOf(lines, 3, 6)).toEqual({ text: 'third line\n', nextLine: null, omitted: 0 })
  })

  it('cuts a line that is too long for a page, and moves on past it', () => {
    const lines = { text: `${'x'.repeat(100)}\nmore\n`, line: 1 }

    expect(pageOf(lines, 1, 5)).toEqual({ text: 'x'.repeat(20), nextLine: 2, omitted: 81 })
    expect(pageOf(lines, 2, 5)).toEqual({ text: 'more\n', nextLine: null, omitted: 0 })
  })

  it('has nothing past the last line, and all of it left when there is no room', () => {
    const lines = { text: 'one\n', line: 1 }

    expect(pageOf(lines, 9, 10)).toEqual({ text: '', nextLine: null, omitted: 0 })
    expect(pageOf(lines, 1, 0)).toEqual({ text: '', nextLine: 1, omitted: 0 })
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
    expect(section && pageOf(section, 1, 5)).toMatchObject({
      text: '## Steps\n\nMix it.\n\n',
      nextLine: 12,
    })
    expect(sectionOf(NOTE, 'Serving')).toBeNull()
  })

  it('finds a section by its exact name, and says where another one has it', () => {
    const source = '## #1 priority\n\nShip.\n\n## Log\n\nOne.\n\n## Log\n\nTwo.\n'

    expect(sectionOf(source, '#1 priority')).toMatchObject({ line: 1, alsoAt: [] })
    expect(sectionOf(source, 'log')).toMatchObject({ line: 5, alsoAt: [9] })
  })

  it('names the section where the words come together, by its nearest heading', () => {
    expect(sectionHolding(NOTE, '…*One hour', '*')).toBe('Bake')
    expect(sectionHolding(NOTE, 'it. Try *rye…', '*')).toBe('Notes')
    expect(sectionHolding(NOTE, '*Flour', '*')).toBe('Bread')
    expect(sectionHolding(NOTE, '*active nowhere', '*')).toBeNull()
    expect(sectionHolding(NOTE, 'One hour', '*')).toBeNull()
    expect(sectionHolding('Words first.\n\n# Later\n', '*Words', '*')).toBeNull()
    // `start` holds `art`, and is another word.
    const source = '# A\n\n## Intro\n\nWe start here\n\n## Painting\n\nModern art\n'
    expect(sectionHolding(source, '*art', '*')).toBe('Painting')
  })

  it('goes by the word looked for, not by those around it', () => {
    const source = '# A\n\n## Intro\n\nthe cat and the dog\n\n## Animals\n\n- zebra\n- the cat\n'
    expect(sectionHolding(source, 'the dog *zebra the cat and', '*')).toBe('Animals')
    expect(sectionHolding(source, 'the cat and the *okapi', '*')).toBeNull()
  })

  it('lists thousands of headings as fast as it reads them', () => {
    const source = Array.from(
      { length: 3000 },
      (_, index) => `## ${index}\n\n${'text '.repeat(50)}\n`,
    )
    const start = performance.now()
    // Counting the lines above each heading anew took half a second.
    expect(outlineOf(source.join('\n')).split('\n')).toHaveLength(3000)
    expect(performance.now() - start).toBeLessThan(200)
  })

  it('reads the properties alone', () => {
    expect(propertiesOf(NOTE)).toBe('status: active')
    expect(propertiesOf('# Bare\n')).toBe('')
  })
})
