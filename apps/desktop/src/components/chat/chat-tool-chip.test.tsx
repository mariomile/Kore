import { beforeEach, describe, expect, it, vi } from 'vitest'
import { render } from 'vitest-browser-react'
import type { AssistantPart } from '@kore/core'
import { ChatToolChip } from './chat-tool-chip'

const writeProperties = vi.hoisted(() => vi.fn<() => Promise<void>>())
const recordDecision = vi.hoisted(() => vi.fn())
const bindNoteEditDecision = vi.hoisted(() => vi.fn(() => recordDecision))

vi.mock('@/lib/tags/use-commit-note-property', async (importOriginal) => ({
  ...(await importOriginal<typeof import('@/lib/tags/use-commit-note-property')>()),
  useWriteNoteProperties: () => writeProperties,
}))
vi.mock('@/providers/chat-provider', () => ({
  useChatSession: () => ({ bindNoteEditDecision }),
}))
vi.mock('@/hooks/use-note-link-navigation', () => ({
  useNoteLinkNavigation: () => vi.fn(),
}))
const openExternalUrl = vi.hoisted(() => vi.fn())
vi.mock('@/editor/open-external-link', async (importOriginal) => ({
  ...(await importOriginal<typeof import('@/editor/open-external-link')>()),
  openExternalUrl,
}))

beforeEach(() => {
  writeProperties.mockReset()
  writeProperties.mockResolvedValue(undefined)
  recordDecision.mockClear()
})

function setPropertyPart(
  result: Extract<
    NonNullable<Extract<AssistantPart, { kind: 'tool' }>['result']>,
    { tool: 'setProperty' }
  > | null,
): Extract<AssistantPart, { kind: 'tool' }> {
  return {
    kind: 'tool',
    call: { tool: 'setProperty', toolCallId: 'c1', path: 'notes/dune.md', key: 'rating' },
    result,
    error: null,
  }
}

describe('ChatToolChip browse', () => {
  it('labels the settled page by title and reopens it in the built-in browser', async () => {
    const view = await render(
      <ChatToolChip
        part={{
          kind: 'tool',
          call: { tool: 'browse', toolCallId: 'c1', url: 'https://example.com/docs' },
          result: {
            tool: 'browse',
            toolCallId: 'c1',
            url: 'https://example.com/docs/intro',
            title: 'Example Docs',
            error: null,
          },
          error: null,
        }}
      />,
    )

    await expect.element(view.getByText('Browsed')).toBeInTheDocument()
    await view.getByRole('button', { name: 'Example Docs' }).click()
    expect(openExternalUrl).toHaveBeenCalledWith('https://example.com/docs/intro')
  })

  it('falls back to the host while pending and shows a settled failure', async () => {
    const pending = await render(
      <ChatToolChip
        part={{
          kind: 'tool',
          call: { tool: 'browse', toolCallId: 'c1', url: 'https://example.com/docs' },
          result: null,
          error: null,
        }}
      />,
    )
    await expect.element(pending.getByRole('button', { name: 'example.com' })).toBeInTheDocument()

    const failed = await render(
      <ChatToolChip
        part={{
          kind: 'tool',
          call: { tool: 'readPage', toolCallId: 'c2' },
          result: {
            tool: 'readPage',
            toolCallId: 'c2',
            url: null,
            title: null,
            error: 'no embedded browser is open',
          },
          error: null,
        }}
      />,
    )
    await expect.element(failed.getByText(/no embedded browser is open/)).toBeInTheDocument()
  })
})

describe('ChatToolChip memory', () => {
  it('says what the kit kept, and why a write was refused', async () => {
    const saved = await render(
      <ChatToolChip
        part={{
          kind: 'tool',
          call: { tool: 'memory', toolCallId: 'm1', action: 'open_loop', label: 'Send the deck' },
          result: {
            tool: 'memory',
            toolCallId: 'm1',
            action: 'open_loop',
            label: 'Send the deck',
            output: 'opened loop-1',
            error: null,
          },
          error: null,
        }}
      />,
    )
    await expect.element(saved.getByText(/Opened loop: Send the deck/)).toBeInTheDocument()

    const refused = await render(
      <ChatToolChip
        part={{
          kind: 'tool',
          call: { tool: 'memory', toolCallId: 'm2', action: 'remember', label: 'x' },
          result: {
            tool: 'memory',
            toolCallId: 'm2',
            action: 'remember',
            label: 'x',
            output: null,
            error: 'This vault has no cyber-brain memory kit',
          },
          error: null,
        }}
      />,
    )
    await expect.element(refused.getByText(/Couldn’t save to memory/)).toBeInTheDocument()
    await expect.element(refused.getByText(/no cyber-brain memory kit/)).toBeInTheDocument()
  })
})

