import { beforeEach, describe, expect, it, vi } from 'vitest'
import { render } from 'vitest-browser-react'
import type { ReactNode } from 'react'
import {
  registerNoteEditorHandle,
  unregisterNoteEditorHandle,
} from '@/editor/editor-handle-registry'
import type { NoteEditorHandle } from '@/editor/note-editor'
import { RouterProvider, useRouter } from '@/routing/router'
import { useWikiLinkNavigation } from './use-wiki-link-navigation'

const resolveWikiTarget = vi.hoisted(() => vi.fn())
const resolveExistingWikiTarget = vi.hoisted(() => vi.fn())
const resolveOrCreateNoteWithTitle = vi.hoisted(() => vi.fn())
const openAsset = vi.hoisted(() => vi.fn(async () => {}))
const operationFail = vi.hoisted(() => vi.fn())
const operationWarn = vi.hoisted(() => vi.fn())
const startOperation = vi.hoisted(() => vi.fn(() => ({ fail: operationFail, warn: operationWarn })))
vi.mock('@kore/core', async (importOriginal) => ({
  ...(await importOriginal<typeof import('@kore/core')>()),
  resolveWikiTarget,
  resolveExistingWikiTarget,
  resolveOrCreateNoteWithTitle,
  openAsset,
}))
vi.mock('@/lib/operations', () => ({ startOperation }))

let lastHandler: ((options: { target: string; openInSplit: boolean }) => void) | null = null
let navigate: ReturnType<typeof useRouter>['navigate'] | null = null

function Host({
  generation,
  openAttachment,
}: {
  generation: number | null
  openAttachment?: ((path: string) => Promise<void>) | undefined
}): ReactNode {
  lastHandler = useWikiLinkNavigation(generation, undefined, openAttachment)
  navigate = useRouter().navigate
  return null
}

function RouteProbe(): ReactNode {
  const { route, arrivalFocusEditor } = useRouter()
  return (
    <output data-testid="route" data-focus={String(arrivalFocusEditor)}>
      {JSON.stringify(route)}
    </output>
  )
}

function renderHost(
  generation: number | null = 1,
  openAttachment?: (path: string) => Promise<void>,
) {
  return render(
    <RouterProvider>
      <Host generation={generation} openAttachment={openAttachment} />
      <RouteProbe />
    </RouterProvider>,
  )
}

function currentRoute(view: Awaited<ReturnType<typeof renderHost>>): string {
  return view.getByTestId('route').element().textContent ?? ''
}

beforeEach(() => {
  resolveWikiTarget.mockReset()
  resolveExistingWikiTarget.mockReset()
  resolveOrCreateNoteWithTitle.mockReset()
  openAsset.mockClear()
  operationFail.mockReset()
  operationWarn.mockReset()
  startOperation.mockClear()
  lastHandler = null
  navigate = null
})

