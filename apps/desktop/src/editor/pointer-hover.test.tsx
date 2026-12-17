import { useRef, type ReactElement } from 'react'
import { describe, expect, it, vi } from 'vitest'
import { page } from 'vitest/browser'
import { render } from 'vitest-browser-react'
import { expectLocatorToHaveCount } from '@/test-utils/expect'
import '@/test-utils/locator'
import { hover, unhover } from '@/test-utils/mouse'
import { NoteEditor } from './note-editor'
import { useEditorHoverRelease } from './pointer-hover'

/** Hover that the pointer did not cause opens nothing and measures nothing. */

const pmRoot = page.locate('.ProseMirror')

/** Longer than the link card's own delay before it opens. */
const CARD_HAD_TIME_MS = 600
/** Longer than the once-a-second poll a handle left open runs on a hidden note. */
const POLL_HAD_TIME_MS = 1300

function wait(ms: number): Promise<void> {
  return new Promise((resolve) => setTimeout(resolve, ms))
}

function Linked(): ReactElement {
  return (
    <NoteEditor
      initialContent={'Plain text\n\nsee [[Note]] here'}
      renderWikilinkHoverCard={() => <div data-testid="kore-hover-body">Preview</div>}
    />
  )
}

/** A note as the pane keeps it: on screen, or drawn but hidden behind another. */
function Kept({ hidden }: { hidden: boolean }): ReactElement {
  const ref = useRef<HTMLDivElement>(null)
  useEditorHoverRelease(ref, hidden)
  return (
    <div className="relative h-64">
      <div
        ref={ref}
        data-testid="note"
        className={hidden ? 'kore-warm-note' : 'h-full'}
        inert={hidden}
      >
        <NoteEditor initialContent="Hello" blockHandle={true} />
      </div>
    </div>
  )
}

describe('a resting pointer', () => {
  it('opens no card for a link that comes under it, until it moves', async () => {
    await unhover()
    await render(<Linked />)
    const rest = await hover(pmRoot.getByText('Plain text'))
    const link = pmRoot.getByTestId('wikilink').element()
    // What the engine sends when a scroll brings the link under the pointer:
    // an over on the link, at the place the pointer never left.
    link.dispatchEvent(
      new MouseEvent('mouseover', { bubbles: true, clientX: rest.x, clientY: rest.y }),
    )
    await wait(CARD_HAD_TIME_MS)
    await expectLocatorToHaveCount(page.getByTestId('kore-hover-body'), 0)

    // The pointer stirs on the link: now it is a hover.
    link.dispatchEvent(
      new MouseEvent('mousemove', { bubbles: true, clientX: rest.x + 1, clientY: rest.y }),
    )
    await expect.element(page.getByTestId('kore-hover-body'), { timeout: 5_000 }).toBeVisible()
  })

  it('still opens the card of a link it moves onto', async () => {
    await unhover()
    await render(<Linked />)
    await hover(pmRoot.getByTestId('wikilink'))
    await expect.element(page.getByTestId('kore-hover-body'), { timeout: 5_000 }).toBeVisible()
  })
})

describe('a note that leaves the screen', () => {
  it('lets go of its block handle and is not measured again', async () => {
    await unhover()
    const view = await render(<Kept hidden={false} />)
    await hover(pmRoot.getByText('Hello'))
    const handle = page.getByTestId('block-handle')
    await expect.element(handle).toBeVisible()
    // On the grip the pointer is off the text, so hiding the note sends the
    // editor no leave of its own: only the release tells it.
    await hover(page.getByTestId('block-handle-drag'))
    await expect.element(handle).toHaveAttribute('data-state', 'open')

    const note = page.getByTestId('note').element()
    const reads = vi.spyOn(Element.prototype, 'getBoundingClientRect')
    await view.rerender(<Kept hidden={true} />)
    await expect.element(handle).toHaveAttribute('data-state', 'closed')
    await wait(POLL_HAD_TIME_MS)
    const readsInNote = reads.mock.contexts.filter((element) => note.contains(element as Node))
    reads.mockRestore()
    expect(readsInNote).toHaveLength(0)
  })
})