describe('ChatToolChip setProperty', () => {
  const settled = {
    tool: 'setProperty',
    toolCallId: 'c1',
    path: 'notes/dune.md',
    key: 'rating',
    error: null,
    value: 4.5,
    previous: 3,
    decision: 'pending',
  } as const

  it('writes the value once the reply settles, and Undo writes the old one back', async () => {
    const view = await render(
      <ChatToolChip part={setPropertyPart(settled)} turnStatus="streaming" />,
    )
    await view.rerender(<ChatToolChip part={setPropertyPart(settled)} turnStatus="done" />)
    await vi.waitFor(() => {
      expect(writeProperties).toHaveBeenCalledWith('notes/dune.md', { rating: 4.5 })
      expect(recordDecision).toHaveBeenCalledWith('accepted')
    })
    await view.unmount()

    writeProperties.mockClear()
    recordDecision.mockClear()
    const landed = await render(
      <ChatToolChip part={setPropertyPart({ ...settled, decision: 'accepted' })} />,
    )
    await expect.element(landed.getByText(/Set rating → 4\.5/)).toBeVisible()
    await landed.getByRole('button', { name: 'Undo' }).click()
    await vi.waitFor(() => {
      expect(writeProperties).toHaveBeenCalledWith('notes/dune.md', { rating: 3 })
      expect(recordDecision).toHaveBeenCalledWith('rejected')
    })
    await landed.unmount()
  })

  it('writes a clear as an unset, and offers no Undo without the value it replaced', async () => {
    const clearView = await render(
      <ChatToolChip part={setPropertyPart({ ...settled, value: null, previous: undefined })} />,
    )
    await clearView.getByRole('button', { name: 'Apply' }).click()
    await vi.waitFor(() =>
      expect(writeProperties).toHaveBeenCalledWith('notes/dune.md', { rating: undefined }),
    )
    await clearView.unmount()

    const legacy = await render(
      <ChatToolChip
        part={setPropertyPart({ ...settled, previous: undefined, decision: 'accepted' })}
      />,
    )
    await expect.element(legacy.getByText(/Set rating/)).toBeVisible()
    expect(legacy.getByRole('button', { name: 'Undo' }).query()).toBeNull()
    await legacy.unmount()
  })
})

describe('ChatToolChip — a call that failed before it ran', () => {
  const failedPart: Extract<AssistantPart, { kind: 'tool' }> = {
    kind: 'tool',
    call: { tool: 'failed', toolCallId: 'f1', name: 'list_collection' },
    result: null,
    error: 'Invalid input for list_collection: limit: Too big: expected number to be <=100',
  }

  it('reads as one quiet line and keeps the error behind a click', async () => {
    const view = await render(<ChatToolChip part={failedPart} />)
    const toggle = view.getByRole('button', { name: /Couldn’t list the collection/ })
    await expect.element(toggle).toHaveAttribute('aria-expanded', 'false')
    expect(view.container.textContent).not.toContain('Too big')
    expect(view.container.querySelector('.text-destructive')).toBeNull()
    await toggle.click()
    await expect.element(view.getByText(/limit: Too big/)).toBeVisible()
  })

  it('spaces out the name of a tool it does not know', async () => {
    const view = await render(
      <ChatToolChip
        part={{
          ...failedPart,
          call: { tool: 'failed', toolCallId: 'f2', name: 'mcp__kore__open_note' },
        }}
      />,
    )
    await expect.element(view.getByText(/Couldn’t mcp kore open note/)).toBeVisible()
  })
})
