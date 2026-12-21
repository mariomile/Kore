import { describe, expect, it } from 'vitest'
import { parseFrontmatter, splitFrontmatter } from '../markdown/frontmatter'
import { parseTagTypeFrontmatter } from '../tags/tag-type'
import { xPostCard } from './post-card'
import {
  datedXPostTitle,
  firstWords,
  X_TYPE_PATH,
  xPostNoteSource,
  xPostTitle,
  xTypePageSource,
} from './post-note'

function read(source: string) {
  const split = splitFrontmatter(source)
  return { frontmatter: parseFrontmatter(split.raw).data, body: split.body }
}

const url = 'https://x.com/karpathy/status/1894099637218545984'

describe('xPostTitle', () => {
  it('is the author and the first words, cut at a word', () => {
    expect(
      xPostTitle(
        'Andrej Karpathy',
        'karpathy',
        'There\'s a new kind of coding I call "vibe coding", where you fully give in',
        '24 Feb 2025',
      ),
    ).toBe("Andrej Karpathy, There's a new kind of coding I call vibe coding")
  })

  it('drops links, markup and characters a file name cannot hold', () => {
    expect(firstWords('**Big** [news](https://a.b) https://t.co/x: a/b #ship')).toBe(
      'Big news a b ship',
    )
  })

  it('falls back to the day, then the handle', () => {
    expect(xPostTitle('', 'gdb', 'https://t.co/abc', '6 Dec 2026')).toBe('@gdb, 6 Dec 2026')
    expect(datedXPostTitle('Greg, Hello', '6 Dec 2026')).toBe('Greg, Hello (6 Dec 2026)')
  })
})

describe('xPostCard', () => {
  it('writes the card the share sheet writes', () => {
    expect(
      xPostCard({
        url,
        author: {
          name: 'Andrej Karpathy',
          handle: 'karpathy',
          createdAt: '2025-02-24T18:00:00Z',
          avatar: 'assets/x-avatar-karpathy.jpg',
        },
        words: 'Line one\n\nLine two',
        images: ['assets/x-1894099637218545984-1.jpg'],
        note: 'Worth trying',
      }),
    ).toBe(
      [
        `- ![|40](assets/x-avatar-karpathy.jpg) **Andrej Karpathy** [@karpathy](https://x.com/karpathy) [24 Feb 2025](${url}) [[X posts]]`,
        '',
        '  > Line one',
        '  >',
        '  > Line two',
        '  >',
        '  > ![](assets/x-1894099637218545984-1.jpg)',
        '',
        '  Worth trying',
      ].join('\n'),
    )
  })

  it('is the link alone when the post could not be read', () => {
    expect(xPostCard({ url, author: null, words: '', images: [] })).toBe(
      `- [@karpathy](${url}) [[X posts]]`,
    )
  })

  it('draws the quoted post and the video link inside the quote', () => {
    const card = xPostCard({
      url,
      author: { name: 'A', handle: 'a', createdAt: '', avatar: null },
      words: 'Look',
      images: [],
      video: true,
      quoted: { url: 'https://x.com/b/status/2', name: 'B', handle: 'b', words: 'Original' },
    })
    expect(card).toContain(`  > [▶ Watch the video on X](${url})`)
    expect(card).toContain('  > **B** [@b](https://x.com/b/status/2)\n  > Original')
    expect(card).toContain('[Post on X]')
  })
})

describe('xPostNoteSource', () => {
  it('types the note #X with the columns the type shows', () => {
    const source = xPostNoteSource({
      title: 'Andrej Karpathy, Hi',
      card: '- card',
      url,
      name: 'Andrej Karpathy',
      handle: 'karpathy',
      published: '2025-02-24',
      collection: 'AI',
      origin: 'bookmark',
      captured: '2026-12-21',
    })
    const { frontmatter, body } = read(source)
    expect(frontmatter).toMatchObject({
      tags: ['X'],
      url,
      author: 'Andrej Karpathy',
      handle: '@karpathy',
      published: '2025-02-24',
      raccolta: 'AI',
      source: 'bookmark',
      captured: '2026-12-21',
    })
    expect(body).toBe('# Andrej Karpathy, Hi\n\n- card\n\n## Le mie note\n')
  })
})

describe('xTypePageSource', () => {
  it('is a typed tag page in its own folder', () => {
    expect(X_TYPE_PATH).toBe('tags/x.md')
    const type = parseTagTypeFrontmatter(read(xTypePageSource()).frontmatter)
    expect(type?.folder).toBe('Input/X')
    expect(type?.properties.map((property) => property.key)).toEqual([
      'author',
      'handle',
      'published',
      'raccolta',
      'url',
      'source',
      'captured',
    ])
    expect(type?.views?.[0]?.view).toBe('table')
  })
})
