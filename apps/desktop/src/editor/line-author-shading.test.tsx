import { afterEach, describe, expect, it, vi } from 'vitest'
import { page } from 'vitest/browser'
import { render } from 'vitest-browser-react'
import { agentInkFrom, type AgentInk, type NoteBlame } from '@kore/core'
import '@/test-utils/locator'
import { LINE_AUTHORS_READY } from './line-authors-plugin'
import { LineAuthorShading } from './line-author-shading'
import { NoteEditor } from './note-editor'

const gitBlame = vi.hoisted(() => vi.fn())
vi.mock('@kore/core', async (importOriginal) => ({
  ...(await importOriginal<typeof import('@kore/core')>()),
  gitBlame,
}))

const NO_INK = agentInkFrom([], 0, new Set())
const ink = vi.hoisted(() => ({ current: null as AgentInk | null }))
vi.mock('@/hooks/use-agent-ink', () => ({ useAgentInk: () => ink.current ?? NO_INK }))
vi.mock('@/providers/settings-provider', async (importOriginal) => ({
  ...(await importOriginal<typeof import('@/providers/settings-provider')>()),
  useSettings: () => ({ settings: { timeFormat: '24h' } }),
}))

const HEADER = '---\ntags: [plan]\n---\n'
const BODY = 'Mine\n\nWritten by Grok\n'

// Header lines 1-3 and the owner's "Mine" from one commit, Grok's line from another.
const BLAME: NoteBlame = {
  hunks: [
    { startLine: 1, lines: 5, commit: 'aaa' },
    { startLine: 6, lines: 1, commit: 'bbb' },
  ],
  commits: {
    aaa: { timeMs: 1, authorName: 'Mario', authorEmail: 'm@example.com', trailers: [] },
    bbb: {
      timeMs: 2,
      authorName: 'Grok',
      authorEmail: 'grok@agents.kore',
      trailers: [{ key: 'Kore-Agent', value: 'Grok' }],
    },
  },
}

afterEach(() => {
  gitBlame.mockReset()
  ink.current = null
})

async function renderNote(enabled: boolean) {
  return await render(
    <NoteEditor initialContent={BODY}>
      <LineAuthorShading enabled={enabled} path="notes/plan.md" generation={3} header={HEADER} />
    </NoteEditor>,
  )
}

describe('LineAuthorShading', () => {
  it('marks the agent’s line, leaves the owner’s plain, and blames header plus body', async () => {
    gitBlame.mockResolvedValue(BLAME)
    await renderNote(true)

    const agentLine = page.locate('.ProseMirror p.kore-line-author')
    await expect.element(agentLine).toHaveTextContent('Written by Grok')
    await expect.element(agentLine).toHaveAttribute('data-line-author', 'agent')
    expect(document.querySelectorAll('.ProseMirror .kore-line-author')).toHaveLength(1)
    expect(gitBlame).toHaveBeenCalledWith('notes/plan.md', HEADER + BODY, 3)
  })

  it('keeps one blame in flight and folds requests made meanwhile into one rerun', async () => {
    let finish: (blame: NoteBlame) => void = () => {}
    gitBlame.mockImplementationOnce(
      async () =>
        await new Promise<NoteBlame>((resolve) => {
          finish = resolve
        }),
    )
    gitBlame.mockResolvedValue(BLAME)
    await renderNote(true)
    await vi.waitFor(() => expect(gitBlame).toHaveBeenCalledTimes(1))

    const editor = document.querySelector('.ProseMirror')
    editor?.dispatchEvent(new Event(LINE_AUTHORS_READY))
    editor?.dispatchEvent(new Event(LINE_AUTHORS_READY))
    expect(gitBlame).toHaveBeenCalledTimes(1)

    finish(BLAME)
    await vi.waitFor(() => expect(gitBlame).toHaveBeenCalledTimes(2))
    await expect.element(page.locate('.ProseMirror p.kore-line-author')).toBeInTheDocument()
    expect(gitBlame).toHaveBeenCalledTimes(2)
  })

  it('runs no blame while the setting is off', async () => {
    gitBlame.mockResolvedValue(BLAME)
    await renderNote(false)
    await expect.element(page.locate('.ProseMirror p').first()).toBeInTheDocument()
    expect(gitBlame).not.toHaveBeenCalled()
    expect(document.querySelector('.kore-line-author')).toBeNull()
  })

  it('shows nothing when the vault has no backup to blame', async () => {
    gitBlame.mockRejectedValue(new Error('sync is not set up for this vault'))
    await renderNote(true)
    await vi.waitFor(() => expect(gitBlame).toHaveBeenCalled())
    expect(document.querySelector('.kore-line-author')).toBeNull()
  })

  it('inks an agent run nobody kept, with the setting off', async () => {
    gitBlame.mockResolvedValue(BLAME)
    ink.current = agentInkFrom(
      [
        {
          commit: 'bbb',
          timeMs: 2,
          authorName: 'Grok',
          authorEmail: 'grok@agents.kore',
          byOwner: false,
          summary: 'Update notes',
          trailers: [{ key: 'Kore-Agent', value: 'Grok' }],
          files: [{ path: 'notes/plan.md', kind: 'modified' }],
        },
      ],
      2,
      new Set(),
    )
    await renderNote(false)
    const mark = page.locate('.ProseMirror .kore-agent-mark')
    await expect.element(mark).toHaveAttribute('aria-label', 'Written by Grok')
    expect(mark.element().closest('p')?.textContent).toContain('Written by Grok')
    // The tint stays the setting's: ink alone adds only the mark.
    expect(document.querySelector('.kore-line-author')).toBeNull()
  })
})
