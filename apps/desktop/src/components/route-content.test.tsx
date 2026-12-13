import { QueryClient, QueryClientProvider } from '@tanstack/react-query'
import { cleanup, render } from 'vitest-browser-react'
import { page } from 'vitest/browser'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import type { ReactElement } from 'react'
import { setBridge, upsertFrontmatter } from '@kore/core'
import { PaletteProvider, usePalette } from '@/components/command-palette/palette-provider'
import { flushOpenDocuments } from '@/editor/open-documents'
import type { NoteEditorHandle } from '@/editor/note-editor'
import { RouterProvider, useRouter } from '@/routing/router'
import type { Route } from '@/routing/route'
import { setPlatformSurface } from '@/lib/platform-surface'
import '@/test-utils/locator'
import { RouteContent } from './route-content'
import { NavigateArrows } from './sidebar/navigate-arrows'
import { act } from '@/test-utils/act'

/**
 * The route → view seam (Plan 06): non-daily notes must be just as editable as
 * daily ones. These tests drive the real router → RouteContent → NotePane →
 * save-pipeline stack over a fake IPC bridge; only the ProseMirror view is
 * stubbed because editor-DOM behavior lives in the dedicated editor tests.
 */

const editorProbe = vi.hoisted(() => ({
  onChange: null as ((markdown: string) => void) | null,
  focusCalls: [] as string[],
  hoverRenderer: null as boolean | null,
}))

vi.mock('@/editor/note-editor', async () => {
  const { useEffect, useRef } = await import('react')
  return {
    NoteEditor: ({
      initialContent,
      onChange,
      onDocChanged,
      handleRef,
      renderWikilinkHoverCard,
    }: {
      initialContent: string
      onChange?: (markdown: string) => void
      onDocChanged?: (read: () => string | null) => void
      handleRef?: (handle: NoteEditorHandle | null) => void
      renderWikilinkHoverCard?: unknown
    }) => {
      editorProbe.hoverRenderer = renderWikilinkHoverCard !== undefined
      const markdownRef = useRef(initialContent)
      editorProbe.onChange = (markdown) => {
        markdownRef.current = markdown
        if (onDocChanged !== undefined) {
          onDocChanged(() => markdownRef.current)
        } else {
          onChange?.(markdown)
        }
      }
      useEffect(() => {
        handleRef?.({
          setMarkdown: (markdown) => {
            markdownRef.current = markdown
          },
          getMarkdown: () => markdownRef.current,
          insertMarkdown: () => {},
          focus: () => {
            editorProbe.focusCalls.push('focus')
          },
          setSelection: () => {},
          getSelectedText: () => '',
          openSelectionMenu: () => {},
          startPendingReplacement: () => false,
          appendPendingReplacementText: () => {},
          acceptPendingReplacement: () => {},
          discardPendingReplacement: () => {},
          findNext: () => {},
          findPrevious: () => {},
          undo: () => {},
          redo: () => {},
        })
        return () => handleRef?.(null)
      }, [handleRef])
      return (
        <div data-testid="fake-editor" contentEditable suppressContentEditableWarning>
          {initialContent}
        </div>
      )
    },
  }
})

const indexFns = vi.hoisted(() => ({
  getBacklinksWithContext: vi.fn(async () => ({
    contexts: [],
    nextCursor: null,
    indexedLinkCount: 0,
  })),
  relatedNotes: vi.fn(async () => []),
}))
vi.mock('@kore/core', async (importOriginal) => ({
  ...(await importOriginal<typeof import('@kore/core')>()),
  hasBridge: () => true,
  getBacklinksWithContext: indexFns.getBacklinksWithContext,
  relatedNotes: indexFns.relatedNotes,
}))
vi.mock('@/providers/graph-provider', () => ({
  useGraph: () => ({
    graph: { root: '/g', name: 'g', generation: 1 },
    indexing: false,
  }),
}))
vi.mock('@/providers/settings-provider', () => ({
  useSettings: () => ({
    settings: {
      editorMarkdownSyntax: 'hide',
      allNotesView: 'list',
      backlinksSort: 'date-desc',
      allNotesFileKind: null,
      uiDensity: 'default',
      browserSearchEngine: 'duckduckgo',
      browserOpenLinksInApp: true,
      aiProviders: [],
      defaultAiProviderId: null,
      chatSystemPrompt: '',
      aiPrompts: [],
    },
    updateSettings: async () => {},
    updateSettingsWith: () => {},
  }),
}))
vi.mock('@/components/daily-view', () => ({
  DailyView: () => <div data-testid="daily-stream" />,
}))
vi.mock('@/components/settings-screen', () => ({
  SettingsScreen: () => <div data-testid="settings-screen" />,
}))
// The chat screen needs the ChatProvider stack (covered by its own tests);
// here only the route → view mapping is under test.
vi.mock('@/components/chat/chat-screen', () => ({
  ChatScreen: () => <div data-testid="chat-screen" />,
}))

