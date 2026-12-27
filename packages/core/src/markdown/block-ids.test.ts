import { describe, expect, it } from 'vitest'
import {
  blockIdsIn,
  blockLinkLabel,
  wikilinkLabel,
  wikilinkTarget,
  extractBlockSection,
  isBlockId,
  hiddenBlockIdTail,
  lineBlockId,
  newBlockId,
  noteLinkBlockId,
  withoutBlockIds,
} from './block-ids'
import { parseNote } from './extract'
import { transclusionMarkdown } from './note-transclusion'

describe('lineBlockId', () => {
  it('reads an id at the end of a line or alone on it', () => {
    expect(lineBlockId('- price: 49€ ^price')).toBe('price')
    expect(lineBlockId('A paragraph ^a1-b2  ')).toBe('a1-b2')
    expect(lineBlockId('^table-1')).toBe('table-1')
  })

  it('ignores a caret inside a word or with characters Obsidian refuses', () => {
    expect(lineBlockId('2^10 is 1024')).toBeNull()
    expect(lineBlockId('x^2')).toBeNull()
    expect(lineBlockId('note ^bad_id')).toBeNull()
    expect(lineBlockId('mid ^id line')).toBeNull()
  })
})

describe('noteLinkBlockId', () => {
  it('reads the id after #^ and ignores headings', () => {
    expect(noteLinkBlockId('Journal#^price')).toBe('price')
    expect(noteLinkBlockId('Journal#^price|the price')).toBe('price')
    expect(noteLinkBlockId('#^local')).toBe('local')
    expect(noteLinkBlockId('Journal#Plans')).toBeNull()
    expect(noteLinkBlockId('Journal')).toBeNull()
    expect(noteLinkBlockId('Journal#^')).toBeNull()
  })
})

describe('newBlockId', () => {
  it('makes six valid characters', () => {
    const id = newBlockId()
    expect(id).toMatch(/^[a-z0-9]{6}$/)
    expect(isBlockId(id)).toBe(true)
    expect(newBlockId(() => 0)).toBe('aaaaaa')
  })
})

describe('blockIdsIn / withoutBlockIds', () => {
  const note = ['- one ^a', '```', 'code ^b', '```', 'para ^c', '', '| t |', '^d'].join('\n')

  it('lists ids outside fenced code', () => {
    expect(blockIdsIn(note)).toEqual(['a', 'c', 'd'])
  })

  it('leaves fenced code alone', () => {
    const md = ['```js', 'const x = a ^beta', '^gamma', '```', 'text ^delta'].join('\n')
    expect(withoutBlockIds(md)).toBe(
      ['```js', 'const x = a ^beta', '^gamma', '```', 'text'].join('\n'),
    )
  })

  it('takes backticks closed on their own line for inline code, not a fence', () => {
    expect(blockIdsIn('- ```code``` in a line ^a1b2\n\npara ^c3d4')).toEqual(['a1b2', 'c3d4'])
  })

  it('closes a fence only at a line of nothing but its marks', () => {
    expect(blockIdsIn('```\n```js\nx ^a1b2\n````\npara ^c3d4')).toEqual(['c3d4'])
  })

  it('removes markers and id-only lines', () => {
    expect(withoutBlockIds('- one ^a1b2\n| t |\n^d4e5\nx^2')).toBe('- one\n| t |\nx^2')
  })

  it('hides only ids of four or more characters', () => {
    expect(withoutBlockIds('area x ^2\nsee ^abc\nsee ^abcd\n^ab')).toBe(
      'area x ^2\nsee ^abc\nsee\n^ab',
    )
    expect(hiddenBlockIdTail('see  ^abcd ')).toEqual({ start: 4, idOnly: false })
    expect(hiddenBlockIdTail('  ^abcd')).toEqual({ start: 1, idOnly: true })
    expect(hiddenBlockIdTail('see ^abc')).toBeNull()
    // A short id still names its line, so an existing link to it resolves.
    expect(lineBlockId('see ^abc')).toBe('abc')
  })
})

