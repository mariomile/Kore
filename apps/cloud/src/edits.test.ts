import { describe, expect, it } from 'vitest'
import { appendBlock, newNoteSource, patchProperties, replacePassage } from './edits'

describe('appendBlock', () => {
  it('appends after one blank line, like the CLI', () => {
    expect(appendBlock('# T\nbody\n', '## More\n\ntext\n')).toBe('# T\nbody\n\n## More\n\ntext\n')
    expect(appendBlock('', 'first')).toBe('first\n')
    expect(appendBlock('# T\r\nbody\r\n', 'a\nb')).toBe('# T\r\nbody\r\n\r\na\r\nb\r\n')
  })
})

describe('replacePassage', () => {
  it('replaces the one occurrence in the body and never touches frontmatter', () => {
    const source = '---\nstatus: draft\n---\n# T\n\nstatus: draft here\n'
    expect(replacePassage(source, 'status: draft here', 'done')).toEqual({
      source: '---\nstatus: draft\n---\n# T\n\ndone\n',
    })
  })

  it('refuses a missing or repeated passage', () => {
    expect(replacePassage('# T\n\nx x\n', 'y', 'z')).toEqual({ refused: 'missing' })
    expect(replacePassage('# T\n\nx x\n', 'x', 'z')).toEqual({ refused: 'ambiguous' })
  })
})

describe('newNoteSource', () => {
  it('writes the frontmatter, the H1 and the body', () => {
    const source = newNoteSource('Pricing', 'Seats.', { tags: ['strategy'], status: 'draft' })
    expect(source).toBe('---\ntags:\n  - strategy\nstatus: draft\n---\n# Pricing\n\nSeats.\n')
  })

  it('writes the title once when the body opens with it', () => {
    expect(newNoteSource('Pricing', '\n# pricing\n\nSeats.\n', {})).toBe('# Pricing\n\nSeats.\n')
    expect(newNoteSource('Pricing', '# Pricing', {})).toBe('# Pricing\n')
  })
})

describe('patchProperties', () => {
  it('sets and removes keys', () => {
    expect(patchProperties('---\na: 1\nb: 2\n---\n# T\n', { c: 3 }, ['a'])).toBe(
      '---\nb: 2\nc: 3\n---\n# T\n',
    )
  })
})
