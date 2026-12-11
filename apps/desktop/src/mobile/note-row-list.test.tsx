import { useState, type ReactElement } from 'react'
import { QueryClient, QueryClientProvider } from '@tanstack/react-query'
import { render } from 'vitest-browser-react'
import { beforeEach, describe, expect, it, vi } from 'vitest'
import { NoteRowList } from './note-row-list'
import { SwipeableNoteRow, type NoteRowModel } from './swipeable-note-row'
import { LONG_PRESS_MS } from './use-long-press'
import { act } from '@/test-utils/act'

vi.mock('@/providers/settings-provider', () => ({
  useSettings: () => ({
    settings: { dateFormat: 'mdy', timeFormat: '12h', allNotesSort: 'updated-desc' },
  }),
}))
vi.mock('@/providers/graph-provider', () => ({
  useGraph: () => ({ graph: { root: '/g', name: 'g', generation: 1 } }),
}))
vi.mock('@/mobile/use-reduced-motion', () => ({ usePrefersReducedMotion: () => true }))
vi.mock('@/lib/read-existing-note-source', () => ({
  readExistingNoteSource: async () => '# Alpha\n\nFirst line',
}))

const onOpen = vi.fn()
const onTogglePin = vi.fn()
const onDelete = vi.fn()
const onMove = vi.fn()

function row(overrides: Partial<NoteRowModel> = {}): NoteRowModel {
  return {
    path: 'notes/alpha.md',
    titleSegments: [{ text: 'Alpha', highlighted: false }],
    mtime: new Date(2020, 0, 1).getTime(),
    isPinned: false,
    canDelete: true,
    snippet: [{ text: 'First line', highlighted: false }],
    ...overrides,
  }
}

function SwipeHarness({ note = row() }: { note?: NoteRowModel }): ReactElement {
  const [revealed, setRevealed] = useState(false)
  return (
    <div style={{ width: 360 }}>
      <SwipeableNoteRow
        row={note}
        revealed={revealed}
        onReveal={() => setRevealed(true)}
        onClose={() => setRevealed(false)}
        onBeginInteraction={() => {}}
        onOpen={onOpen}
        onTogglePin={onTogglePin}
        onMove={onMove}
        onDelete={onDelete}
      />
    </div>
  )
}

async function pointer(
  node: Element,
  type: 'pointerdown' | 'pointermove' | 'pointerup',
  clientX: number,
  clientY: number,
): Promise<void> {
  await act(() => {
    node.dispatchEvent(
      new PointerEvent(type, {
        bubbles: true,
        cancelable: true,
        pointerType: 'touch',
        isPrimary: true,
        pointerId: 1,
        clientX,
        clientY,
      }),
    )
  })
}

async function swipe(
  surface: Element,
  from: { x: number; y: number },
  to: { x: number; y: number },
): Promise<void> {
  await pointer(surface, 'pointerdown', from.x, from.y)
  await pointer(surface, 'pointermove', to.x, to.y)
  await pointer(surface, 'pointerup', to.x, to.y)
  // A real touch sequence synthesizes a click after pointerup; dispatchEvent
  // does not, so mirror it to exercise the row's drag-click suppression.
  const touchSurface = surface as HTMLElement
  touchSurface.click()
}

function translateX(element: Element): number {
  return new DOMMatrixReadOnly(getComputedStyle(element).transform).m41
}

beforeEach(() => {
  onOpen.mockReset()
  onTogglePin.mockReset()
  onDelete.mockReset()
})

