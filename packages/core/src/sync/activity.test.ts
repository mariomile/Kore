import { describe, expect, it } from 'vitest'
import {
  activityAuthor,
  activityAuthorKey,
  byOwner,
  groupSittings,
  type ActivityCommit,
} from './activity'

const MINUTE = 60 * 1000

function commit(
  id: string,
  minutes: number,
  author: string,
  files: ActivityCommit['files'],
  agent?: string,
): ActivityCommit {
  return {
    commit: id,
    timeMs: minutes * MINUTE,
    authorName: author,
    authorEmail: '',
    byOwner: agent === undefined,
    summary: 'Update notes',
    trailers: agent === undefined ? [] : [{ key: 'Kore-Agent', value: agent }],
    files,
  }
}

describe('activityAuthor', () => {
  it('names an agent by its own address when its commit carries no trailer', () => {
    const as = (authorName: string, authorEmail: string) => {
      const commit = { authorName, authorEmail, trailers: [] }
      return activityAuthor({ ...commit, byOwner: byOwner(commit, null) })
    }
    expect(as('Claude (dream)', 'noreply@anthropic.com')).toEqual({
      kind: 'agent',
      name: 'Claude (dream)',
    })
    expect(as('Grok Bot', 'grok-bot@agents.kore')).toEqual({ kind: 'agent', name: 'Grok Bot' })
    expect(as('Marta', 'marta@example.com')).toEqual({ kind: 'owner', name: 'Marta' })
  })

  it('names every other writer by its own author, and only the owner as the owner', () => {
    const owner = { name: 'martacolombo', email: 'marta@example.com' }
    const as = (authorName: string, authorEmail: string) => {
      const commit = { authorName, authorEmail, trailers: [] }
      return activityAuthor({ ...commit, byOwner: byOwner(commit, owner) })
    }
    expect(as('martacolombo', 'marta@example.com')).toEqual({ kind: 'owner', name: 'martacolombo' })
    expect(as('Marta Colombo', 'marta@work.example')).toEqual({
      kind: 'owner',
      name: 'Marta Colombo',
    })
    expect(as('Kore', 'backup@kore.local')).toEqual({ kind: 'owner', name: 'Kore' })
    expect(as('Marta Colombo', '1+martacolombo@users.noreply.github.com').kind).toBe('owner')
    expect(as('knowledge-curator', 'knowledge-curator@vault.example')).toEqual({
      kind: 'agent',
      name: 'Knowledge curator',
    })
    expect(as('Robin', 'marta.colombo@mail.bot.example')).toEqual({ kind: 'agent', name: 'Robin' })
    expect(as('', 'homeplan@vault.example')).toEqual({ kind: 'agent', name: 'Homeplan' })
    expect(
      as('github-actions[bot]', '41898315+github-actions[bot]@users.noreply.github.com').kind,
    ).toBe('agent')
    expect(activityAuthorKey(as('Knowledge curator', 'curator@local'))).toBe(
      activityAuthorKey(as('knowledge-curator', 'knowledge-curator@vault.example')),
    )
  })

  it("counts every commit as the owner's when the repository has no identity", () => {
    expect(byOwner({ authorName: 'homeplan', authorEmail: 'homeplan@vault.example' }, null)).toBe(
      true,
    )
  })
})

describe('groupSittings', () => {
  it('groups one author’s close commits and names agents, the host and the owner', () => {
    const sittings = groupSittings([
      commit('e', 100, 'Marta', [{ path: 'notes/b.md', kind: 'modified' }]),
      commit('d', 90, 'Grok', [{ path: 'notes/a.md', kind: 'modified' }], 'Grok'),
      commit('c', 80, 'Grok', [{ path: 'notes/a.md', kind: 'added' }], 'Grok'),
      commit('b', 75, 'Kore host', [{ path: 'daily/x.md', kind: 'modified' }]),
      commit('a', 10, 'Kore host', [{ path: 'daily/x.md', kind: 'modified' }]),
    ])

    expect(sittings.map((sitting) => [sitting.author.kind, sitting.commits])).toEqual([
      ['owner', ['e']],
      ['agent', ['d', 'c']],
      ['host', ['b']],
      ['host', ['a']],
    ])
    const grok = sittings[1]!
    expect(grok.author).toEqual({ kind: 'agent', name: 'Grok' })
    expect(grok.notes).toEqual([{ path: 'notes/a.md', kind: 'added', commit: 'd' }])
    expect([grok.startMs, grok.endMs]).toEqual([80 * MINUTE, 90 * MINUTE])
  })

  it('leaves out the proposals Kore keeps in .kore/, never a note', () => {
    const sittings = groupSittings([
      commit('c', 30, 'Grok', [{ path: '.kore/proposals/1-a.json', kind: 'added' }], 'Grok'),
      commit(
        'b',
        20,
        'Grok',
        [
          { path: 'notes/a.md', kind: 'modified' },
          { path: '.kore/proposals/1-a.json', kind: 'deleted' },
        ],
        'Grok',
      ),
    ])
    expect(sittings.map((sitting) => sitting.commits)).toEqual([['b']])
    expect(sittings[0]?.notes.map((note) => note.path)).toEqual(['notes/a.md'])
  })
})
