import type { ReactElement } from 'react'
import { describe, expect, it, vi } from 'vitest'
import { render } from 'vitest-browser-react'
import { MarkdownPreview } from './markdown-preview'
import { NoteEditor } from './note-editor'
import { staticDayBody } from './static-day'
import { usePostEmbedResolvers } from './use-post-embed-resolvers'

/**
 * The daily stream draws a day as static text while it scrolls, then hands
 * the day to the editor. That handover only holds still when both draw the
 * day the same, so this pins the two against each other: post cards (with
 * the same answers from the network) and plain dates drawn as chips.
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
    body: [
      {
        type: 'text' as const,
        text: 'Engines that weave algebraic patterns. '.repeat(4),
      },
    ],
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
  return (
    <MarkdownPreview
      className={SURFACE}
      content={DAY}
      interactive={false}
      postEmbeds={postEmbeds}
    />
  )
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
        <NoteEditor className={SURFACE} initialContent={DAY} embedsAllowed />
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
        postEmbeds={{
          resolveXPost: async () => post,
          resolveYouTubeVideo: async () => video,
        }}
      />,
    )
    const link = view.container.querySelector('a.md-link')!
    const click = new MouseEvent('click', { bubbles: true, cancelable: true })
    link.dispatchEvent(click)
    expect(click.defaultPrevented).toBe(true)
  })
})

/** The note surface both the stream's editor and its static day are drawn in. */
const SURFACE = 'kore-note-surface'

const DATES = [
  // Not a date first: the editor's caret starts here, and a date it
  // touches shows as text.
  'Morning',
  '',
  '# 2026-11-19',
  '',
  '- 08:28 lesson learned on 2026-11-18, logged',
  '  - follow up (2026-11-20) and see 2026-11-21',
  '- emphasized _2026-11-22_ and **2026-11-23**',
  '- not dates: 2026-11-18: done, `2026-11-24`, daily/2026-11-24.md, 2026-11-24T09:00',
  '',
  'Plain text closes 2026-11-25.',
  '',
].join('\n')

/**
 * The chips the editor draws in DATES: five plain dates. An emphasized date
 * stays text in both views. A date written as a link is left out: in WebKit
 * the editor's link chip already sits a few pixels off the read-only one,
 * apart from the plain dates drawn here.
 */
const DATE_CHIPS = 5

/** Each chip's label and where it sits in its line, and every line's box. */
function chipLayout(root: Element): unknown[] {
  const chips = [...root.querySelectorAll('.kore-date-chip')].map((chip) => {
    const box = chip.getBoundingClientRect()
    const line = chip.closest('p, h1')!.getBoundingClientRect()
    return [
      chip.textContent,
      Math.round(box.left - line.left),
      Math.round(box.top - line.top),
      Math.round(box.width),
    ]
  })
  const lines = [...root.querySelectorAll('p, h1')].map((line) => {
    const box = line.getBoundingClientRect()
    return [Math.round(box.width), Math.round(box.height)]
  })
  return [chips, lines]
}

/**
 * {@link chipLayout} once fonts are in and two frames agree: a cold runner
 * loads the text face mid-test, and a line measured before it lands is off by
 * a pixel.
 */
async function settledLayout(root: Element): Promise<unknown[]> {
  await document.fonts.ready
  let last = JSON.stringify(chipLayout(root))
  for (let frame = 0; frame < 60; frame++) {
    await new Promise((resolve) => requestAnimationFrame(resolve))
    const next = JSON.stringify(chipLayout(root))
    if (next === last) {
      return chipLayout(root)
    }
    last = next
  }
  return chipLayout(root)
}

describe('plain dates in a static day', () => {
  it('draw as the chips the editor draws, where it draws them', async () => {
    const body = staticDayBody(DATES)
    expect(body).not.toBeNull()
    const editor = await render(
      <div style={{ width: 640 }}>
        <NoteEditor className={SURFACE} initialContent={DATES} dateFormat="mdy" />
      </div>,
    )
    await expect
      .poll(() => editor.container.querySelectorAll('.kore-date-chip').length)
      .toBe(DATE_CHIPS)
    const edited = await settledLayout(editor.container)
    await editor.unmount()

    const drawn = await render(
      <div style={{ width: 640 }}>
        <MarkdownPreview className={SURFACE} content={body!} interactive={false} dateFormat="mdy" />
      </div>,
    )
    await expect
      .poll(() => drawn.container.querySelectorAll('.kore-date-chip').length)
      .toBe(DATE_CHIPS)
    expect(await settledLayout(drawn.container)).toEqual(edited)
  })
})
