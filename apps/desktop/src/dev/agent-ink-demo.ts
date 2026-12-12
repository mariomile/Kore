import { todayIso } from '@/lib/dates'

/**
 * Dev harness only (`?agentInk`): a backup history in which agents worked
 * while you were away, so agent ink is visible in the browser: Claude Code
 * wrote the last two lines of today's note 25 minutes ago (saying why), and Knowledge
 * Manager added a note before that, after your own last commit. Without
 * the flag the harness has no backup, like a vault that never set one up.
 */

const MINUTE = 60_000

export function agentInkDemoOn(): boolean {
  return new URLSearchParams(window.location.search).has('agentInk')
}

/** The `git_activity` page: newest first. */
export function agentInkDemoActivity(): unknown {
  const now = Date.now()
  const agent = (name: string): { key: string; value: string }[] => [
    { key: 'Kore-Agent', value: name },
  ]
  const commit = (
    id: string,
    minutesAgo: number,
    authorName: string,
    trailers: { key: string; value: string }[],
    files: { path: string; kind: string }[],
  ): unknown => ({
    commit: id,
    timeMs: now - minutesAgo * MINUTE,
    authorName,
    authorEmail: '',
    summary: 'Update notes',
    trailers,
    files,
  })
  return {
    commits: [
      commit(
        'dev-ink-claude',
        25,
        'Claude Code',
        [
          ...agent('Claude Code'),
          { key: 'Kore-Why', value: 'Added the follow-ups from the Acme call' },
        ],
        [{ path: `daily/${todayIso()}.md`, kind: 'modified' }],
      ),
      commit('dev-ink-km', 70, 'Knowledge Manager', agent('Knowledge Manager'), [
        { path: 'notes/kore-v2.md', kind: 'modified' },
        { path: 'notes/offsite-plan.md', kind: 'added' },
      ]),
      commit('dev-ink-owner', 180, 'You', [], [{ path: 'notes/kore-v2.md', kind: 'modified' }]),
    ],
    next: null,
  }
}

/** The `git_blame` answer for `content`: its last two non-empty lines are Claude's. */
export function agentInkDemoBlame(path: string, content: string): unknown {
  const lines = content.split('\n')
  const filled = lines.flatMap((line, index) => (line.trim() === '' ? [] : [index + 1]))
  const inked = path === `daily/${todayIso()}.md` ? new Set(filled.slice(-2)) : new Set<number>()
  return {
    hunks: lines.map((_, index) => ({
      startLine: index + 1,
      lines: 1,
      commit: inked.has(index + 1) ? 'dev-ink-claude' : 'dev-ink-owner',
    })),
    commits: {
      'dev-ink-claude': {
        timeMs: Date.now() - 25 * MINUTE,
        authorName: 'Claude Code',
        authorEmail: '',
        trailers: [{ key: 'Kore-Agent', value: 'Claude Code' }],
      },
      'dev-ink-owner': {
        timeMs: Date.now() - 180 * MINUTE,
        authorName: 'You',
        authorEmail: '',
        trailers: [],
      },
    },
  }
}
