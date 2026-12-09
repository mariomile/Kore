import { describe, expect, it } from 'vitest'
import { clockLabel, linkLookMarkdown, mentionMarkdown, youtubeMomentMarkdown } from './link-look'

describe('linkLookMarkdown', () => {
  it('writes each look as the Markdown shape every reader agrees on', () => {
    const url = 'https://stripe.com/pricing'
    expect(linkLookMarkdown(url, 'Stripe [pricing]', 'mention')).toBe(
      String.raw`[Stripe \[pricing\]](https://stripe.com/pricing)`,
    )
    expect(linkLookMarkdown(url, null, 'card')).toBe(url)
    expect(linkLookMarkdown(url, null, 'plain')).toBe('<https://stripe.com/pricing>')
    expect(linkLookMarkdown(url, null, 'preview')).toBe(
      '```embed\nhttps://stripe.com/pricing\nlayout: large\n```',
    )
  })

  it('previews an X post or a YouTube video as the image embed Obsidian also draws', () => {
    expect(linkLookMarkdown('https://x.com/kore/status/123', null, 'preview')).toBe(
      '![](https://x.com/kore/status/123)',
    )
    expect(linkLookMarkdown('https://youtu.be/dQw4w9WgXcQ', null, 'preview')).toBe(
      '![](https://youtu.be/dQw4w9WgXcQ)',
    )
  })

  it('names a mention with no title after its host', () => {
    expect(mentionMarkdown('https://www.stripe.com/x', null)).toBe(
      '[stripe.com](https://www.stripe.com/x)',
    )
  })
})

describe('youtubeMomentMarkdown', () => {
  it('links the exact second in the short form', () => {
    expect(youtubeMomentMarkdown('dQw4w9WgXcQ', 425.7)).toBe(
      '- [7:05](https://youtu.be/dQw4w9WgXcQ?t=425) ',
    )
    expect(clockLabel(3723)).toBe('1:02:03')
  })
})
