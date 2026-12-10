import { createRef } from 'react'
import { describe, expect, it, vi } from 'vitest'
import { page } from 'vitest/browser'
import { render } from 'vitest-browser-react'
import { DEFAULT_SETTINGS } from '@kore/core'
import '@/test-utils/locator'
import { LinkPasteLooks } from './link-paste-looks'
import { NoteEditor, type NoteEditorHandle } from './note-editor'

/**
 * A web address pasted alone on an empty line takes its site's look from
 * Settings, Links; one Undo turns it back into the bare address.
 */

const settings = { ...DEFAULT_SETTINGS, pasteLinkLookOther: 'plain' as const }

vi.mock('@/providers/settings-provider', () => ({
  useSettings: () => ({ settings, updateSettings: () => {} }),
}))

const pmRoot = page.locate('.ProseMirror')

function paste(text: string): void {
  const clipboard = new DataTransfer()
  clipboard.setData('text/plain', text)
  pmRoot
    .element()
    .dispatchEvent(
      new ClipboardEvent('paste', { bubbles: true, cancelable: true, clipboardData: clipboard }),
    )
}

async function editor(markdown: string) {
  const handle = createRef<NoteEditorHandle>()
  await render(
    <NoteEditor initialContent={markdown} handleRef={handle}>
      <LinkPasteLooks />
    </NoteEditor>,
  )
  await pmRoot.click()
  return handle
}

describe('LinkPasteLooks', () => {
  it('previews a pasted YouTube link and undoes back to the address', async () => {
    const handle = await editor('')
    paste('https://youtu.be/dQw4w9WgXcQ')
    await expect
      .poll(() => handle.current?.getMarkdown().trim())
      .toBe('![](https://youtu.be/dQw4w9WgXcQ)')
    handle.current?.undo()
    await expect
      .poll(() => handle.current?.getMarkdown().trim())
      .toBe('https://youtu.be/dQw4w9WgXcQ')
  })

  it('writes another page in the look Settings chose', async () => {
    const handle = await editor('')
    paste('https://stripe.com/pricing')
    await expect
      .poll(() => handle.current?.getMarkdown().trim())
      .toBe('<https://stripe.com/pricing>')
  })

  it('pastes as usual inside words', async () => {
    const handle = await editor('see ')
    paste('https://youtu.be/dQw4w9WgXcQ')
    await expect.poll(() => handle.current?.getMarkdown()).toContain('see ')
    expect(handle.current?.getMarkdown()).not.toContain('![](')
  })
})
