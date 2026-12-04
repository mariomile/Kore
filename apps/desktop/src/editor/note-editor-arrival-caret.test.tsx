import { describe, expect, it } from 'vitest'
import { page } from 'vitest/browser'
import { render } from 'vitest-browser-react'
import '@/test-utils/locator'
import { NoteEditor, type NoteEditorHandle } from './note-editor'

const pmRoot = page.locate('.ProseMirror')

async function mount(markdown: string): Promise<NoteEditorHandle> {
  let handle: NoteEditorHandle | null = null
  await render(
    <div data-testid="scroller" style={{ height: 300, overflow: 'auto' }}>
      <NoteEditor
        initialContent={markdown}
        handleRef={(grabbed) => {
          handle = grabbed
        }}
      />
    </div>,
  )
  await expect.element(pmRoot).toBeInTheDocument()
  return handle!
}

describe('NoteEditorHandle.placeArrivalCaret', () => {
  it('puts the caret at the end of the title line', async () => {
    const handle = await mount('# Weekly review\n\nBody text\n')
    handle.placeArrivalCaret?.('title-end')
    const end = 1 + 'Weekly review'.length
    expect(handle.getSelection?.()).toEqual({ type: 'text', anchor: end, head: end })
  })

  it('starts at the top when the note has no title line', async () => {
    const handle = await mount('Body first\n\n# Later heading\n')
    handle.setSelection('end')
    handle.placeArrivalCaret?.('title-end')
    expect(handle.getSelection?.()).toEqual({ type: 'text', anchor: 1, head: 1 })
  })

  it('restores a saved selection, clamped when the note got shorter', async () => {
    const handle = await mount('# Title\n\nFirst line of the body\n')
    handle.placeArrivalCaret?.({ type: 'text', anchor: 12, head: 16 })
    expect(handle.getSelection?.()).toEqual({ type: 'text', anchor: 12, head: 16 })
    handle.placeArrivalCaret?.({ type: 'text', anchor: 500, head: 500 })
    handle.insertMarkdown('!')
    expect(handle.getMarkdown()).toBe('# Title\n\nFirst line of the body!\n')
  })

  it('scrolls only to bring a saved caret into view, never for the title', async () => {
    const lines = Array.from({ length: 200 }, (_, index) => `Line ${index}`).join('\n\n')
    const handle = await mount(`# Long\n\n${lines}\n`)
    const scroller = page.getByTestId('scroller').element()
    // NotePane focuses the editor first, as here.
    handle.focus()
    scroller.scrollTop = 400
    handle.placeArrivalCaret?.('title-end')
    expect(scroller.scrollTop).toBe(400)
    handle.placeArrivalCaret?.({ type: 'text', anchor: 2000, head: 2000 })
    expect(scroller.scrollTop).toBeGreaterThan(400)
  })
})