describe('useWikiLinkNavigation', () => {
  it('scrolls the opened note to a linked heading once its editor mounts', async () => {
    resolveOrCreateNoteWithTitle.mockResolvedValue({
      kind: 'resolved',
      path: 'notes/target.md',
    })
    const view = await renderHost()
    lastHandler?.({ target: 'Target#Next steps', openInSplit: false })
    await vi.waitFor(() => expect(currentRoute(view)).toContain('notes/target.md'))

    const revealHeading = vi.fn(() => true)
    const handle = { revealHeading } as unknown as NoteEditorHandle
    registerNoteEditorHandle('notes/target.md', handle)
    await vi.waitFor(() => expect(revealHeading).toHaveBeenCalledWith('Next steps'))
    unregisterNoteEditorHandle('notes/target.md', handle)
    await view.unmount()
  })

  it('navigates to the resolved note', async () => {
    resolveOrCreateNoteWithTitle.mockResolvedValue({
      kind: 'resolved',
      path: 'notes/target.md',
    })
    const view = await renderHost()
    lastHandler?.({ target: 'Target', openInSplit: false })
    await vi.waitFor(() => expect(currentRoute(view)).toContain('notes/target.md'))
    expect(resolveOrCreateNoteWithTitle).toHaveBeenCalledWith('Target', 1)
    expect(resolveWikiTarget).not.toHaveBeenCalled()
    await view.unmount()
  })

  it('follows an aliased path link to its file, never a note named after the alias', async () => {
    resolveOrCreateNoteWithTitle.mockResolvedValue({
      kind: 'resolved',
      path: 'Input/Granola/2026-11/Standup SaaS, 2026-11-16.md',
    })
    const view = await renderHost()
    lastHandler?.({
      target: 'Input/Granola/2026-11/Standup SaaS, 2026-11-16|Standup SaaS',
      openInSplit: false,
    })
    await vi.waitFor(() => expect(currentRoute(view)).toContain('Standup SaaS, 2026-11-16.md'))
    expect(resolveOrCreateNoteWithTitle).toHaveBeenCalledWith(
      'Input/Granola/2026-11/Standup SaaS, 2026-11-16',
      1,
    )
    await view.unmount()
  })

  it('reads an aliased ISO date as the daily it names', async () => {
    resolveExistingWikiTarget.mockResolvedValue({ kind: 'missing' })
    const view = await renderHost()
    lastHandler?.({ target: '2026-06-09|yesterday', openInSplit: false })
    await vi.waitFor(() => expect(currentRoute(view)).toContain('"daily"'))
    expect(resolveExistingWikiTarget).toHaveBeenCalledWith('2026-06-09', 1)
    expect(resolveOrCreateNoteWithTitle).not.toHaveBeenCalled()
    await view.unmount()
  })

  it('arrives at a resolved note without a focus intent (no keyboard on navigation)', async () => {
    resolveOrCreateNoteWithTitle.mockResolvedValue({
      kind: 'resolved',
      path: 'notes/target.md',
    })
    const view = await renderHost()
    lastHandler?.({ target: 'Target', openInSplit: false })
    await vi.waitFor(() => expect(currentRoute(view)).toContain('notes/target.md'))
    expect(view.getByTestId('route').element().getAttribute('data-focus')).toBe('false')
    await view.unmount()
  })

  it('treats an unresolved ISO date as a daily target, without a focus intent', async () => {
    resolveExistingWikiTarget.mockResolvedValue({ kind: 'missing' })
    const view = await renderHost()
    lastHandler?.({ target: '2026-06-09', openInSplit: false })
    await vi.waitFor(() => expect(currentRoute(view)).toContain('"daily"'))
    expect(currentRoute(view)).toContain('2026-06-09')
    expect(view.getByTestId('route').element().getAttribute('data-focus')).toBe('false')
    expect(resolveOrCreateNoteWithTitle).not.toHaveBeenCalled()
    expect(resolveExistingWikiTarget).toHaveBeenCalledWith('2026-06-09', 1)
    expect(resolveWikiTarget).not.toHaveBeenCalled()
    await view.unmount()
  })

  it('preserves an existing regular note titled as an ISO date', async () => {
    resolveExistingWikiTarget.mockResolvedValue({
      kind: 'resolved',
      path: 'notes/2026-06-09.md',
    })
    const view = await renderHost()

    lastHandler?.({ target: '2026-06-09', openInSplit: false })

    await vi.waitFor(() => expect(currentRoute(view)).toContain('"note"'))
    expect(currentRoute(view)).toContain('notes/2026-06-09.md')
    await view.unmount()
  })

  it('retains read-only index resolution for ISO dates without a graph generation', async () => {
    resolveWikiTarget.mockResolvedValue({ kind: 'resolved', ref: 'notes/2026-06-09.md' })
    const view = await renderHost(null)

    lastHandler?.({ target: '2026-06-09', openInSplit: false })

    await vi.waitFor(() => expect(currentRoute(view)).toContain('notes/2026-06-09.md'))
    expect(resolveWikiTarget).toHaveBeenCalledWith('2026-06-09')
    expect(resolveExistingWikiTarget).not.toHaveBeenCalled()
    await view.unmount()
  })

  it('does not choose between ambiguous ISO-date targets', async () => {
    resolveExistingWikiTarget.mockResolvedValue({
      kind: 'ambiguous',
      paths: ['daily/2026-06-09.md', 'daily/2026-06-09-2.md'],
    })
    const view = await renderHost()

    lastHandler?.({ target: '2026-06-09', openInSplit: false })

    await vi.waitFor(() => expect(operationFail).toHaveBeenCalled())
    expect(currentRoute(view)).toContain('"today"')
    expect(resolveOrCreateNoteWithTitle).not.toHaveBeenCalled()
    await view.unmount()
  })

  it('does not turn an unavailable ISO-date target into a lazy daily route', async () => {
    resolveExistingWikiTarget.mockResolvedValue({
      kind: 'unavailable',
      paths: ['daily/2026-06-09.md'],
    })
    const view = await renderHost()

    lastHandler?.({ target: '2026-06-09', openInSplit: false })

    await vi.waitFor(() =>
      expect(operationFail).toHaveBeenCalledWith(expect.stringContaining('currently unavailable')),
    )
    expect(currentRoute(view)).toContain('"today"')
    await view.unmount()
  })

  it('routes a resolved daily alias through the daily view', async () => {
    resolveOrCreateNoteWithTitle.mockResolvedValue({
      kind: 'resolved',
      path: 'daily/2026-06-09.md',
    })
    const view = await renderHost()

    lastHandler?.({ target: 'Project log', openInSplit: false })

    await vi.waitFor(() => expect(currentRoute(view)).toContain('"daily"'))
    expect(currentRoute(view)).toContain('2026-06-09')
    await view.unmount()
  })

  it('creates and opens an unresolved title, without a focus intent', async () => {
    resolveOrCreateNoteWithTitle.mockResolvedValue({
      kind: 'created',
      path: 'notes/created.md',
    })
    const view = await renderHost(7)
    lastHandler?.({ target: 'Brand New', openInSplit: false })
    await vi.waitFor(() => expect(currentRoute(view)).toContain('notes/created.md'))
    expect(resolveOrCreateNoteWithTitle).toHaveBeenCalledWith('Brand New', 7)
    expect(view.getByTestId('route').element().getAttribute('data-focus')).toBe('false')
    await view.unmount()
  })

  it('opens a linked vault file, never a note named after it', async () => {
    const opened: string[] = []
    const view = await renderHost(3, async (path) => {
      opened.push(path)
    })
    lastHandler?.({ target: 'assets/Framework riferimento.docx|Framework', openInSplit: false })
    await vi.waitFor(() => expect(opened).toEqual(['assets/Framework riferimento.docx']))
    expect(resolveOrCreateNoteWithTitle).not.toHaveBeenCalled()
    expect(resolveWikiTarget).not.toHaveBeenCalled()
    expect(openAsset).not.toHaveBeenCalled()
    await view.unmount()
  })

  it('opens a linked PDF as a page of its own', async () => {
    const view = await renderHost(5)
    lastHandler?.({ target: 'Papers/Attention.pdf', openInSplit: false })
    await vi.waitFor(() => expect(currentRoute(view)).toContain('Papers/Attention.pdf'))
    expect(currentRoute(view)).toContain('"file"')
    expect(resolveOrCreateNoteWithTitle).not.toHaveBeenCalled()
    expect(openAsset).not.toHaveBeenCalled()
    await view.unmount()
  })

  it('hands a linked vault file to the system without an in-app opener', async () => {
    const view = await renderHost(4)
    lastHandler?.({ target: 'assets/scan.docx', openInSplit: false })
    await vi.waitFor(() => expect(openAsset).toHaveBeenCalledWith('assets/scan.docx', 4))
    expect(resolveOrCreateNoteWithTitle).not.toHaveBeenCalled()
    await view.unmount()
  })

  it('does not create when no generation is available', async () => {
    resolveWikiTarget.mockResolvedValue({ kind: 'unresolved', text: 'Brand New' })
    const view = await renderHost(null)
    lastHandler?.({ target: 'Brand New', openInSplit: false })
    await vi.waitFor(() => expect(resolveWikiTarget).toHaveBeenCalled())
    expect(resolveOrCreateNoteWithTitle).not.toHaveBeenCalled()
    expect(currentRoute(view)).toContain('"today"')
    await view.unmount()
  })

  it('ignores an unresolved empty target', async () => {
    const view = await renderHost()
    lastHandler?.({ target: '   ', openInSplit: false })
    await new Promise((tick) => setTimeout(tick, 0))
    expect(resolveWikiTarget).not.toHaveBeenCalled()
    expect(resolveOrCreateNoteWithTitle).not.toHaveBeenCalled()
    expect(currentRoute(view)).toContain('"today"')
    await view.unmount()
  })

  it('an `openInSplit` request navigates in place on a surface with no panes', async () => {
    resolveOrCreateNoteWithTitle.mockResolvedValue({
      kind: 'resolved',
      path: 'notes/target.md',
    })
    const view = await renderHost()
    lastHandler?.({ target: 'Target', openInSplit: true })
    await vi.waitFor(() => expect(currentRoute(view)).toContain('notes/target.md'))
    await view.unmount()
  })

  it('an `openInSplit` request on an unresolved title still creates, then navigates in place', async () => {
    resolveOrCreateNoteWithTitle.mockResolvedValue({
      kind: 'created',
      path: 'notes/created.md',
    })
    const view = await renderHost(7)
    lastHandler?.({ target: 'Brand New', openInSplit: true })
    await vi.waitFor(() => expect(currentRoute(view)).toContain('notes/created.md'))
    expect(resolveOrCreateNoteWithTitle).toHaveBeenCalledWith('Brand New', 7)
    await view.unmount()
  })

  it('does not navigate when indexed or on-disk title resolution is ambiguous', async () => {
    resolveOrCreateNoteWithTitle.mockResolvedValue({
      kind: 'ambiguous',
      paths: ['notes/business-ideas.md', 'notes/business-ideas-2.md'],
    })
    const view = await renderHost(7)
    lastHandler?.({ target: 'Business ideas', openInSplit: false })
    await vi.waitFor(() => expect(resolveOrCreateNoteWithTitle).toHaveBeenCalled())
    expect(currentRoute(view)).toContain('"today"')
    expect(resolveWikiTarget).not.toHaveBeenCalled()
    expect(startOperation).toHaveBeenCalledWith('Opening link')
    expect(operationFail).toHaveBeenCalledWith(
      'Couldn’t safely choose one note matching “Business ideas”. Rename conflicting notes or wait for unavailable notes to become available, then try again.',
    )
    await view.unmount()
  })

  it('does not navigate or create when a matching title is unavailable', async () => {
    resolveOrCreateNoteWithTitle.mockResolvedValue({
      kind: 'unavailable',
      paths: ['notes/business-ideas.md'],
    })
    const view = await renderHost(7)

    lastHandler?.({ target: 'Business ideas', openInSplit: false })

    await vi.waitFor(() =>
      expect(operationFail).toHaveBeenCalledWith(expect.stringContaining('currently unavailable')),
    )
    expect(currentRoute(view)).toContain('"today"')
    expect(resolveWikiTarget).not.toHaveBeenCalled()
    await view.unmount()
  })

  it('asks to try again, without failing, while the vault is read for the first time', async () => {
    resolveOrCreateNoteWithTitle.mockResolvedValue({
      kind: 'unavailable',
      paths: [],
      reason: 'indexing',
    })
    const view = await renderHost(7)

    lastHandler?.({ target: 'Business ideas', openInSplit: false })

    await vi.waitFor(() =>
      expect(operationWarn).toHaveBeenCalledWith(
        'Kore is still preparing your notes. Try “Business ideas” again in a moment.',
      ),
    )
    expect(startOperation).toHaveBeenCalledWith('Opening link')
    expect(operationFail).not.toHaveBeenCalled()
    expect(currentRoute(view)).toContain('"today"')
    await view.unmount()
  })

  it('surfaces a resolution failure instead of silently doing nothing', async () => {
    const consoleError = vi.spyOn(console, 'error').mockImplementation(() => {})
    resolveOrCreateNoteWithTitle.mockRejectedValue(new Error('index unavailable'))
    const view = await renderHost()

    lastHandler?.({ target: 'Business ideas', openInSplit: false })

    await vi.waitFor(() => expect(operationFail).toHaveBeenCalledWith('index unavailable'))
    expect(startOperation).toHaveBeenCalledWith('Opening link')
    expect(currentRoute(view)).toContain('"today"')
    consoleError.mockRestore()
    await view.unmount()
  })

  it('drops a resolution that lands after the host unmounts', async () => {
    let resolve: (value: { kind: 'resolved'; path: string }) => void = () => {}
    resolveOrCreateNoteWithTitle.mockReturnValue(
      new Promise((promiseResolve) => {
        resolve = promiseResolve
      }),
    )
    const view = await render(
      <RouterProvider>
        <Host key="host" generation={1} />
        <RouteProbe key="probe" />
      </RouterProvider>,
    )
    lastHandler?.({ target: 'Target', openInSplit: false })
    await vi.waitFor(() => expect(resolveOrCreateNoteWithTitle).toHaveBeenCalledWith('Target', 1))
    // Unmount only the host; the router (and probe) live on, so a navigate
    // slipping through the guard would be visible as a route change.
    await view.rerender(
      <RouterProvider>
        <RouteProbe key="probe" />
      </RouterProvider>,
    )
    resolve({ kind: 'resolved', path: 'notes/target.md' })
    await new Promise((tick) => setTimeout(tick, 0))
    expect(view.getByTestId('route').element().textContent).toContain('"today"')
    await view.unmount()
  })

  it('drops an older resolution after a newer wiki-link click', async () => {
    let finishOlder: (value: { kind: 'resolved'; path: string }) => void = () => {}
    resolveOrCreateNoteWithTitle.mockImplementation((target: string) => {
      if (target === 'Older') {
        return new Promise((resolve) => {
          finishOlder = resolve
        })
      }
      return Promise.resolve({ kind: 'resolved', path: 'notes/newer.md' })
    })
    const view = await renderHost()

    lastHandler?.({ target: 'Older', openInSplit: false })
    await vi.waitFor(() => expect(resolveOrCreateNoteWithTitle).toHaveBeenCalledWith('Older', 1))
    lastHandler?.({ target: 'Newer', openInSplit: false })
    await vi.waitFor(() => expect(currentRoute(view)).toContain('notes/newer.md'))
    finishOlder({ kind: 'resolved', path: 'notes/older.md' })
    await new Promise((tick) => setTimeout(tick, 0))

    expect(currentRoute(view)).toContain('notes/newer.md')
    expect(currentRoute(view)).not.toContain('notes/older.md')
    await view.unmount()
  })

  it('drops a pending resolution after unrelated router navigation', async () => {
    let finishResolution: (value: { kind: 'resolved'; path: string }) => void = () => {}
    resolveOrCreateNoteWithTitle.mockReturnValue(
      new Promise((resolve) => {
        finishResolution = resolve
      }),
    )
    const view = await renderHost()

    lastHandler?.({ target: 'Target', openInSplit: false })
    await vi.waitFor(() => expect(resolveOrCreateNoteWithTitle).toHaveBeenCalledWith('Target', 1))
    navigate?.({ kind: 'settings' })
    await vi.waitFor(() => expect(currentRoute(view)).toContain('"settings"'))

    finishResolution({ kind: 'resolved', path: 'notes/target.md' })
    await new Promise((tick) => setTimeout(tick, 0))

    expect(currentRoute(view)).toContain('"settings"')
    expect(currentRoute(view)).not.toContain('notes/target.md')
    await view.unmount()
  })

  it('drops a pending note creation after unrelated router navigation', async () => {
    let finishCreation: (outcome: { kind: 'created'; path: string }) => void = () => {}
    resolveOrCreateNoteWithTitle.mockReturnValue(
      new Promise((resolve) => {
        finishCreation = resolve
      }),
    )
    const view = await renderHost(7)

    lastHandler?.({ target: 'Brand New', openInSplit: false })
    await vi.waitFor(() =>
      expect(resolveOrCreateNoteWithTitle).toHaveBeenCalledWith('Brand New', 7),
    )
    navigate?.({ kind: 'settings' })
    await vi.waitFor(() => expect(currentRoute(view)).toContain('"settings"'))

    finishCreation({ kind: 'created', path: 'notes/created.md' })
    await new Promise((tick) => setTimeout(tick, 0))

    expect(currentRoute(view)).toContain('"settings"')
    expect(currentRoute(view)).not.toContain('notes/created.md')
    await view.unmount()
  })
})
