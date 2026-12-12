import type { ReactElement, ReactNode } from 'react'
import { cleanup, renderHook } from 'vitest-browser-react'
import { afterEach, describe, expect, it, vi } from 'vitest'
import { RouterProvider, useRouter } from './router'
import { ScrollRestored } from './scroll-restore'

const NOTE = { kind: 'note', path: 'notes/long.md' } as const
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

/** The router driving {@link Pages}, opened on the note. */
function openNote() {
  return renderHook(() => useRouter(), {
    wrapper: ({ children }: { children: ReactNode }) => (
      <RouterProvider initialRoute={NOTE}>
        <Pages />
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

/** Read the note down to `offset`, leave for another page and come Back. */
async function scrollLeaveAndComeBack(
  { result, act }: Awaited<ReturnType<typeof openNote>>,
  offset: number,
): Promise<void> {
  await noteArrives()
  page().scrollTop = offset
  await vi.waitFor(() => expect(result.current.savedScroll()).toBe(offset))
  await act(() => result.current.navigate({ kind: 'allNotes', filter: { kind: 'all' } }))
  await act(() => result.current.back())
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

    // Two frames: long enough for a restore still running to have moved it.
    await new Promise<void>((resolve) =>
      requestAnimationFrame(() => requestAnimationFrame(() => resolve())),
    )
    expect(page().scrollTop).toBe(0)
  })
})
