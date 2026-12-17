import type { ReactNode } from 'react'
import { render } from 'vitest-browser-react'
import { describe, expect, it, vi } from 'vitest'

const navigate = vi.hoisted(() => vi.fn())
const session = vi.hoisted(() => ({
  focusNotes: [] as Array<{ path: string; title: string }>,
  instructions: '',
  newChat: vi.fn(),
  setFocusNotes: vi.fn(),
  setInstructions: vi.fn(),
}))

vi.mock('@/components/ui/drawer', () => ({
  Drawer: ({ children }: { children?: ReactNode }) => <div>{children}</div>,
  DrawerContent: ({ children }: { children?: ReactNode }) => <div>{children}</div>,
  DrawerTitle: ({ children }: { children?: ReactNode }) => <h2>{children}</h2>,
  DrawerBody: ({ children }: { children?: ReactNode }) => <div>{children}</div>,
}))
vi.mock('@/components/context-sidebar/rail-header', () => ({
  NoteRailHeader: ({ path }: { path: string }) => <p>header {path}</p>,
  RailHeader: () => null,
}))
vi.mock('@/components/context-sidebar/note-tasks-section', () => ({
  NoteTasksSection: () => <p>tasks</p>,
}))
vi.mock('@/components/context-sidebar/decision-section', () => ({
  DecisionSection: () => <p>decision</p>,
}))
vi.mock('@/components/context-sidebar/agents-section', () => ({
  AgentsSection: () => <p>agents</p>,
}))
vi.mock('@/components/chat/chat-screen', () => ({ ChatScreen: () => null }))
vi.mock('@/providers/chat-context', () => ({ useOptionalChatSession: () => session }))
vi.mock('@/routing/router', () => ({ useRouter: () => ({ navigate }) }))

const { NoteAboutDrawer } = await import('./note-about-drawer')

describe('NoteAboutDrawer', () => {
  it('shows the note inspector and asks about the note in Chat', async () => {
    const onClose = vi.fn()
    const view = await render(<NoteAboutDrawer path="Projects/Kore.md" onClose={onClose} />)

    await expect.element(view.getByText('header Projects/Kore.md')).toBeInTheDocument()
    await expect.element(view.getByText('decision')).toBeInTheDocument()
    await expect.element(view.getByText('agents')).toBeInTheDocument()
    await view.getByRole('button', { name: 'Ask about this note' }).click()

    expect(session.newChat).toHaveBeenCalled()
    expect(session.setFocusNotes).toHaveBeenCalledWith([
      { path: 'Projects/Kore.md', title: 'Kore' },
    ])
    expect(onClose).toHaveBeenCalled()
    expect(navigate).toHaveBeenCalledWith({ kind: 'chat' })
  })
})
