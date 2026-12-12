import { useMemo, type ReactElement } from 'react'
import { describe, expect, it, vi } from 'vitest'
import { page } from 'vitest/browser'
import { render } from 'vitest-browser-react'
import { definePlugin } from '@prosekit/core'
import { useExtension } from '@meowdown/react'
import { parseEmbedFenceBody, type LinkPreview } from '@kore/core'
import '@/test-utils/locator'
import { EmbedFence } from '@/components/notes/embed-fence'
import { createLinkCardPlugin, deliverLinkPreview } from './link-card-plugin'
import { LinkLayoutMenu } from './link-layout-menu'
import { LinkMentions } from './link-mentions'
import { NoteEditor, type NoteEditorHandle } from './note-editor'

/**
 * "Show link as" rewrites a link's Markdown into one of four looks: Mention
 * `[Title](url)`, Card (the bare URL line), Preview (a `large` fence for a
 * page) and Plain `<url>`, from a card, a fence or a pill alike.
 */

const CAPTOO: LinkPreview = {
  kind: 'page',
  url: 'https://captoo.io',
  siteName: 'Captoo',
  provider: null,
  imageUrl: null,
  iconUrl: null,
  title: 'Captoo [beta]',
  description: 'Be the answer AI gives.',
}

vi.mock('@kore/core', async (importOriginal) => ({
  ...(await importOriginal<typeof import('@kore/core')>()),
  loadLinkPreview: vi.fn(() => Promise.resolve(CAPTOO)),
}))

vi.mock('./use-open-card-link', () => ({ useOpenCardLink: () => () => {} }))

/** Pasted-link cards with an instant preview, as LinkPreviewCards draws them. */
function InstantCards(): null {
  const extension = useMemo(
    () =>
      definePlugin(
        createLinkCardPlugin({
          request: (_url, view) => queueMicrotask(() => deliverLinkPreview(view, CAPTOO)),
          open: () => {},
        }),
      ),
    [],
  )
  useExtension(extension)
  return null
}

async function renderNote(markdown: string, children?: ReactElement): Promise<NoteEditorHandle> {
  let handle: NoteEditorHandle | null = null
  await render(
    <NoteEditor
      initialContent={markdown}
      renderCodeBlock={({ language, code }) => {
        const block = language === 'embed' ? parseEmbedFenceBody(code) : null
        return block === null ? null : <EmbedFence block={block} privateNote={false} />
      }}
      handleRef={(grabbed) => {
        handle = grabbed
      }}
    >
      {children}
      <LinkLayoutMenu />
    </NoteEditor>,
  )
  return handle!
}

function rightClick(target: Element | null): void {
  target?.dispatchEvent(new MouseEvent('contextmenu', { bubbles: true, cancelable: true }))
}

async function choose(label: string): Promise<void> {
  await page.getByRole('button', { name: 'Link appearance' }).click()
  await expect.element(page.getByTestId('link-layout-menu')).toBeVisible()
  await page.getByRole('menuitemradio', { name: label }).click()
}

describe('LinkLayoutMenu', () => {
  it('turns an embed fence into a preview, a card line, a mention and a plain link', async () => {
    const handle = await renderNote('before\n\n```embed\nhttps://captoo.io\n```\n\nafter')
    await expect.element(page.getByRole('button', { name: 'Link appearance' })).toBeVisible()

    await choose('Preview')
    await expect.poll(() => handle.getMarkdown()).toContain('https://captoo.io\nlayout: large')

    await choose('Card')
    await expect.poll(() => handle.getMarkdown()).toBe('before\n\nhttps://captoo.io\n\nafter\n')
  })

  it('turns a pasted link card into a mention named after its page, then a plain link', async () => {
    const handle = await renderNote(
      'before\n\nhttps://captoo.io\n\nafter',
      <>
        <InstantCards />
        <LinkMentions enabled={false} />
      </>,
    )
    await expect.element(page.getByRole('button', { name: 'Link appearance' })).toBeVisible()

    await choose('Mention')
    await expect
      .poll(() => handle.getMarkdown())
      .toBe('before\n\n[Captoo \\[beta\\]](https://captoo.io)\n\nafter\n')

    await expect
      .poll(() => document.querySelector('.kore-mention')?.textContent)
      .toBe('Captoo [beta]')
    rightClick(document.querySelector('.kore-mention'))
    await expect.element(page.getByTestId('link-layout-menu')).toBeVisible()
    await page.getByRole('menuitemradio', { name: 'Plain link' }).click()
    await expect.poll(() => handle.getMarkdown()).toBe('before\n\n<https://captoo.io>\n\nafter\n')
  })

  it('moves a mention out of its sentence onto a line of its own as a card', async () => {
    const handle = await renderNote(
      'Pricing: [Captoo](https://captoo.io) rocks',
      <LinkMentions enabled={false} />,
    )
    await expect.poll(() => document.querySelector('.kore-mention')?.textContent).toBe('Captoo')
    rightClick(document.querySelector('.kore-mention'))
    await expect.element(page.getByTestId('link-layout-menu')).toBeVisible()
    await page.getByRole('menuitemradio', { name: 'Card' }).click()
    await expect.poll(() => handle.getMarkdown()).toBe('Pricing:\n\nhttps://captoo.io\n\nrocks\n')
  })
})