describe('extractBlockSection', () => {
  const source = [
    '# Pricing',
    '',
    'Intro line one',
    'intro line two ^intro',
    '',
    '- Plans',
    '  - Pro: 49€ ^price',
    '    - billed monthly ^monthly',
    '    - annual -20%',
    '  - Team: 99€',
    '- Other',
    '',
    '> quoted',
    '> twice',
    '',
    '^quote',
    '',
    '```',
    'fake ^pro2',
    '```',
  ].join('\n')

  it('returns a list item with its children, dedented, markers removed', () => {
    expect(extractBlockSection(source, 'price')).toBe(
      ['- Pro: 49€', '  - billed monthly', '  - annual -20%'].join('\n'),
    )
    expect(extractBlockSection(source, 'monthly')).toBe('- billed monthly')
  })

  it('returns the whole paragraph, not the heading above it', () => {
    expect(extractBlockSection(source, 'intro')).toBe('Intro line one\nintro line two')
  })

  it('returns the block above an id-only line', () => {
    expect(extractBlockSection(source, 'quote')).toBe('> quoted\n> twice')
  })

  it('returns a whole fenced block above an id-only line, blank lines included', () => {
    const md = [
      'Intro',
      '',
      '```js',
      'const a = 1',
      '',
      'const b = 2',
      '```',
      '',
      '^code',
      '',
    ].join('\n')
    expect(extractBlockSection(md, 'code')).toBe(
      ['```js', 'const a = 1', '', 'const b = 2', '```'].join('\n'),
    )
  })

  it('is null for a missing id or one inside code', () => {
    expect(extractBlockSection(source, 'nope')).toBeNull()
    expect(extractBlockSection(source, 'pro2')).toBeNull()
  })

  it('backs ![[Note#^id]] transclusions, after frontmatter', () => {
    const note = `---\ntitle: Pricing\n---\n${source}`
    expect(transclusionMarkdown(note, '^monthly')).toBe('- billed monthly')
    expect(transclusionMarkdown(note, '^missing')).toBeNull()
    expect(transclusionMarkdown(note, null)).not.toContain('49€ ^price')
  })
})

describe('blockLinkLabel', () => {
  it('labels block links by note name; alias wins; other links are not its business', () => {
    expect(blockLinkLabel('Prezzi#^p1')).toBe('Prezzi')
    expect(blockLinkLabel('Prezzi#^p1|the price')).toBe('the price')
    expect(blockLinkLabel('#^q')).toBe('Link to line')
    expect(blockLinkLabel('Prezzi#Plans')).toBeNull()
    expect(blockLinkLabel('Prezzi')).toBeNull()
  })
})

describe('wikilinkLabel', () => {
  it('shows the alias of any link, the block label of block links, else the source', () => {
    expect(wikilinkLabel('Input/Granola/Sprint Review, 2026-11-13|Sprint Review')).toBe(
      'Sprint Review',
    )
    expect(wikilinkLabel(String.raw`Notes/Luca\|Luca`)).toBe('Luca')
    expect(wikilinkLabel('Prezzi#^p1')).toBe('Prezzi')
    expect(wikilinkLabel('Prezzi#Plans|plans')).toBe('plans')
    expect(wikilinkLabel('Prezzi|')).toBeNull()
    expect(wikilinkLabel('CRM/People/Luca')).toBe('Luca')
    expect(wikilinkLabel('Input/Granola/Standup, 2026-11-16.md')).toBe('Standup, 2026-11-16')
    expect(wikilinkLabel('Luca')).toBeNull()
  })
})

describe('extraction drops ^id markers', () => {
  it('keeps ids out of task text, note text and preview, but not out of code', () => {
    const source = [
      '+ [ ] Call Luca ^call1',
      '',
      'A paragraph ^para',
      '',
      '| a |',
      '',
      '^table',
      '',
      '```',
      'x ^code',
      '```',
    ].join('\n')
    const note = parseNote({ path: 'notes/ids.md', source })
    expect(note.tasks[0]?.text).toBe('Call Luca')
    expect(note.text).not.toMatch(/\^(call1|para|table)/)
    expect(note.text).toContain('x ^code')
    expect(note.previewText).not.toContain('^para')
  })
})

describe('wikilinkTarget', () => {
  it('drops the alias of an Obsidian path link', () => {
    expect(wikilinkTarget('Input/Granola/2026-11/Standup SaaS, 2026-11-16|Standup SaaS')).toBe(
      'Input/Granola/2026-11/Standup SaaS, 2026-11-16',
    )
  })
  it('splits the table-escaped pipe the same way', () => {
    expect(wikilinkTarget(String.raw`Notes/Luca\|Luca`)).toBe('Notes/Luca')
  })
  it('keeps headings, block refs and plain links as written', () => {
    expect(wikilinkTarget('Plan#Next steps|next')).toBe('Plan#Next steps')
    expect(wikilinkTarget(' Plan ')).toBe('Plan')
    expect(wikilinkTarget('|only alias')).toBe('')
  })
})
