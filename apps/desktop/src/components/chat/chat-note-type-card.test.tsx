import { beforeEach, describe, expect, it, vi } from 'vitest'
import { render } from 'vitest-browser-react'
import type { AssistantPart, NoteToolResult } from '@kore/core'

const applyNoteType = vi.hoisted(() => vi.fn<() => Promise<void>>())
const recordDecision = vi.hoisted(() => vi.fn())
const bindNoteEditDecision = vi.hoisted(() => vi.fn(() => recordDecision))
const navigate = vi.hoisted(() => vi.fn())
const navigateNoteLink = vi.hoisted(() => vi.fn())

vi.mock('@/hooks/use-apply-note-type', () => ({ useApplyNoteType: () => applyNoteType }))
vi.mock('@/hooks/use-apply-note-edit', () => ({ useApplyNoteEdit: () => vi.fn() }))
vi.mock('@/providers/chat-provider', () => ({
  useChatSession: () => ({ bindNoteEditDecision }),
}))
vi.mock('@/routing/router', () => ({ useRouter: () => ({ navigate }) }))
vi.mock('@/hooks/use-note-link-navigation', () => ({
  useNoteLinkNavigation: () => navigateNoteLink,
}))

const { ChatToolChip } = await import('./chat-tool-chip')

type TypeResult = Extract<NoteToolResult, { tool: 'setNoteType' }>

function typePart(overrides: Partial<TypeResult> = {}): Extract<AssistantPart, { kind: 'tool' }> {
  return {
    kind: 'tool',
    call: {
      tool: 'setNoteType',
      toolCallId: 'n1',
      path: 'notes/The Dispossessed.md',
      tag: 'book',
    },
    result: {
      tool: 'setNoteType',
      toolCallId: 'n1',
      path: 'notes/The Dispossessed.md',
      tag: 'book',
      remove: false,
      error: null,
      decision: 'pending',
      ...overrides,
    },
    error: null,
  }
}

beforeEach(() => {
  applyNoteType.mockReset()
  applyNoteType.mockResolvedValue(undefined)
  recordDecision.mockClear()
  bindNoteEditDecision.mockClear()
  navigate.mockClear()
  navigateNoteLink.mockClear()
})

describe('ChatNoteTypeCard', () => {
  it('lands the type once the reply settles, and Undo takes it back off', async () => {
    const view = await render(<ChatToolChip part={typePart()} turnStatus="streaming" />)
    await expect.element(view.getByText('#book')).toBeVisible()
    await expect.element(view.getByText('Add')).toBeVisible()

    await view.rerender(<ChatToolChip part={typePart()} turnStatus="done" />)
    await vi.waitFor(() => {
      expect(applyNoteType).toHaveBeenCalledWith({
        path: 'notes/The Dispossessed.md',
        tag: 'book',
        remove: false,
      })
      expect(recordDecision).toHaveBeenCalledWith('accepted')
    })
    await view.unmount()

    applyNoteType.mockClear()
    recordDecision.mockClear()
    const landed = await render(
      <ChatToolChip part={typePart({ decision: 'accepted' })} turnStatus="done" />,
    )
    await expect
      .element(landed.getByRole('group', { name: 'Set the type of The Dispossessed' }))
      .toBeVisible()
    await landed.getByRole('button', { name: 'Undo' }).click()
    await vi.waitFor(() => {
      expect(applyNoteType).toHaveBeenCalledWith({
        path: 'notes/The Dispossessed.md',
        tag: 'book',
        remove: true,
      })
      expect(recordDecision).toHaveBeenCalledWith('rejected')
    })
    await landed.unmount()
  })

  it('reads as a removal when the change takes the tag off', async () => {
    const view = await render(
      <ChatToolChip part={typePart({ remove: true, decision: 'accepted' })} turnStatus="done" />,
    )
    await expect
      .element(view.getByRole('group', { name: 'Took a type off The Dispossessed' }))
      .toBeVisible()
    await expect.element(view.getByText('Remove')).toBeVisible()
    await view.unmount()
  })

  it('leaves an older pending type to Apply, and keeps a failed write pending with its reason', async () => {
    applyNoteType.mockRejectedValue(new Error('The note’s types changed since this change.'))
    const failed = await render(<ChatToolChip part={typePart()} turnStatus="done" />)
    expect(applyNoteType).not.toHaveBeenCalled()
    await failed.getByRole('button', { name: 'Apply' }).click()
    await expect.element(failed.getByRole('alert')).toHaveTextContent('types changed')
    expect(recordDecision).not.toHaveBeenCalled()
    await failed.unmount()
  })

  it('renders a refusal as a plain chip with nothing to undo', async () => {
    const refused = await render(
      <ChatToolChip
        part={typePart({ error: 'The note already has this type.' })}
        turnStatus="done"
      />,
    )
    await expect.element(refused.getByText(/already has this type/)).toBeVisible()
    expect(refused.getByRole('group').query()).toBeNull()
    await refused.unmount()
  })
})
