import { beforeEach, describe, expect, it, vi } from 'vitest'
import { page } from 'vitest/browser'
import { render } from 'vitest-browser-react'
import { useLayoutEffect, useState, type ReactElement } from 'react'
import '@/test-utils/locator'
import { noteArrived } from '@/lib/responsiveness-log'
import { NoteArrival, arrivesWhole, hasArrivingNote } from './note-arrival'
import { NoteEditor } from './note-editor'
import { NoteInlineTitle } from './note-inline-title'

vi.mock('@/lib/responsiveness-log', () => ({ noteArrived: vi.fn() }))

beforeEach(() => {
  vi.mocked(noteArrived).mockClear()
})

const pane = page.getByTestId('pane')
const title = page.locate('.kore-inline-title')

/** A note of a few lines, and one of some fifty thousand characters. */
const SHORT = 'Body first, with no title line.\n'
const LONG = `${'A sentence of a book of highlights. '.repeat(1400)}\n`

/** A pane as NotePane builds one: the editor inside the element that arrives whole. */
function Pane({
  open,
  content = SHORT,
  className,
}: {
  open: boolean
  content?: string
  className?: string
}): ReactElement {
  return (
    <div data-testid="pane" className={className} {...arrivesWhole}>
      {open ? (
        <NoteEditor initialContent={content}>
          <NoteInlineTitle title="Reading list" indexedName={null} rename={null} />
          <NoteArrival />
        </NoteEditor>
      ) : null}
    </div>
  )
}

/** A pane whose editor is gone again before it could finish arriving. */
function Fleeting(): ReactElement {
  const [open, setOpen] = useState(true)
  useLayoutEffect(() => {
    // In the commit that mounted the editor, so no task of its own has run
    // yet. Once, on mount: it cannot loop.
    // eslint-disable-next-line react-hooks/set-state-in-effect
    setOpen(false)
  }, [])
  return <Pane open={open} />
}

/**
 * What happens to the pane as its note opens, one list per task: the
 * `editor` going in, the pane `held` back, the `title` drawn, the pane
 * `shown`. No frame is painted inside a task.
 */
function watchArrival(element: Element): string[][] {
  const tasks: string[][] = []
  const drew = (node: Node, selector: string): boolean =>
    node instanceof Element && (node.matches(selector) || node.querySelector(selector) !== null)
  new MutationObserver((records) => {
    const steps: string[] = []
    for (const record of records) {
      if (record.type === 'attributes') {
        steps.push(record.oldValue === null ? 'held' : 'shown')
        continue
      }
      for (const node of record.addedNodes) {
        if (drew(node, '.meowdown')) steps.push('editor')
        if (drew(node, '.kore-inline-title')) steps.push('title')
      }
    }
    if (steps.length > 0) tasks.push(steps)
  }).observe(element, {
    attributeFilter: ['data-note-arriving'],
    attributeOldValue: true,
    childList: true,
    subtree: true,
  })
  return tasks
}

describe('NoteArrival', () => {
  it('holds a note back as its editor mounts, and shows it with its name drawn', async () => {
    const view = await render(<Pane open={false} />)
    const tasks = watchArrival(pane.element())

    await view.rerender(<Pane open />)
    await expect.element(title).toHaveTextContent('Reading list')
    await expect.element(pane).toBeVisible()

    expect(tasks).toEqual([
      ['editor', 'held'],
      ['title', 'shown'],
    ])
    expect(hasArrivingNote(document)).toBe(false)
    expect(noteArrived).toHaveBeenCalledExactlyOnceWith(pane.element())
  })

  it('shows a long note as soon as it is drawn, and still says when it is whole', async () => {
    const view = await render(<Pane open={false} />)
    const tasks = watchArrival(pane.element())

    await view.rerender(<Pane open content={LONG} />)
    await expect.element(title).toHaveTextContent('Reading list')

    expect(tasks).toEqual([['editor'], ['title']])
    expect(noteArrived).toHaveBeenCalledExactlyOnceWith(pane.element())
  })

  it('settles a note page in as it shows, never while it is held back', async () => {
    const view = await render(<Pane open={false} className="kore-note-entrance" />)
    const element = pane.element()
    const entrances: string[] = []
    new MutationObserver(() => {
      entrances.push(getComputedStyle(element).animationName)
    }).observe(element, { attributeFilter: ['data-note-arriving'] })

    await view.rerender(<Pane open className="kore-note-entrance" />)
    await expect.element(title).toHaveTextContent('Reading list')

    expect(entrances).toEqual(['none', 'kore-page-enter-a'])
  })

  it('lets go of a pane whose editor left before it arrived', async () => {
    await render(<Fleeting />)
    await expect.element(pane).toBeInTheDocument()
    expect(hasArrivingNote(document)).toBe(false)
    // The fallback that would have shown it has had its turn by now.
    await new Promise((resolve) => setTimeout(resolve, 50))
    expect(noteArrived).not.toHaveBeenCalled()
  })
})
