import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { page, userEvent } from 'vitest/browser'
import { render } from 'vitest-browser-react'
import { buildIndexedNote, parseNote, setBridge } from '@kore/core'
import { createDevIndexDb, type DevIndexDb } from '@/dev/dev-index-db'
import '@/test-utils/locator'
import { NoteEditor, type NoteEditorHandle } from './note-editor'

const TODAY = ['# Today', '', 'Ship the startup pitch.', ''].join('\n')
const FILES: Record<string, string> = {
  'notes/today.md': TODAY,
  'Projects/Captoo/Captoo.md': ['---', 'tags: [company]', '---', '# Captoo', ''].join('\n'),
  'Areas/Captoo.md': ['# Captoo', ''].join('\n'),
  'tags/company.md': ['---', 'kore: tag', 'icon: 🏢', '---', '# company', ''].join('\n'),
}

const mod = /Mac|iPhone|iPad/.test(navigator.platform) ? 'Meta' : 'Control'
const pmRoot = page.locate('.ProseMirror')

let db: DevIndexDb

beforeEach(async () => {
  db = await createDevIndexDb()
  for (const [path, source] of Object.entries(FILES)) {
    db.applyNote(
      buildIndexedNote(parseNote({ path, source }), { fileHash: path, mtime: 1, source }),
    )
  }
  // The index pass resolves each type's schema; this test seeds its result.
  const company = JSON.stringify({ icon: '🏢', properties: [] })
  db.setTagTypeResolutions([
    {
      tagKey: 'company',
      resolvedJson: company,
      publicResolvedJson: company,
      descendantsJson: '[]',
      publicDescendantsJson: '[]',
    },
  ])
  setBridge({
    invoke: async (command, args) => {
      const record = args as Record<string, unknown>
      if (command === 'db_query') {
        return db.query(String(record['sql']), (record['params'] as readonly unknown[]) ?? [])
      }
      return null
    },
    listen: async () => () => {},
  })
})

afterEach(() => {
  setBridge(null)
})

async function renderToday(): Promise<NoteEditorHandle> {
  let handle: NoteEditorHandle | null = null
  await render(
    <NoteEditor
      initialContent={TODAY}
      onWikilinkSearch={async () => []}
      handleRef={(grabbed) => {
        handle = grabbed
      }}
    />,
  )
  await expect.element(pmRoot.getByText('Ship the startup pitch.')).toBeVisible()
  return handle!
}

/** Select `word` in the paragraph by double-clicking it. */
async function selectWord(word: string): Promise<void> {
  await pmRoot.getByText('Ship the startup pitch.').click()
  const node = document.querySelector('.ProseMirror p')!.firstChild!
  const text = node.textContent ?? ''
  const range = document.createRange()
  range.setStart(node, text.indexOf(word))
  range.setEnd(node, text.indexOf(word) + word.length)
  const selection = window.getSelection()!
  selection.removeAllRanges()
  selection.addRange(range)
  document.dispatchEvent(new Event('selectionchange'))
  await new Promise((resolve) => setTimeout(resolve, 50))
}

