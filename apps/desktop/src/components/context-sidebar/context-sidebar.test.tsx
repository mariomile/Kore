import type { ReactNode } from 'react'
import { render } from 'vitest-browser-react'
import { describe, expect, it, vi } from 'vitest'
import { setPeekPath } from '@/lib/selection/peek-store'
import type { Route } from '@/routing/route'

/**
 * The right rail as the inspector of the page in front of you: it describes
 * the note, the day, the folder, the peeked row or the chat's context, holds
 * no panel tabs, and its "Ask about this …" turns the card into a
 * conversation focused on the page. The sections themselves are mocked —
 * each has its own test.
 */

const chat = vi.hoisted(() => ({
  focusNotes: [] as { path: string; title: string }[],
  instructions: '',
  newChat: vi.fn(() => 'fresh'),
  setFocusNotes: vi.fn(),
  setInstructions: vi.fn(),
}))
const navigate = vi.hoisted(() => vi.fn())

vi.mock('@/providers/chat-context', () => ({ useOptionalChatSession: () => chat }))
vi.mock('@/routing/router', () => ({ useRouter: () => ({ navigate }) }))
vi.mock('@/providers/settings-provider', () => ({
  useSettings: () => ({ settings: { dateFormat: 'mdy' } }),
}))
vi.mock('@/components/chat/chat-screen', () => ({
  ChatScreen: () => <div data-testid="chat-panel" />,
}))
vi.mock('@/components/chat/chat-context-overview', () => ({
  ChatContextOverview: () => <div data-testid="chat-context" />,
}))
vi.mock('./daily-context-sidebar', () => ({
  DailyContextSidebar: ({ date }: { date: string }) => (
    <div data-testid="daily-details">{date}</div>
  ),
}))
vi.mock('./note-context-sidebar', () => ({
  NoteContextSidebar: ({ path }: { path: string }) => <div data-testid="note-details">{path}</div>,
}))
vi.mock('./folder-context-sidebar', () => ({
  FolderContextSidebar: ({ folder, peekPath }: { folder: string; peekPath: string | null }) => (
    <div data-testid="folder-details">{`${folder}|${peekPath ?? ''}`}</div>
  ),
}))
vi.mock('./note-peek', () => ({
  NotePeek: ({ path }: { path: string }) => <div data-testid="note-peek">{path}</div>,
}))
vi.mock('./rail-header', () => ({
  RailHeader: ({
    title,
    leading,
    children,
  }: {
    title: string
    leading?: ReactNode
    children?: ReactNode
  }) => (
    <header>
      {leading}
      {title}
      {children}
    </header>
  ),
  NoteRailHeader: ({ path }: { path: string }) => <header>{`note header ${path}`}</header>,
  DailyRailHeader: ({ title }: { title: string }) => <header>{title}</header>,
}))

const { ContextSidebar } = await import('./context-sidebar')

const today: Route = { kind: 'today' }
const tasks: Route = { kind: 'tasks' }
const notes: Route = { kind: 'allNotes', filter: { kind: 'all' } }