/** The fake graph: files behind the IPC bridge + a write log. */
let files: Record<string, string>
let writes: Array<{ path: string; contents: string }>
const mockInvoke = vi.fn<(command: string, args: Record<string, unknown>) => Promise<unknown>>()
const NEW_NOTE_PATH = 'notes/01arz3ndektsv4rrffq69g5fav.md'

setBridge({
  invoke: mockInvoke,
  listen: async () => () => {},
})

beforeEach(() => {
  files = {}
  writes = []
  editorProbe.onChange = null
  editorProbe.focusCalls.length = 0
  editorProbe.hoverRenderer = null
  mockInvoke.mockReset()
  mockInvoke.mockImplementation(async (command, args) => {
    if (command === 'note_read') {
      const content = files[(args as { path: string }).path]
      if (content === undefined) {
        throw { kind: 'notFound', message: 'missing' } // AppError shape
      }
      return content
    }
    if (command === 'note_write') {
      const { path, contents } = args as { path: string; contents: string }
      files[path] = contents
      writes.push({ path, contents })
      return null
    }
    if (command === 'db_query') {
      return []
    }
    if (command === 'note_exists') {
      return false // no file already holds a new title's slug
    }
    return null
  })
})

afterEach(async () => {
  await cleanup()
  setPlatformSurface({ touchEditor: false, mobileApp: false })
})

function PaletteProbe(): ReactElement {
  const { open, query } = usePalette()
  return <output data-testid="palette">{JSON.stringify({ open, query })}</output>
}

function renderRoute(route: Route) {
  const client = new QueryClient({ defaultOptions: { queries: { retry: false } } })
  return render(
    <QueryClientProvider client={client}>
      <RouterProvider initialRoute={route}>
        <PaletteProvider>
          <RouteContent />
          <PaletteProbe />
        </PaletteProvider>
      </RouterProvider>
    </QueryClientProvider>,
  )
}