describe('NoteRowList', () => {
  it('renders title search matches with the snippet highlight treatment', async () => {
    const row: NoteRowModel = {
      path: 'notes/tim-maccaw.md',
      titleSegments: [
        { text: 'Tim Mac', highlighted: true },
        { text: 'Caw', highlighted: false },
      ],
      mtime: new Date(2020, 0, 1).getTime(),
      isPinned: false,
      canDelete: true,
      snippet: [],
    }

    const view = await render(<NoteRowList rows={[row]} onOpen={() => {}} onDeleted={() => {}} />)
    const match = view.getByText('Tim Mac')

    await expect.element(match).toBeInTheDocument()
    await vi.waitFor(() => expect(match.element().tagName).toBe('MARK'))
    await expect.element(match).toHaveClass('bg-primary/15')
    await expect.element(view.getByRole('button')).toHaveTextContent('Tim MacCaw')
  })

  it('lists loose files among the notes by date, as rows', async () => {
    const deck = {
      path: 'Decks/deck.pdf',
      name: 'deck.pdf',
      extension: 'pdf',
      kind: 'pdf' as const,
      size: 2048,
      modifiedMs: new Date(2020, 0, 2).getTime(),
    }
    const onOpenFile = vi.fn()
    const view = await render(
      <NoteRowList
        rows={[
          row({
            path: 'notes/new.md',
            titleSegments: [{ text: 'Newer', highlighted: false }],
            mtime: new Date(2020, 0, 3).getTime(),
          }),
          row(),
        ]}
        files={[deck]}
        onOpen={() => {}}
        onOpenFile={onOpenFile}
        onDeleted={() => {}}
      />,
    )
    await expect.element(view.getByRole('button', { name: /deck/ })).toBeInTheDocument()
    const labels = view
      .getByRole('button')
      .elements()
      .map((element) => element.textContent ?? '')
    expect(labels.findIndex((text) => text.includes('Newer'))).toBeLessThan(
      labels.findIndex((text) => text.includes('deck')),
    )
    expect(labels.findIndex((text) => text.includes('deck'))).toBeLessThan(
      labels.findIndex((text) => text.includes('Alpha')),
    )
    await view.getByRole('button', { name: /deck/ }).click()
    expect(onOpenFile).toHaveBeenCalledWith('Decks/deck.pdf')
  })

  it('tracks a leftward touch and reveals move, pin and delete actions', async () => {
    const view = await render(<SwipeHarness />)
    const surface = view.getByRole('button', { name: /Alpha.*First line/ }).element()
    const rect = surface.getBoundingClientRect()

    await swipe(
      surface,
      { x: rect.right - 20, y: rect.top + 32 },
      { x: rect.right - 240, y: rect.top + 32 },
    )

    await expect.element(view.getByRole('button', { name: 'Move Alpha' })).toBeInTheDocument()
    await expect.element(view.getByRole('button', { name: 'Pin Alpha' })).toBeInTheDocument()
    await expect.element(view.getByRole('button', { name: 'Delete Alpha' })).toBeInTheDocument()
    expect(translateX(surface)).toBe(-204)
    expect(onOpen).not.toHaveBeenCalled()
  })

  it('leaves vertical scrolling in control and keeps the actions closed', async () => {
    const view = await render(<SwipeHarness />)
    const surface = view.getByRole('button', { name: /Alpha.*First line/ }).element()
    const rect = surface.getBoundingClientRect()

    await swipe(
      surface,
      { x: rect.right - 20, y: rect.top + 12 },
      { x: rect.right - 22, y: rect.top + 52 },
    )

    expect(view.getByRole('button', { name: 'Delete Alpha' }).query()).toBeNull()
    expect(translateX(surface)).toBe(0)
  })

  it('closes an open row when its note surface is tapped', async () => {
    const view = await render(<SwipeHarness />)
    const surface = view.getByRole('button', { name: /Alpha.*First line/ }).element()
    const rect = surface.getBoundingClientRect()

    await swipe(
      surface,
      { x: rect.right - 20, y: rect.top + 32 },
      { x: rect.right - 240, y: rect.top + 32 },
    )
    await view.getByRole('button', { name: /Alpha.*First line/ }).click()

    await vi.waitFor(() => {
      expect(view.getByRole('button', { name: 'Delete Alpha' }).query()).toBeNull()
    })
    expect(onOpen).not.toHaveBeenCalled()
  })

  it('runs the revealed delete action without opening the note', async () => {
    const view = await render(<SwipeHarness />)
    const surface = view.getByRole('button', { name: /Alpha.*First line/ }).element()
    const rect = surface.getBoundingClientRect()
    await swipe(
      surface,
      { x: rect.right - 20, y: rect.top + 32 },
      { x: rect.right - 240, y: rect.top + 32 },
    )

    await view.getByRole('button', { name: 'Delete Alpha' }).click()

    expect(onDelete).toHaveBeenCalledOnce()
    expect(onOpen).not.toHaveBeenCalled()
  })

  it('opens Move to from the revealed move action', async () => {
    const view = await render(<SwipeHarness />)
    const surface = view.getByRole('button', { name: /Alpha.*First line/ }).element()
    const rect = surface.getBoundingClientRect()
    await swipe(
      surface,
      { x: rect.right - 20, y: rect.top + 32 },
      { x: rect.right - 240, y: rect.top + 32 },
    )

    await view.getByRole('button', { name: 'Move Alpha' }).click()

    expect(onMove).toHaveBeenCalledOnce()
    expect(onOpen).not.toHaveBeenCalled()
  })

  it('does not offer move or delete for a daily note', async () => {
    const view = await render(
      <SwipeHarness note={row({ path: 'daily/2026-08-15.md', canDelete: false })} />,
    )
    const surface = view.getByRole('button', { name: /Alpha.*First line/ }).element()
    const rect = surface.getBoundingClientRect()
    await swipe(
      surface,
      { x: rect.right - 20, y: rect.top + 32 },
      { x: rect.right - 90, y: rect.top + 32 },
    )

    await expect.element(view.getByRole('button', { name: 'Pin Alpha' })).toBeInTheDocument()
    expect(view.getByRole('button', { name: 'Move Alpha' }).query()).toBeNull()
    expect(view.getByRole('button', { name: 'Delete Alpha' }).query()).toBeNull()
  })

  it('recovers when a pre-threshold touch is abandoned outside the row', async () => {
    const view = await render(<SwipeHarness />)
    const surface = view.getByRole('button', { name: /Alpha.*First line/ }).element()
    const rect = surface.getBoundingClientRect()

    // No move/up reaches the row for this first armed touch.
    await pointer(surface, 'pointerdown', rect.right - 20, rect.top + 32)
    await swipe(
      surface,
      { x: rect.right - 20, y: rect.top + 32 },
      { x: rect.right - 240, y: rect.top + 32 },
    )

    await expect.element(view.getByRole('button', { name: 'Delete Alpha' })).toBeInTheDocument()
  })

  it('lifts a held row into its peek with the quick actions', async () => {
    const view = await render(
      <QueryClientProvider client={new QueryClient()}>
        <NoteRowList rows={[row()]} onOpen={onOpen} onDeleted={() => {}} />
      </QueryClientProvider>,
    )
    const rowButton = view.getByRole('button', { name: /Alpha.*First line/ })
    await expect.element(rowButton).toBeInTheDocument()
    const surface = rowButton.element()
    const rect = surface.getBoundingClientRect()

    await pointer(surface, 'pointerdown', rect.left + 40, rect.top + 32)
    await expect
      .element(view.getByRole('dialog', { name: 'Alpha' }), { timeout: 2000 })
      .toBeInTheDocument()
    await pointer(surface, 'pointerup', rect.left + 40, rect.top + 32)

    for (const action of ['Open', 'Pin', 'Move to…', 'Copy Link', 'Share', 'Delete']) {
      await expect.element(view.getByRole('button', { name: action, exact: true })).toBeVisible()
    }
    await view.getByRole('button', { name: 'Open', exact: true }).click()
    expect(onOpen).toHaveBeenCalledWith('notes/alpha.md')
  })

  it('lets a moving finger scroll instead of lifting the row', async () => {
    const view = await render(
      <QueryClientProvider client={new QueryClient()}>
        <NoteRowList rows={[row()]} onOpen={onOpen} onDeleted={() => {}} />
      </QueryClientProvider>,
    )
    const rowButton = view.getByRole('button', { name: /Alpha.*First line/ })
    await expect.element(rowButton).toBeInTheDocument()
    const surface = rowButton.element()
    const rect = surface.getBoundingClientRect()

    await pointer(surface, 'pointerdown', rect.left + 40, rect.top + 32)
    await pointer(surface, 'pointermove', rect.left + 40, rect.top + 60)
    await new Promise((resolve) => setTimeout(resolve, LONG_PRESS_MS + 100))

    expect(view.getByRole('dialog').query()).toBeNull()
  })
})