describe('ContextSidebar', () => {
  it('describes a day under its name, with no panel tabs', async () => {
    const view = await render(
      <ContextSidebar target={{ kind: 'daily', date: '2026-08-17' }} route={today} />,
    )
    await expect.element(view.getByText('Monday, August 17')).toBeVisible()
    expect(view.getByTestId('daily-details').element().textContent).toBe('2026-08-17')
    expect(view.getByRole('tab').query()).toBeNull()
    expect(view.getByRole('button', { name: 'Open a panel' }).query()).toBeNull()
    await expect.element(view.getByRole('button', { name: 'Ask about this day' })).toBeVisible()
  })

  it('asks about the note in the card, focused on it, and goes back to its details', async () => {
    chat.newChat.mockClear()
    chat.setFocusNotes.mockClear()
    const route: Route = { kind: 'note', path: 'Projects/Kore.md' }
    const view = await render(
      <ContextSidebar target={{ kind: 'note', path: 'Projects/Kore.md' }} route={route} />,
    )
    await expect.element(view.getByText('note header Projects/Kore.md')).toBeVisible()

    await view.getByRole('button', { name: 'Ask about this note' }).click()
    await expect.element(view.getByTestId('chat-panel')).toBeInTheDocument()
    expect(chat.newChat).toHaveBeenCalledTimes(1)
    expect(chat.setFocusNotes).toHaveBeenCalledWith([{ path: 'Projects/Kore.md', title: 'Kore' }])
    expect(view.getByTestId('note-details').query()).toBeNull()

    await view.getByRole('button', { name: 'Open in Chat' }).click()
    expect(navigate).toHaveBeenCalledWith({ kind: 'chat' })

    await view.getByRole('button', { name: 'Back to details' }).click()
    await expect.element(view.getByTestId('note-details')).toBeInTheDocument()
  })

  it('keeps the conversation when it is already about this note', async () => {
    chat.newChat.mockClear()
    chat.focusNotes = [{ path: 'Projects/Kore.md', title: 'Kore' }]
    const route: Route = { kind: 'note', path: 'Projects/Kore.md' }
    const view = await render(
      <ContextSidebar target={{ kind: 'note', path: 'Projects/Kore.md' }} route={route} />,
    )
    await view.getByRole('button', { name: 'Ask about this note' }).click()
    await expect.element(view.getByTestId('chat-panel')).toBeInTheDocument()
    expect(chat.newChat).not.toHaveBeenCalled()
    chat.focusNotes = []
  })

  it('shows the next page its details, not the last page’s conversation', async () => {
    const first: Route = { kind: 'note', path: 'a.md' }
    const view = await render(
      <ContextSidebar target={{ kind: 'note', path: 'a.md' }} route={first} />,
    )
    await view.getByRole('button', { name: 'Ask about this note' }).click()
    await expect.element(view.getByTestId('chat-panel')).toBeInTheDocument()

    await view.rerender(
      <ContextSidebar
        target={{ kind: 'note', path: 'b.md' }}
        route={{ kind: 'note', path: 'b.md' }}
      />,
    )
    await expect.element(view.getByTestId('note-details')).toHaveTextContent('b.md')
    expect(view.getByTestId('chat-panel').query()).toBeNull()
  })

  it('describes a folder page with its peeked row, and asks about the folder', async () => {
    setPeekPath('Active/Projects/Kore.md')
    chat.setInstructions.mockClear()
    const route: Route = { kind: 'allNotes', filter: { kind: 'folder', folder: 'Active/Projects' } }
    const view = await render(<ContextSidebar target={null} route={route} />)
    await expect
      .element(view.getByTestId('folder-details'))
      .toHaveTextContent('Active/Projects|Active/Projects/Kore.md')
    await view.getByRole('button', { name: 'Ask about this folder' }).click()
    expect(chat.setInstructions).toHaveBeenCalledWith(expect.stringContaining('Active/Projects/'))
    setPeekPath(null)
  })

  it('previews the row a list points at, and hints at it when none is', async () => {
    const view = await render(<ContextSidebar target={null} route={notes} />)
    await expect.element(view.getByText('Select a note to preview it here.')).toBeVisible()
    setPeekPath('Inbox/idea.md')
    await expect.element(view.getByTestId('note-peek')).toHaveTextContent('Inbox/idea.md')
    expect(view.getByRole('button', { name: /Ask about/ }).query()).toBeNull()
    setPeekPath(null)
  })

  it('describes the conversation on the chat route, even while a list peeks a note', async () => {
    setPeekPath('Projects/Kore.md')
    const view = await render(<ContextSidebar target={null} route={{ kind: 'chat' }} />)
    await expect.element(view.getByTestId('chat-context')).toBeInTheDocument()
    expect(view.getByTestId('note-peek').query()).toBeNull()
    setPeekPath(null)
  })

  it('says what fills it on a page with nothing to describe, and offers no ask', async () => {
    const view = await render(<ContextSidebar target={null} route={tasks} />)
    await expect.element(view.getByText('Open a note to see its details here.')).toBeVisible()
    expect(view.getByRole('button', { name: /Ask about/ }).query()).toBeNull()
  })
})
