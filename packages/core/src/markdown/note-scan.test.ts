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
  'a quoted title': '> # Quoted\n\n# Bread\n',
  'a title in a list': '- # Item\n- two\n',
  'a title in the text of a list': '- one\n\n  # Item\n',
  'a title in a remark': '<!--\n# Hidden\n-->\n\n# Bread\n',
  'titles in a script': '```sh\n# one\n# two\n# three\n# four\n```\n\nText\n',
  'a fence in a fence': '# A\n\n~~~\n```js\nlet a\n```\n~~~\n\nafter #yes\n',
  'a rule at the top': '---\n\n# Bread\n',
  'an empty first title': '#\n# Bread #\n\nText\n',
  'a title in the frontmatter': '---\ntitle: Front\n---\n# Body\n',
  'no title': 'Just text\n',
  'a rule under a paragraph': '# A\n\n## Two\n\nKeep it.\n\n---\n\nAnd this.\n',
  'a formula in a list': '# A\n\n- $$\n  # x\n  $$\n\n## B\n',
  'prices that are no formula': '# A\n\n$$$ cheap\n\n## B\n',
  'a price that opens a line': '# A\n\n$$ · Italian\n\n## Menu\n\n$$ · French\n\n## Two\n',
  'a formula left open': '# A\n\n$$\nx\n\n## no\n\nfoo $$ bar\n',
  'a fence that shows a fence': '# A\n\n```\n```js\n# no\n```\n\n## B #yes\n',
  'a fence that ends with its list': '# A\n\n- ```js\n  code\n  ``` done\n\n## B\n\ntext #tag\n',
  'a fence in a nested list, left open': '# A\n\n- one\n  - ```\n    # no\n\n  two #yes\n\n## B\n',
  'a fence as deep as a wide item':
    '# A\n\n1.  One\n   ```sh\nnpm i\n   ```\n\n## B\n\n-\tTwo\n\t```\n\t# no\n\t```\n\n## C #yes\n',
  'a fence its item ends before':
    '# A\n\n- one\n    ```\ncode\n    ```\ntext\n\n## B\n\ntext #tag\n',
  'a raw block in capitals': '# A\n\n<PRE>x</PRE>\n\n## B\n',
  footnotes:
    '# A\n\nOne[^1].\n\n[^1]: Zanzibar report\n[^2]: [[notes/n0]], page 4\n[^3]: #urgent then\n',
  'links by reference':
    "# A\n\n[a][one] #yes\n\n[one]: https://a.example/#no\n[two]: https://b.example 'Two words'\n[three]: https://c.example (Three)\n",
  'a talk with times': '# A\n\n[Ada]: hello there\n\n[10:32]: good morning\n',
  'titles in raw blocks': '<pre>\n<b>x</b>\n# one\n</pre>\n\n$$\n# two\n$$\n\n# Bread\n',
  empty: '',
}

/** The same notes as Windows ends their lines. */
const WINDOWS_NOTES = Object.entries(NOTES).map(([name, source]): [string, string] => [
  `${name}, from Windows`,
  source.replaceAll('\n', '\r\n'),
])

describe.each([...Object.entries(NOTES), ...WINDOWS_NOTES])('a scan of %s', (_, source) => {
  // The grammar takes a `\r` for text here and there; the lines are what matters.
  const parsed = parseNote({ path: 'notes/plan.md', source: source.replaceAll('\r', '') })

  it('reads the title, tags and words the grammar reads', () => {
    const scanned = scanNote('notes/plan.md', source)

    expect(scanned.title).toBe(parsed.title)
    expect(scanned.tags).toEqual(parsed.tags)
    expect(words(scanned.text)).toEqual(words(parsed.text))
  })

  it('finds the headings the grammar finds, where they are', () => {
    const scanned = scanHeadings(source)

    expect(scanned.map(({ level, text }) => ({ level, text }))).toEqual(
      parsed.headings
        .filter(({ topLevel }) => topLevel)
        .map(({ level, text }) => ({ level, text })),
    )
    for (const { from, line, text } of scanned) {
      expect(source.slice(0, from).split('\n')).toHaveLength(line)
      expect(source.slice(from).split('\n')[0]).toContain(text)
    }
  })
})

it('keeps the only word of a line of a talk, which the grammar takes for a reference', () => {
  expect(words(scanNote('a.md', '[Ada]: hello\n').text)).toEqual(['ada', 'hello'])
})

it('scans a post saved in a note as the post, not as its data', () => {
  const data = { author: { name: 'Ada', handle: 'ada' }, body: [{ text: 'Hello #world' }] }
  const comment = `<!-- ${JSON.stringify({ snapshot: { kind: 'x-post', data } })} -->`
  const source = `![](https://x.com/ada/status/1)${comment}\n`
  const { text, tags } = scanNote('a.md', source)

  expect(text).toBe('Ada @ada Hello #world')
  expect(tags).toEqual(parseNote({ path: 'a.md', source }).tags)
})

it.each(['[', '[[', '<!--', '`a ``b ', '[a](', '*a ', '|-', '- ', ' '])(
  'takes no longer over a long run of %s than over text',
  (piece) => {
    const start = performance.now()
    scanNote('a.md', `- ${piece.repeat(100_000 / piece.length)}x`)
    // Each start read to the end of the note would take seconds.
    expect(performance.now() - start).toBeLessThan(500)
  },
)
