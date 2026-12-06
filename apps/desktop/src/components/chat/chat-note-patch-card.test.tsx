import { beforeEach, describe, expect, it, vi } from 'vitest'
import { render } from 'vitest-browser-react'
import type { AssistantPart, NoteToolResult } from '@kore/core'
import { createNoteSession } from '@/editor/note-session'

const applyNoteEdit = vi.hoisted(() => vi.fn<() => Promise<void>>())
const recordDecision = vi.hoisted(() => vi.fn())
const bindNoteEditDecision = vi.hoisted(() => vi.fn(() => recordDecision))
const navigateNoteLink = vi.hoisted(() => vi.fn())

vi.mock('@/hooks/use-apply-note-edit', () => ({ useApplyNoteEdit: () => applyNoteEdit }))
vi.mock('@/providers/chat-provider', () => ({
  useChatSession: () => ({ bindNoteEditDecision }),
}))
vi.mock('@/hooks/use-note-row', () => ({
  useNoteRow: (path: string) => (path === 'notes/atlas.md' ? { title: 'Atlas' } : null),
}))
vi.mock('@/hooks/use-note-link-navigation', () => ({
  useNoteLinkNavigation: () => navigateNoteLink,
}))

const { ChatToolChip } = await import('./chat-tool-chip')

type EditResult = Extract<NoteToolResult, { tool: 'editNote' }>

function editPart(overrides: Partial<EditResult> = {}): Extract<AssistantPart, { kind: 'tool' }> {
  return {
    kind: 'tool',
    call: { tool: 'editNote', toolCallId: 'e1', path: 'notes/atlas.md' },
    result: {
      tool: 'editNote',
      toolCallId: 'e1',
      path: 'notes/atlas.md',
      oldText: '- call the surveyor',
      newText: '- [ ] call the surveyor [[House]]',
      error: null,
      decision: 'pending',
      ...overrides,
    },
    error: null,
  }
}

beforeEach(() => {
  applyNoteEdit.mockReset()
  applyNoteEdit.mockResolvedValue(undefined)
  recordDecision.mockClear()
  bindNoteEditDecision.mockClear()
  navigateNoteLink.mockClear()
})

describe('ChatNotePatchCard', () => {
  it('lands the edit once the reply settles, and Undo lands the reverse patch', async () => {
    const view = await render(<ChatToolChip part={editPart()} turnStatus="streaming" />)
    await expect.element(view.getByText(/^−\s*- call the surveyor$/)).toBeVisible()
    await expect
      .element(view.getByText(/^\+\s*- \[ \] call the surveyor \[\[House\]\]$/))
      .toBeVisible()
    expect(view.getByRole('button', { name: 'Apply' }).query()).toBeNull()

    await view.rerender(<ChatToolChip part={editPart()} turnStatus="done" />)
    await vi.waitFor(() => {
      expect(applyNoteEdit).toHaveBeenCalledWith('notes/atlas.md', {
        oldText: '- call the surveyor',
        newText: '- [ ] call the surveyor [[House]]',
      })
      expect(bindNoteEditDecision).toHaveBeenCalledWith('e1')
      expect(recordDecision).toHaveBeenCalledWith('accepted')
    })
    await view.unmount()

    applyNoteEdit.mockClear()
    recordDecision.mockClear()
    const landed = await render(
      <ChatToolChip part={editPart({ decision: 'accepted' })} turnStatus="done" />,
    )
    await expect.element(landed.getByRole('group', { name: 'Edited Atlas' })).toBeVisible()
    await landed.getByRole('button', { name: 'Undo' }).click()
    await vi.waitFor(() => {
      expect(applyNoteEdit).toHaveBeenCalledWith('notes/atlas.md', {
        oldText: '- [ ] call the surveyor [[House]]',
        newText: '- call the surveyor',
      })
      expect(recordDecision).toHaveBeenCalledWith('rejected')
    })
    await landed.unmount()
  })

  it('leaves an older pending edit to Apply, and keeps a failed write pending with its reason', async () => {
    applyNoteEdit.mockRejectedValue(new Error('The note changed since this edit.'))
    const view = await render(<ChatToolChip part={editPart()} turnStatus="done" />)
    expect(applyNoteEdit).not.toHaveBeenCalled()
    await view.getByRole('button', { name: 'Apply' }).click()
    await expect.element(view.getByRole('alert')).toHaveTextContent('The note changed')
    expect(recordDecision).not.toHaveBeenCalled()
    await expect.element(view.getByRole('button', { name: 'Apply' })).toBeVisible()
    await view.unmount()
  })

  it('retries saving a retained append after typing without applying it twice, even after remount', async () => {
    let disk = '# Atlas\n'
    let failWrite = true
    let typed = false
    let ready = false
    const session = createNoteSession({
      path: 'notes/atlas.md',
      io: {
        read: async () => disk,
        write: async (_path, contents) => {
          if (failWrite) {
            // The user types during the first attempt; the automatic retry
            // fails too and must keep that typing.
            if (!typed) {
              typed = true
              session.editorChanged(`${contents}USER TYPING\n`)
            }
            throw new Error('disk full')
          }
          disk = contents
        },
      },
      classify: () => 'exact',
      onSnapshot: (snapshot) => {
        ready = snapshot.status === 'ready'
      },
      applyContent: () => {},
      saveDebounceMs: 60_000,
    })
    session.load()
    await vi.waitFor(() => expect(ready).toBe(true))
    applyNoteEdit.mockImplementation(async () => {
      await session.commitBodyTransform((source) => `${source}CHAT APPEND\n`)
    })
    const consoleError = vi.spyOn(console, 'error').mockImplementation(() => {})
    let view = await render(
      <ChatToolChip part={editPart({ oldText: '', newText: 'CHAT APPEND' })} turnStatus="done" />,
    )
    try {
      await view.getByRole('button', { name: 'Apply' }).click()
      await expect
        .element(view.getByRole('alert'))
        .toHaveTextContent('The edit is still in the note')
      expect(view.getByRole('button', { name: 'Undo' }).query()).toBeNull()
      expect(recordDecision).not.toHaveBeenCalled()
      expect(disk).toBe('# Atlas\n')
      await view.unmount()
      view = await render(
        <ChatToolChip part={editPart({ oldText: '', newText: 'CHAT APPEND' })} turnStatus="done" />,
      )

      failWrite = false
      await view.getByRole('button', { name: 'Retry save' }).click()
      await vi.waitFor(() => expect(recordDecision).toHaveBeenCalledWith('accepted'))
      expect(applyNoteEdit).toHaveBeenCalledOnce()
      expect(disk).toBe('# Atlas\nCHAT APPEND\nUSER TYPING\n')
    } finally {
      session.discard()
      consoleError.mockRestore()
      await view.unmount()
    }
  })

  it('renders a refused edit as a plain chip with the reason', async () => {
    const view = await render(
      <ChatToolChip
        part={editPart({ oldText: '', newText: '', error: 'This note is marked private.' })}
        turnStatus="done"
      />,
    )
    await expect.element(view.getByText(/This note is marked private/)).toBeVisible()
    expect(view.getByRole('group').query()).toBeNull()
    await view.unmount()
  })
})
