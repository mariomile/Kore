import type { ReactElement } from 'react'
import { describe, expect, it, vi } from 'vitest'
import { render } from 'vitest-browser-react'
import { MarkdownPreview } from './markdown-preview'
import { NoteEditor } from './note-editor'
import { usePostEmbedResolvers } from './use-post-embed-resolvers'

/**
 * The daily stream draws a day with an X post or a YouTube video as static
 * text while it scrolls, then hands the day to the editor. That handover only
 * holds still when both draw the post at the same size, so this pins the two
 * against each other with the same answers from the network.
 */

vi.mock('@/editor/open-external-link', async (importOriginal) => ({
  ...(await importOriginal<typeof import('./open-external-link')>()),
  useOpenExternalLink: () => vi.fn(),
}))

const { post, video } = vi.hoisted(() => ({
  post: {
    id: '1900000000000',
    createdAt: '2026-11-20T09:00:00.000Z',
    author: { name: 'Ada Lovelace', handle: 'ada' },
    body: [{ type: 'text' as const, text: 'Engines that weave algebraic patterns. '.repeat(4) }],
  },
  video: {
    url: 'https://www.youtube.com/watch?v=abc123',
    title: 'A talk about engines',
    author_name: 'Babbage',
    author_url: 'https://www.youtube.com/@babbage',
    thumbnail_url: 'https://i.ytimg.com/vi/abc123/hqdefault.jpg',
    thumbnail_width: 480,
    thumbnail_height: 360,
    width: 200,
    height: 113,
  },
}))

vi.mock('@kore/core', async (importOriginal) => ({
  ...(await importOriginal<typeof import('@kore/core')>()),
  resolveXPostEmbed: async () => post,
  resolveYouTubeEmbed: async () => video,
}))

const DAY =
  'Saved from the share sheet\n\n![](https://x.com/ada/status/1900000000000)\n\n- read later ![](https://x.com/ada/status/1900000000000)\n- done\n\n![](https://www.youtube.com/watch?v=abc123)\n\nafter\n'

function StaticDay(): ReactElement {
  const postEmbeds = usePostEmbedResolvers(true)
  return <MarkdownPreview content={DAY} interactive={false} postEmbeds={postEmbeds} />
}

/** Each post card's and the last line's height, and how far each sits below the first card. */
async function cardLayout(root: Element): Promise<number[][]> {
  await expect
    .poll(() =>
      [...root.querySelectorAll('[data-post-embed="x-post"]')].map(
        (card) => card.getBoundingClientRect().height > 60,
      ),
    )
    .toEqual([true, true])
  // Let the cards settle: the embed elements draw their data a frame later.
  await new Promise((resolve) => setTimeout(resolve, 300))
  const cards = [...root.querySelectorAll('[data-post-embed]')].map((card) =>
    card.getBoundingClientRect(),
  )
  // The last line too: everything between the cards (the YouTube line among
  // it) must take the same room.
  const last = [...root.querySelectorAll('p')].at(-1)!.getBoundingClientRect()
  const top = cards[0]?.top ?? 0
  return [...cards, last].map((box) => [Math.round(box.height), Math.round(box.top - top)])
}

describe('post cards in a static day', () => {
  it('draw at the size the editor draws them', async () => {
    const editor = await render(
      <div style={{ width: 640 }}>
        <NoteEditor initialContent={DAY} embedsAllowed />
      </div>,
    )
    const edited = await cardLayout(editor.container)
    await editor.unmount()

    const drawn = await render(
      <div style={{ width: 640 }}>
        <StaticDay />
      </div>,
    )
    const still = await cardLayout(drawn.container)

    expect(still).toEqual(edited)
  })

  it('keep a passive day passive: a click on a link does not follow it', async () => {
    const view = await render(
      <MarkdownPreview
        content="see [the site](https://example.com) and ![](https://x.com/ada/status/1900000000000)"
        interactive={false}
        postEmbeds={{ resolveXPost: async () => post, resolveYouTubeVideo: async () => video }}
      />,
    )
    const link = view.container.querySelector('a.md-link')!
    const click = new MouseEvent('click', { bubbles: true, cancelable: true })
    link.dispatchEvent(click)
    expect(click.defaultPrevented).toBe(true)
  })
})
