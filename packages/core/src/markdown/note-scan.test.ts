import { describe, expect, it } from 'vitest'
import { parseNote } from './extract'
import { scanHeadings, scanNote } from './note-scan'

/** The words the search index makes of a text. */
function words(text: string): string[] {
  return text.toLowerCase().match(/[\p{L}\p{N}]+/gu) ?? []
}

/** Markdown as notes hold it, one sample per thing the grammar tells apart. */
const NOTES = {
  prose:
    '# Bread\n\nMix **flour** and _water_, ~~sugar~~ ==salt==.\n\nTwo\nlines, and an \\* star.\n',
  'words with marks inside': '# A\n\nsnake_case, **b**c, 2*3 and __init__ here\n',
  tags: '---\ntags: [Concept, draft]\n---\n# A\n\n#work and #Draft, not a#b, #1 or (#no)\n',
  'tags in code and links':
    '# A\n\n`#no` ``x ` #no`` [[Note#no]] [a #yes](https://a.example/#no) https://a.example/#no\n',
  'code blocks':
    '# A\n\n```js\nconst a = 1 // #no\n```\n\n    kore tag #no\n\n~~~\n# no title\n~~~\n\nafter #yes\n',
  lists:
    '# A\n\n- one\n  - two #in\n\n      deep\n\n    still the list #too\n- [ ] do it #task ^abcd12\n- [x] done\n\n1. first\n2) second\n',
  quotes: '# A\n\n> quoted\n> - item\n>\n> [!note] Title\n',
  tables: '# A\n\n| Name | Stage |\n|---|:-:|\n| [[Acme\\|A]] | Seed |\n',
  rules: '# A\n\none\n\n---\n\ntwo\n\n* * *\n\nthree\n',
  links:
    '# A\n\n[one](notes/one.md) ![photo](a_(1).png) [two](https://b.example "Two") <https://c.example>\n',
  'wiki links': '# A\n\n[[Projects/Atlas|the plan]] and ![[photo.png]] and [[Grace Hopper]]\n',
  html: '# A\n\n<b>bold</b> <!-- a remark --> &amp; more\n',
  'an underlined title': 'Bread\n===\n\nHow to\nbake\n\nSteps\n---\n\nMix.\n',
  'an empty first title': '#\n# Bread #\n\nText\n',
  'a title in the frontmatter': '---\ntitle: Front\n---\n# Body\n',
  'no title': 'Just text\n',
  'windows line endings': '---\r\ntags: x\r\n---\r\n# A\r\n\r\nText #y\r\n\r\n## Two\r\n',
  empty: '',
}

describe.each(Object.entries(NOTES))('a scan of %s', (_, source) => {
  it('reads the title, tags and words the grammar reads', () => {
    const parsed = parseNote({ path: 'notes/plan.md', source })
    const scanned = scanNote('notes/plan.md', source)

    expect(scanned.title).toBe(parsed.title)
    expect(scanned.tags).toEqual(parsed.tags)
    expect(words(scanned.text)).toEqual(words(parsed.text))
  })

  it('finds the headings the grammar finds', () => {
    const headings = parseNote({ path: '', source }).headings.filter(({ topLevel }) => topLevel)

    expect(scanHeadings(source)).toEqual(
      headings.map(({ from, level, text }) => ({ from, level, text })),
    )
  })
})

it('scans a post saved in a note as the post, not as its data', () => {
  const data = { author: { name: 'Ada', handle: 'ada' }, body: [{ text: 'Hello #world' }] }
  const comment = `<!-- ${JSON.stringify({ snapshot: { kind: 'x-post', data } })} -->`
  const source = `![](https://x.com/ada/status/1)${comment}\n`
  const { text, tags } = scanNote('a.md', source)

  expect(text).toBe('Ada @ada Hello #world')
  expect(tags).toEqual(parseNote({ path: 'a.md', source }).tags)
})

it.each(['[', '[[', '<!--', '`a ``b ', '[a](', '*a ', '|-'])(
  'takes no longer over a long run of %s than over text',
  (piece) => {
    const start = performance.now()
    scanNote('a.md', piece.repeat(100_000 / piece.length))
    // Each start read to the end of the note would take seconds.
    expect(performance.now() - start).toBeLessThan(500)
  },
)