describe('link the selected text', () => {
  it('⌘K turns the selection into a wikilink to the picked note, keeping the text', async () => {
    const handle = await renderToday()
    await selectWord('startup')
    await userEvent.keyboard(`{${mod}>}k{/${mod}}`)
    const input = page.getByPlaceholder('Search notes or paste a link')
    await expect.element(input).toHaveValue('startup')
    await userEvent.keyboard('Captoo')
    // Same-name notes read apart by type and folder.
    await expect.element(page.getByText('Company · Projects › Captoo')).toBeVisible()
    await expect.element(page.getByText('Areas', { exact: true })).toBeVisible()
    await page.getByText('Company · Projects › Captoo').click()
    await expect
      .poll(() => handle.getMarkdown())
      .toMatch(/Ship the \[\[Projects\/Captoo\/Captoo\|startup\]\] pitch\./)
  })

  it('links the selection to a pasted web address', async () => {
    const handle = await renderToday()
    await selectWord('pitch')
    await userEvent.keyboard(`{${mod}>}k{/${mod}}`)
    await expect.element(page.getByPlaceholder('Search notes or paste a link')).toBeVisible()
    await userEvent.keyboard('craft.do')
    await expect.element(page.getByText('Link to web page')).toBeVisible()
    await userEvent.keyboard('{Enter}')
    await expect
      .poll(() => handle.getMarkdown())
      .toContain('Ship the startup [pitch](https://craft.do).')
  })

  it('shows the Link bubble under a selection and opens the picker from it', async () => {
    await renderToday()
    await selectWord('Ship')
    const bubble = page.getByRole('button', { name: 'Link' })
    await expect.element(bubble).toBeVisible()
    await bubble.click()
    await expect.element(page.getByPlaceholder('Search notes or paste a link')).toHaveValue('Ship')
  })

  it('⌘⇧L links the word at the caret, ⌥ takes the next word, and offers a new note', async () => {
    const handle = await renderToday()
    await caretIn('startup')
    await userEvent.keyboard(`{${mod}>}{Shift>}l{/Shift}{/${mod}}`)
    const input = page.getByPlaceholder('Search notes or paste a link')
    await expect.element(input).toHaveValue('startup')
    await expect.element(page.getByText('Link “startup” to')).toBeVisible()
    await userEvent.keyboard('{Alt}')
    await expect.element(input).toHaveValue('startup pitch')
    await expect.element(page.getByText('Link “startup pitch” to')).toBeVisible()
    await page.getByText('New note “startup pitch”').click()
    await expect.poll(() => handle.getMarkdown()).toContain('Ship the [[startup pitch]].')
  })

  it('a force click on a word opens the picker on it', async () => {
    await renderToday()
    await pmRoot.getByText('Ship the startup pitch.').click()
    const box = wordBox('pitch')
    document.querySelector('.ProseMirror')!.dispatchEvent(
      new MouseEvent('webkitmouseforcedown', {
        bubbles: true,
        cancelable: true,
        clientX: box.left + box.width / 2,
        clientY: box.top + box.height / 2,
      }),
    )
    await expect.element(page.getByPlaceholder('Search notes or paste a link')).toHaveValue('pitch')
  })
})

/** The on-screen box of `word` in the paragraph. */
function wordBox(word: string): DOMRect {
  const node = document.querySelector('.ProseMirror p')!.firstChild!
  const start = (node.textContent ?? '').indexOf(word)
  const range = document.createRange()
  range.setStart(node, start)
  range.setEnd(node, start + word.length)
  return range.getBoundingClientRect()
}

/** Put the caret in the middle of `word`, with nothing selected. */
async function caretIn(word: string): Promise<void> {
  await pmRoot.getByText('Ship the startup pitch.').click()
  const node = document.querySelector('.ProseMirror p')!.firstChild!
  const at = (node.textContent ?? '').indexOf(word) + 2
  const range = document.createRange()
  range.setStart(node, at)
  range.setEnd(node, at)
  const selection = window.getSelection()!
  selection.removeAllRanges()
  selection.addRange(range)
  document.dispatchEvent(new Event('selectionchange'))
  await new Promise((resolve) => setTimeout(resolve, 50))
}

describe('peek a linked note', () => {
  async function renderLinked(onWikiLinkPeek: (target: string, anchor: HTMLElement) => void) {
    await render(
      <NoteEditor
        initialContent={'# Today\n\nAsk [[Captoo]] about timing.\n'}
        onWikilinkSearch={async () => []}
        onWikiLinkPeek={onWikiLinkPeek}
      />,
    )
    const link = pmRoot.getByTestId('wikilink')
    await expect.element(link).toBeVisible()
    return link.element() as HTMLElement
  }

  it('⌥-click on a [[link]] peeks its note instead of following it', async () => {
    const peek = vi.fn()
    const link = await renderLinked(peek)
    await userEvent.keyboard('{Alt>}')
    await userEvent.click(link)
    await userEvent.keyboard('{/Alt}')
    expect(peek).toHaveBeenCalledWith('Captoo', expect.any(HTMLElement))
  })

  it('a force click on a [[link]] peeks its note', async () => {
    const peek = vi.fn()
    const link = await renderLinked(peek)
    const box = link.getBoundingClientRect()
    link.dispatchEvent(
      new MouseEvent('webkitmouseforcedown', {
        bubbles: true,
        cancelable: true,
        clientX: box.left + box.width / 2,
        clientY: box.top + box.height / 2,
      }),
    )
    expect(peek).toHaveBeenCalledWith('Captoo', expect.any(HTMLElement))
    await expect
      .element(page.getByPlaceholder('Search notes or paste a link'))
      .not.toBeInTheDocument()
  })
})
