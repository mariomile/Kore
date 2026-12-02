import { describe, expect, it } from 'vitest'
import {
  AGENT_IDLE_AFTER_MS,
  AGENT_READ_GLOW_MS,
  agentPresenceChangesWithTime,
  agentPresenceClockKey,
  createAgentPresenceStore,
} from './agent-presence'

describe('agent presence', () => {
  it('follows an agent from reading to writing to idle with its writes kept for undo', () => {
    const store = createAgentPresenceStore()
    store.apply({ agent: 'Claude Code', kind: 'read', path: 'a.md', title: 'A', atMs: 0 })
    expect(store.snapshot(100)[0]).toMatchObject({
      status: 'reading',
      current: 'a.md',
      reading: ['a.md'],
    })

    const undo = { oldText: 'x\n', newText: '' }
    store.apply({
      agent: 'Claude Code',
      kind: 'write',
      path: 'b.md',
      lines: ['x'],
      undo,
      atMs: 200,
    })
    expect(store.snapshot(300)[0]).toMatchObject({ status: 'writing', current: 'b.md' })

    store.apply({ agent: 'Claude Code', kind: 'done', atMs: 400 })
    const idle = store.snapshot(60_000)[0]!
    expect(idle).toMatchObject({ status: 'idle', current: null, reading: [] })
    expect(idle.writes).toEqual([{ path: 'b.md', lines: ['x'], undo, atMs: 200 }])

    store.dropWrite('Claude Code', idle.writes[0]!)
    expect(store.snapshot(60_000)).toEqual([])
  })

  it('starts a new sitting when an agent with nothing to undo comes back', () => {
    const store = createAgentPresenceStore()
    store.apply({ agent: 'Codex', kind: 'read', path: 'a.md', title: 'A', atMs: 0 })
    store.apply({
      agent: 'Codex',
      kind: 'read',
      path: 'b.md',
      title: 'B',
      atMs: AGENT_IDLE_AFTER_MS + 1,
    })
    expect(store.snapshot(AGENT_IDLE_AFTER_MS + 2)[0]!.titles).toEqual({ 'b.md': 'B' })
  })

  it('says an agent is showing a note until it does something else', () => {
    const store = createAgentPresenceStore()
    store.apply({ agent: 'Claude Code', kind: 'show', path: 'a.md', passages: ['x'], atMs: 100 })
    expect(store.snapshot(200)[0]).toMatchObject({ status: 'showing', current: 'a.md' })
    expect(store.snapshot(200)[0]?.reading).toEqual(['a.md'])
    store.apply({ agent: 'Claude Code', kind: 'read', path: 'b.md', atMs: 300 })
    expect(store.snapshot(400)[0]).toMatchObject({ status: 'reading', current: 'b.md' })
  })
})

describe('agent presence clock', () => {
  it('ticks while time can change the picture and stops once agents only wait for Undo', () => {
    const store = createAgentPresenceStore()
    store.apply({ agent: 'Codex', kind: 'read', path: 'a.md', atMs: 0 })
    expect(agentPresenceChangesWithTime(store.snapshot(100))).toBe(true)

    store.apply({
      agent: 'Codex',
      kind: 'write',
      path: 'a.md',
      lines: ['x'],
      undo: { oldText: 'x\n', newText: '' },
      atMs: 200,
    })
    expect(agentPresenceChangesWithTime(store.snapshot(300))).toBe(true)
    const waiting = store.snapshot(AGENT_IDLE_AFTER_MS + 1_000)
    expect(waiting[0]).toMatchObject({ status: 'idle' })
    expect(agentPresenceChangesWithTime(waiting)).toBe(false)
    expect(agentPresenceChangesWithTime([])).toBe(false)
  })

  it('keys only what time changes', () => {
    const store = createAgentPresenceStore()
    store.apply({ agent: 'Codex', kind: 'read', path: 'a.md', atMs: 0 })
    const glowing = agentPresenceClockKey(store.snapshot(100))
    expect(agentPresenceClockKey(store.snapshot(200))).toBe(glowing)
    expect(agentPresenceClockKey(store.snapshot(AGENT_READ_GLOW_MS + 1))).not.toBe(glowing)
  })
})
