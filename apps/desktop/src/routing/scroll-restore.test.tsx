import type { ReactElement, ReactNode } from 'react'
import { cleanup, renderHook } from 'vitest-browser-react'
import { afterEach, describe, expect, it, vi } from 'vitest'
import { RouterFreeze, RouterProvider, useRouter } from './router'
import { ScrollRestored } from './scroll-restore'

const NOTE = { kind: 'note', path: 'notes/long.md' } as const
const ELSEWHERE = { kind: 'allNotes', filter: { kind: 'all' } } as const
const NOTE_HEIGHT = 3000

/**
 * A note page as the Mac draws one: built again from nothing each time its
 * route is shown, and only a placeholder until its note has been read.
 */
function Pages(): ReactElement {
  const { route } = useRouter()
  if (route.kind !== 'note') {
    return <div />
  }
  return (
    <ScrollRestored className="h-40 overflow-auto">
      <div data-testid="content" className="h-5" />
    </ScrollRestored>
  )
}

/**
 * A note of the pane's warm set, which keeps the scroll it has on an entry
 * that saved none. While `kept` it stays built, hidden, when another page
 * shows; otherwise it has left the set by then and is built again from
 * nothing.
 */
function WarmSetPages({ kept }: { kept: boolean }): ReactElement {
  const { route } = useRouter()
  const shown = route.kind === 'note'
  if (!shown && !kept) {
    return <div />
  }
  return (
    <div className={shown ? undefined : 'invisible'}>
      <RouterFreeze frozen={!shown}>
        <ScrollRestored keepUnsavedEntries className="h-40 overflow-auto">
          <div data-testid="content" className="h-5" />
        </ScrollRestored>
      </RouterFreeze>
    </div>
  )
}

/** The router driving `pages`, opened on the note. */
function openNote(pages: ReactElement = <Pages />) {
  return renderHook(() => useRouter(), {
    wrapper: ({ children }: { children: ReactNode }) => (
      <RouterProvider initialRoute={NOTE}>
        {pages}
        {children}
      </RouterProvider>
    ),
  })
}

/** The note page's scroll container, as it stands now. */
function page(): HTMLElement {
  return document.querySelector<HTMLElement>('[data-testid="content"]')!.parentElement!
}

/** The note has been read: the placeholder grows to the note's full height. */
async function noteArrives(): Promise<void> {
  const container = page()
  ;(container.firstElementChild as HTMLElement).style.height = `${NOTE_HEIGHT}px`
  // The growth lands a frame late under reduced motion (a 0.01 ms transition).
  await vi.waitFor(() => expect(container.scrollHeight).toBe(NOTE_HEIGHT))
}

type OpenNote = Awaited<ReturnType<typeof openNote>>

/** Read the note down to `offset`. */
async function readDownTo({ result }: OpenNote, offset: number): Promise<void> {
  await noteArrives()
  page().scrollTop = offset
  await vi.waitFor(() => expect(result.current.savedScroll()).toBe(offset))
}

/** Read the note down to `offset`, leave for another page and come Back. */
async function scrollLeaveAndComeBack(router: OpenNote, offset: number): Promise<void> {
  await readDownTo(router, offset)
  await router.act(() => router.result.current.navigate(ELSEWHERE))
  await router.act(() => router.result.current.back())
}

/**
 * Open the note a second time through a link, read that visit down to
 * `offset`, then go Back to the first visit, which was never scrolled.
 */
async function readALaterVisitAndGoBackToTheFirst(router: OpenNote, offset: number): Promise<void> {
  const { result, act } = router
  await act(() => result.current.navigate(ELSEWHERE))
  await act(() => result.current.navigate(NOTE))
  await readDownTo(router, offset)
  await act(() => result.current.back())
  await act(() => result.current.back())
  await noteArrives()
}

/** Leave the note through a link and return through its tab. */
async function leaveAndReturnThroughTheTab({ result, act }: OpenNote): Promise<void> {
  await act(() => result.current.navigate(ELSEWHERE))
  await act(() => result.current.navigate(NOTE, { restoreSurface: true }))
  await noteArrives()
}

/** Two frames: long enough for a restore still running to have moved the page. */
function twoFrames(): Promise<void> {
  return new Promise<void>((resolve) =>
    requestAnimationFrame(() => requestAnimationFrame(() => resolve())),
  )
}

afterEach(async () => {
  await cleanup()
})

describe('ScrollRestored', () => {
  it('returns a remounted page to its offset once its content has arrived', async () => {
    const router = await openNote()
    await scrollLeaveAndComeBack(router, 700)
    // Still the placeholder: nothing to scroll yet.
    expect(page().scrollTop).toBe(0)

    await noteArrives()

    await vi.waitFor(() => expect(page().scrollTop).toBe(700))
    expect(router.result.current.savedScroll()).toBe(700)
  })

  it('leaves the page to a reader who scrolls before the content arrives', async () => {
    const router = await openNote()
    await scrollLeaveAndComeBack(router, 700)

    page().dispatchEvent(new WheelEvent('wheel', { bubbles: true, deltaY: 40 }))
    await noteArrives()

    await twoFrames()
    expect(page().scrollTop).toBe(0)
  })

  it('a note built again at its top by Back returns to its top through its tab', async () => {
    const router = await openNote(<WarmSetPages kept={false} />)
    await readALaterVisitAndGoBackToTheFirst(router, 640)
    expect(page().scrollTop).toBe(0)

    await leaveAndReturnThroughTheTab(router)

    await twoFrames()
    expect(page().scrollTop).toBe(0)
  })

  it('a warm note Back left where it stood returns there through its tab', async () => {
    const router = await openNote(<WarmSetPages kept />)
    await readALaterVisitAndGoBackToTheFirst(router, 640)
    expect(page().scrollTop).toBe(640)

    await leaveAndReturnThroughTheTab(router)

    expect(router.result.current.savedScroll()).toBe(640)
    expect(page().scrollTop).toBe(640)
  })
})