describe('RouteContent', () => {
  it('renders the daily stream for the today route', async () => {
    const view = await renderRoute({ kind: 'today' })
    await expect.element(page.getByTestId('daily-stream')).toBeInTheDocument()
    await view.unmount()
  })

  it('renders the daily stream for a daily route, surviving a malformed date', async () => {
    const view = await renderRoute({ kind: 'daily', date: '2026-02-31' })
    await expect.element(page.getByTestId('daily-stream')).toBeInTheDocument()
    await view.unmount()
  })

  it('renders an existing non-daily note as an editable pane, not the stream', async () => {
    files['notes/exist.md'] = '# Hello\n\nWorld.\n'
    const view = await renderRoute({ kind: 'note', path: 'notes/exist.md' })

    await expect.element(page.getByLabelText('Editing notes/exist.md')).toBeVisible()
    await expect.element(page.getByTestId('daily-stream')).not.toBeInTheDocument()
    await expect.element(page.getByTestId('fake-editor')).toHaveTextContent('# Hello')
    expect(editorProbe.hoverRenderer).toBe(true)

    // The navigated-to note takes focus on mount.
    await vi.waitFor(() => expect(editorProbe.focusCalls).toContain('focus'))
    await view.unmount()
  })

  it('shows a note skeleton only while a note is opening', async () => {
    let resolveRead: ((content: string) => void) | undefined
    const originalInvoke = mockInvoke.getMockImplementation()
    mockInvoke.mockImplementation(async (command, args) => {
      if (command === 'note_read') {
        return await new Promise<string>((resolve) => {
          resolveRead = resolve
        })
      }
      return await originalInvoke?.(command, args)
    })

    const view = await renderRoute({ kind: 'note', path: 'notes/slow.md' })
    const loading = page.getByRole('status', { name: 'Opening note' })
    await expect.element(loading).toBeInTheDocument()
    await expect.element(page.getByTestId('note-loading-skeleton')).toBeInTheDocument()
    expect(loading.element().querySelector('img')).toBeNull()

    resolveRead?.('# Ready\n')

    await expect.element(page.getByTestId('fake-editor')).toHaveTextContent('# Ready')
    await expect.element(loading).not.toBeInTheDocument()
    await view.unmount()
  })

  it('tracks an adopted nested note retitle while keeping its path', async () => {
    const path = 'Projects/exist.md'
    files[path] = '# Old Title\n'
    const view = await renderRoute({ kind: 'note', path })
    await expect.element(page.getByLabelText(`Editing ${path}`)).toBeVisible()

    await act(() => editorProbe.onChange?.('# New Title\n'))
    await act(() => flushOpenDocuments())

    expect(files[path]).toBe(
      upsertFrontmatter('# New Title\n', {
        aliases: ['Old Title'],
      }),
    )
    expect(files['notes/new-title.md']).toBeUndefined()
    await view.unmount()
  })

  it('omits the wiki-link hover renderer on a touch editor surface', async () => {
    setPlatformSurface({ touchEditor: true })
    files['notes/exist.md'] = '# Hello\n'
    const view = await renderRoute({ kind: 'note', path: 'notes/exist.md' })

    await expect.element(page.getByLabelText('Editing notes/exist.md')).toBeVisible()
    expect(editorProbe.hoverRenderer).toBe(false)
    await view.unmount()
  })

  it('opens a missing note seeded with an empty focused title, writing nothing', async () => {
    const view = await renderRoute({ kind: 'note', path: NEW_NOTE_PATH })

    await expect.element(page.getByLabelText(`Editing ${NEW_NOTE_PATH}`)).toBeVisible()
    // The seed is an empty H1: the caret lands in it (plain focus, no text
    // to select) and the title placeholder ghosts "Untitled" over the line.
    expect(page.getByTestId('fake-editor').element().textContent).toBe('#\n')
    await vi.waitFor(() => expect(editorProbe.focusCalls).toContain('focus'))

    // Opening never litters the graph — even a forced flush writes nothing.
    await act(() => flushOpenDocuments())
    expect(writes).toEqual([])
    expect(files[NEW_NOTE_PATH]).toBeUndefined()
    await view.unmount()
  })

  it('creates the file once the user actually edits the seeded note', async () => {
    const view = await renderRoute({ kind: 'note', path: NEW_NOTE_PATH })
    await expect.element(page.getByLabelText(`Editing ${NEW_NOTE_PATH}`)).toBeVisible()

    await act(() => editorProbe.onChange?.('# Manifesto\n'))
    await act(() => flushOpenDocuments())

    // The seed's header rides along: the file is born with its identity
    // (`id:` frontmatter, Plan 17) plus exactly what the user typed.
    expect(files[NEW_NOTE_PATH]).toMatch(/^---\nid: [0-9a-z]{26}\n---\n# Manifesto\n$/)
    await view.unmount()
  })

  it('never recreates an arbitrary missing vault path', async () => {
    const view = await renderRoute({ kind: 'note', path: 'Projects/missing.md' })

    await expect
      .element(page.getByText(/Couldn’t open Projects\/missing\.md: missing/))
      .toBeVisible()
    await expect.element(page.getByTestId('fake-editor')).not.toBeInTheDocument()
    await act(() => flushOpenDocuments())
    expect(writes).toEqual([])
    expect(files['Projects/missing.md']).toBeUndefined()
    await view.unmount()
  })

  it('opens a note the editor cannot round-trip as read-only, never editable', async () => {
    // Git conflict markers are a known meowdown converter gap (see roundtrip.ts),
    // and get their own view: both sides shown, labeled by the marker names.
    files['notes/conflict.md'] =
      '# Shared\n\n<<<<<<< this device\nedited on a\n=======\nedited on b\n>>>>>>> other device\n'
    const view = await renderRoute({ kind: 'note', path: 'notes/conflict.md' })

    await expect.element(page.getByText(/edited on a/)).toBeVisible()
    await expect.element(page.getByTestId('fake-editor')).not.toBeInTheDocument()
    await expect.element(page.getByText('this device', { exact: true })).toBeVisible()
    await expect.element(page.getByText('other device', { exact: true })).toBeVisible()
    await expect.element(page.getByText(/edited on b/)).toBeVisible()
    await view.unmount()
  })

  it('renders the settings screen for the settings route', async () => {
    const view = await renderRoute({ kind: 'settings' })
    await expect.element(page.getByTestId('settings-screen')).toBeInTheDocument()
    await view.unmount()
  })

  it('renders the chat screen for the chat route, not the stream', async () => {
    const view = await renderRoute({ kind: 'chat' })
    await expect.element(page.getByTestId('chat-screen')).toBeInTheDocument()
    await expect.element(page.getByTestId('daily-stream')).not.toBeInTheDocument()
    await view.unmount()
  })

  it('renders the All Notes screen for the allNotes route, not the stream', async () => {
    const view = await renderRoute({ kind: 'allNotes', filter: { kind: 'all' } })
    await expect.element(page.getByLabelText('All notes')).toBeVisible()
    await expect.element(page.getByTestId('daily-stream')).not.toBeInTheDocument()
    // The Show pill sits in the header; the table header renders once the
    // (empty) index query settles.
    await expect.element(page.getByRole('combobox', { name: 'Show', exact: true })).toBeVisible()
    await expect.element(page.getByText('Subject')).toBeVisible()
    await expect.element(page.getByText('No notes yet')).toBeVisible()
    await view.unmount()
  })

  it('arriving on a search route opens the palette pre-filled over the stream', async () => {
    const view = await renderRoute({ kind: 'search', query: 'roadmap' })
    await expect.element(page.getByTestId('daily-stream')).toBeInTheDocument()
    await vi.waitFor(() =>
      expect(JSON.parse(page.getByTestId('palette').element().textContent ?? '')).toEqual({
        open: true,
        query: 'roadmap',
      }),
    )
    await view.unmount()
  })

  let router: ReturnType<typeof useRouter> | null = null
  function RouterGrab(): null {
    router = useRouter()
    return null
  }

  async function onNoteA(): Promise<void> {
    files['notes/a.md'] = '# A\n'
    files['notes/b.md'] = '# B\n'
    const client = new QueryClient({ defaultOptions: { queries: { retry: false } } })
    await render(
      <QueryClientProvider client={client}>
        <RouterProvider initialRoute={{ kind: 'note', path: 'notes/a.md' }}>
          <PaletteProvider>
            <RouteContent />
            <NavigateArrows />
            <RouterGrab />
          </PaletteProvider>
        </RouterProvider>
      </QueryClientProvider>,
    )
    await expect.element(page.getByLabelText('Editing notes/a.md')).toBeVisible()
  }

  async function onNoteB(): Promise<HTMLElement> {
    await onNoteA()
    act(() => router!.navigate({ kind: 'note', path: 'notes/b.md' }))
    await expect.element(page.getByLabelText('Editing notes/b.md')).toBeVisible()
    return document.querySelector<HTMLElement>('[data-swipe]')!
  }

  it('takes the pointer off a note in the commit that hides it', async () => {
    await onNoteA()
    const editor = page.getByTestId('fake-editor').element()
    editor.classList.add('ProseMirror')
    // The pane's own leave, not the one the engine sends when the test
    // pointer happens to rest on the note.
    const pointerLeft = vi.fn()
    editor.addEventListener('pointerout', (event) => {
      if (!event.isTrusted) pointerLeft()
    })

    await act(() => router!.navigate({ kind: 'note', path: 'notes/b.md' }))
    expect(pointerLeft).toHaveBeenCalledOnce()
    expect(editor.closest('[data-warm-note="notes/a.md"]')).not.toBeNull()
  })

  describe('page entrance', () => {
    /** The animation the pane's surface plays: a new one for every entrance. */
    const entrance = (): string =>
      getComputedStyle(document.querySelector('[data-swipe]')!).animationName

    it('settles every new page in from the commit that shows it', async () => {
      await onNoteA()
      expect(entrance()).toBe('none')

      await act(() => router!.navigate({ kind: 'note', path: 'notes/b.md' }))
      const first = entrance()
      expect(first).toMatch(/^kore-page-enter-/)
      await act(() => router!.navigate({ kind: 'chat' }))
      expect(entrance()).toMatch(/^kore-page-enter-/)
      expect(entrance()).not.toBe(first)
    })

    it('plays none for the same page or between days', async () => {
      await onNoteA()
      await act(() => router!.navigate({ kind: 'note', path: 'notes/a.md' }))
      expect(entrance()).toBe('none')

      await act(() => router!.navigate({ kind: 'today' }))
      const today = entrance()
      await act(() => router!.navigate({ kind: 'daily', date: '2026-02-03' }))
      expect(entrance()).toBe(today)
    })
  })

  describe('two-finger swipe back', () => {
    function swipe(surface: HTMLElement, distance: number): void {
      for (let moved = 0; moved < distance; moved += 50) {
        surface.dispatchEvent(new WheelEvent('wheel', { bubbles: true, deltaX: -50, deltaY: 0 }))
      }
    }

    it('slides the page over the live previous note and goes back past a third', async () => {
      const surface = await onNoteB()
      swipe(surface, surface.clientWidth / 2)
      await vi.waitFor(() => expect(surface.dataset['swipe']).toBe('dragging'))
      // The note Back lands on is kept warm and drawn under the page.
      await vi.waitFor(() =>
        expect(document.querySelector('[data-warm-note="notes/a.md"]')?.className).toContain(
          'absolute',
        ),
      )
      // The page on screen moves by its own transform, the surface's style
      // untouched, so a swipe frame restyles nothing else in the pane.
      await vi.waitFor(() =>
        expect(
          surface.querySelector<HTMLElement>(':scope > .kore-swipe-page')?.style.transform,
        ).toMatch(/^translate3d\(/),
      )
      expect(surface.getAttribute('style')).toBeNull()
      await vi.waitFor(() => expect(router!.route).toEqual({ kind: 'note', path: 'notes/a.md' }))
      await vi.waitFor(() => expect(surface.dataset['swipe']).toBe('idle'))
      await expect.element(page.getByLabelText('Editing notes/a.md')).toBeVisible()
    })

    it('lands on the page it slid in, with no entrance on top', async () => {
      const surface = await onNoteB()
      const entrance = surface.dataset['pageEnter']
      swipe(surface, surface.clientWidth / 2)
      await vi.waitFor(() => expect(router!.route).toEqual({ kind: 'note', path: 'notes/a.md' }))
      await vi.waitFor(() => expect(surface.dataset['swipe']).toBe('idle'))
      expect(surface.dataset['pageEnter']).toBe(entrance)
    })

    it('slides home when let go before a third, staying on the page', async () => {
      const surface = await onNoteB()
      swipe(surface, 100)
      await vi.waitFor(() => expect(surface.dataset['swipe']).toBe('dragging'))
      await vi.waitFor(() => expect(surface.dataset['swipe']).toBe('idle'))
      expect(router!.route).toEqual({ kind: 'note', path: 'notes/b.md' })
    })

    it('lists the pages behind on a right-click of the back arrow', async () => {
      await onNoteB()
      await page.getByRole('button', { name: 'Go back' }).click({ button: 'right' })
      await page.getByRole('menuitem', { name: 'A' }).click()
      await vi.waitFor(() => expect(router!.route).toEqual({ kind: 'note', path: 'notes/a.md' }))
    })

    it('ignores vertical scrolling and pinches', async () => {
      const surface = await onNoteB()
      surface.dispatchEvent(new WheelEvent('wheel', { bubbles: true, deltaX: -10, deltaY: 80 }))
      surface.dispatchEvent(
        new WheelEvent('wheel', { bubbles: true, deltaX: -80, deltaY: 0, ctrlKey: true }),
      )
      expect(surface.dataset['swipe']).toBe('idle')
    })
  })
})
