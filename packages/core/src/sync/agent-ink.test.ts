import { describe, expect, it } from 'vitest'
import type { ActivityCommit } from './activity'
import {
  AGENT_INK_WINDOW_MS,
  agentInkFrom,
  agentInkSummary,
  agentTouches,
  awayRuns,
} from './agent-ink'

const MINUTE = 60 * 1000
const NOW = 10 * AGENT_INK_WINDOW_MS

function commit(
  id: string,
  minutesAgo: number,
  files: ActivityCommit['files'],
  agent?: string,
): ActivityCommit {
  return {
    commit: id,
    timeMs: NOW - minutesAgo * MINUTE,
    authorName: agent ?? 'Mario',
    authorEmail: '',
    byOwner: agent === undefined,
    summary: 'Update notes',
    trailers: agent === undefined ? [] : [{ key: 'Kore-Agent', value: agent }],
    files,
  }
}

const log = [
  commit('f', 10, [{ path: 'notes/a.md', kind: 'modified' }], 'Claude'),
  commit('e', 12, [{ path: 'notes/new.md', kind: 'added' }], 'Claude'),
  commit('d', 120, [{ path: 'daily/x.md', kind: 'modified' }]),
  commit('c', 200, [{ path: 'notes/b.md', kind: 'modified' }], 'Knowledge Manager'),
  commit('b', 2 * 24 * 60, [{ path: 'notes/old.md', kind: 'modified' }], 'Claude'),
]

describe('agentInkFrom', () => {
  it('inks agent runs inside the window and sums the ones since the owner last worked', () => {
    const ink = agentInkFrom(log, NOW, new Set())
    expect(ink.sittings.map((sitting) => sitting.id)).toEqual(['f', 'c'])
    expect(ink.ownerCommitMs).toBe(NOW - 120 * MINUTE)
    expect(awayRuns(ink.sittings, ink.ownerCommitMs, null).map((sitting) => sitting.id)).toEqual([
      'f',
    ])
    expect(ink.byCommit.get('e')?.id).toBe('f')
    expect([...ink.paths].sort()).toEqual(['notes/a.md', 'notes/b.md', 'notes/new.md'])
  })

  it('keeps the reason an agent gave for an inked commit', () => {
    const why = {
      ...log[0]!,
      trailers: [...log[0]!.trailers, { key: 'Kore-Why', value: ' Logged the call ' }],
    }
    const ink = agentInkFrom([why, ...log.slice(1)], NOW, new Set())
    expect([...ink.whyByCommit]).toEqual([['f', 'Logged the call']])
  })

  it('drops runs the person kept', () => {
    const ink = agentInkFrom(log, NOW, new Set(['f']))
    expect(ink.sittings.map((sitting) => sitting.id)).toEqual(['c'])
    expect(awayRuns(ink.sittings, ink.ownerCommitMs, null)).toEqual([])
    expect(ink.byCommit.has('e')).toBe(false)
  })
})

describe('awayRuns', () => {
  it('counts from when the owner last wrote and leaves the memory kit out', () => {
    const ink = agentInkFrom(
      [
        commit('k', 5, [{ path: 'System/runs/2026-12.md', kind: 'modified' }], 'Grok'),
        commit('j', 6, [{ path: 'System/memory/agents/grok.md', kind: 'modified' }], 'Grok'),
        ...log,
      ],
      NOW,
      new Set(),
    )
    // A write in Kore after the owner's last commit moves "since" forward.
    const since = awayRuns(ink.sittings, NOW - 11 * MINUTE, 'System')
    expect(since.map((sitting) => sitting.id)).toEqual([])
    // Before it, Claude's run is news; Grok's run touched only the kit.
    const away = awayRuns(ink.sittings, NOW - 300 * MINUTE, 'System')
    expect(away.map((sitting) => sitting.id)).toEqual(['f', 'c'])
    expect(awayRuns(ink.sittings, NOW - 300 * MINUTE, null).map((s) => s.id)).toEqual([
      'k',
      'f',
      'c',
    ])
  })
})

describe('agentInkSummary', () => {
  it('says what each agent did, once per note', () => {
    const ink = agentInkFrom(log, NOW, new Set())
    expect(agentInkSummary(ink.sittings)).toEqual([
      'Claude edited 1 note and added 1.',
      'Knowledge Manager edited 1 note.',
    ])
    expect(agentInkSummary(agentInkFrom([log[1]!], NOW, new Set()).sittings)).toEqual([
      'Claude added 1 note.',
    ])
  })
})

describe('agentTouches', () => {
  it('lists agent runs on the asked notes since a time, kept ones included, with their reason', () => {
    const why = {
      ...log[1]!,
      trailers: [...log[1]!.trailers, { key: 'Kore-Why', value: 'Filed the meeting' }],
    }
    const commits = [log[0]!, why, ...log.slice(2)]
    const inNotes = (path: string): boolean => path.startsWith('notes/')
    expect(agentTouches(commits, inNotes, NOW - 3 * 24 * 60 * MINUTE)).toEqual([
      {
        agent: 'Claude',
        endMs: NOW - 10 * MINUTE,
        notes: [
          { path: 'notes/a.md', kind: 'modified', commit: 'f' },
          { path: 'notes/new.md', kind: 'added', commit: 'e' },
        ],
        why: 'Filed the meeting',
      },
      {
        agent: 'Knowledge Manager',
        endMs: NOW - 200 * MINUTE,
        notes: [{ path: 'notes/b.md', kind: 'modified', commit: 'c' }],
        why: null,
      },
      {
        agent: 'Claude',
        endMs: NOW - 2 * 24 * 60 * MINUTE,
        notes: [{ path: 'notes/old.md', kind: 'modified', commit: 'b' }],
        why: null,
      },
    ])
    expect(agentTouches(commits, (path) => path === 'notes/b.md', NOW - 60 * MINUTE)).toEqual([])
    expect(agentTouches(commits, (path) => path === 'daily/x.md', 0)).toEqual([])
  })
})
