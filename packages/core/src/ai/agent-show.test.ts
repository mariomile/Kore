import { describe, expect, it } from 'vitest'
import { parseAgentActivity } from './agent-activity'
import {
  AGENT_SHOW_EXPIRES_MS,
  AGENT_SHOW_TYPING_GRACE_MS,
  createAgentShowStore,
} from './agent-show'

function show(atMs: number, path = 'notes/plan.md') {
  return { agent: 'Claude Code', kind: 'show', path, passages: ['- ship it'], atMs } as const
}

describe('agent show', () => {
  it('reads a show line from the activity log', () => {
    const text = JSON.stringify({
      at: 5_000,
      agent: 'MCP',
      client: 'claude-code',
      path: 'notes/plan.md',
      kind: 'show',
      title: 'Plan',
      passages: ['- ship it'],
    })
    expect(parseAgentActivity(text, 0)).toEqual([{ ...show(5_000), title: 'Plan' }])
  })

  it('waits for the user to stop typing before it switches', () => {
    const store = createAgentShowStore()
    store.request(show(10_000))
    const typedAt = 9_000
    expect(store.due(10_000, typedAt)).toBeNull()
    expect(store.waitMs(10_000, typedAt)).toBe(AGENT_SHOW_TYPING_GRACE_MS - 1_000)
    expect(store.due(typedAt + AGENT_SHOW_TYPING_GRACE_MS, typedAt)?.path).toBe('notes/plan.md')
  })

  it('keeps only the newest request and lights it once shown, until dismissed', () => {
    const store = createAgentShowStore()
    store.request(show(1_000, 'notes/old.md'))
    store.request(show(2_000))
    const due = store.due(2_000, -10_000)
    expect(due?.path).toBe('notes/plan.md')
    store.markShown(due!)
    expect(store.due(2_000, -10_000)).toBeNull()
    expect(store.shownIn('notes/plan.md')?.passages).toEqual(['- ship it'])
    expect(store.shownIn('notes/old.md')).toBeNull()
    store.dismiss(due!.id)
    expect(store.shownIn('notes/plan.md')).toBeNull()
  })

  it('drops a request that waited too long', () => {
    const store = createAgentShowStore()
    store.request(show(0))
    expect(store.due(AGENT_SHOW_EXPIRES_MS + 1, 0)).toBeNull()
    expect(store.waitMs(AGENT_SHOW_EXPIRES_MS + 1, 0)).toBeNull()
  })

  it('ignores every other kind of event', () => {
    const store = createAgentShowStore()
    store.request({ agent: 'Codex', kind: 'read', path: 'notes/plan.md', atMs: 0 })
    expect(store.waitMs(0, 0)).toBeNull()
  })
})
