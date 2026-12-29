import { beforeEach, describe, expect, it, vi } from 'vitest'
import { implicitSessions } from '@kore/core/cyber-brain/sessions'
import { formatCyberBrainRunRecord } from '@kore/core/cyber-brain/format'
import { noteWriteLine, openSessionRuns } from './cyber-brain-runs'
import { fakeD1, type FakeD1 } from './d1-fake'
import { meterTraffic } from './d1-traffic'
import { NoteStore } from './store'
import { callTool } from './tools'

let database: FakeD1
let store: NoteStore

beforeEach(async () => {
  database = fakeD1()
  store = new NoteStore(database.binding)
  await store.ensureSchema()
})

const grok = { agent: 'Grok', canWrite: true }

async function run(name: string, args: Record<string, unknown>) {
  const result = await callTool(store, name, args, grok)
  const text = result.content[0]?.text ?? ''
  return { error: result.isError === true, value: result.isError ? null : JSON.parse(text) }
}

const month = () => new Date().toISOString().slice(0, 7)
const runsText = async () => (await store.get(`System/runs/${month()}.md`))?.source ?? ''

describe('note writes over Kore Cloud', () => {
  it('leave a run record each, and the episode claims them', async () => {
    await store.write({
      path: 'AGENTS.md',
      source: '---\ncyber_brain: "0.5"\n---\n# Brain\n',
      baseVersion: 0,
    })

    expect((await run('create_note', { title: 'Atlas', body: 'Kickoff.' })).error).toBe(false)
    expect((await run('append_to_note', { note: 'Atlas', markdown: '- one\n- two' })).error).toBe(
      false,
    )
    expect(
      (await run('edit_note', { note: 'Atlas', oldText: 'Kickoff.', newText: 'Kickoff done.' }))
        .error,
    ).toBe(false)

    const runs = await runsText()
    expect(runs).toContain('- agent: grok\n- skill: create_note\n')
    expect(runs).toContain(
      '- summary: create_note: Atlas\n- write: notes/atlas.md | (new file) | # Atlas',
    )
    expect(runs).toContain('- write: notes/atlas.md | (none) | (appended 2 lines)')
    expect(runs).toContain('- write: notes/atlas.md | Kickoff. | Kickoff done.')

    // Without an episode the work still shows as one session in Memory.
    const before = implicitSessions({ runs: [runs] })
    expect(before).toHaveLength(1)
    expect(before[0]).toMatchObject({ agent: 'grok', title: 'Atlas' })
    expect(before[0]!.runs).toHaveLength(3)

    const episode = await run('log_episode', { title: 'Atlas kickoff', summary: 'Set up Atlas.' })
    expect(episode.error).toBe(false)
    const path = (episode.value as { path: string }).path
    const note = (await store.get(path))?.source ?? ''
    for (const key of before[0]!.runs) expect(note).toContain(`  - "${key}"`)
    expect(note).toContain(`started: ${before[0]!.started}\n`)
    expect(note).toContain('touched:\n  - "[[atlas]]"\n')

    const after = await runsText()
    expect(after).toContain('(0 facts, 3 runs)')
    expect(implicitSessions({ runs: [after], episodes: [{ path, text: note }] })).toEqual([])

    // The next write after the episode starts a new session.
    await run('append_to_note', { note: 'Atlas', markdown: 'Later.' })
    const next = await run('log_episode', { title: 'Atlas later', summary: 'One more line.' })
    const nextNote = (await store.get((next.value as { path: string }).path))?.source ?? ''
    expect(nextNote.match(/^ {2}- "/gm)).toHaveLength(2) // one touched note, one run
  })

  it('leave nothing in a vault without cyber-brain', async () => {
    expect((await run('create_note', { title: 'Plain' })).error).toBe(false)
    expect(await runsText()).toBe('')
  })
})

describe('a month of agent work', () => {
  /** A run log as long as a busy month leaves, `records` runs that ended days ago. */
  function longRunLog(records: number): string {
    const runs = Array.from({ length: records }, (_, index) =>
      formatCyberBrainRunRecord({
        iso: `${month()}-01T00:00:00Z`,
        agent: 'ada',
        skill: 'append_to_note',
        summary: `append_to_note: Garden ${index}`,
        // What agents really leave there: tasks, their ids, and links to the notes at work.
        writes: [
          `Garden/Bed ${index}.md | (none) | - [ ] water [[notes/atlas]] @grok ^bed${index}`,
        ],
      }),
    )
    return `# Runs ${month()}\n\n${runs.join('\n\n')}\n`
  }

  beforeEach(async () => {
    await store.write({
      path: 'AGENTS.md',
      source: '---\ncyber_brain: "0.5"\n---\n# Brain\n',
      baseVersion: 0,
    })
    await store.write({
      path: `System/runs/${month()}.md`,
      source: longRunLog(1_800),
      baseVersion: 0,
    })
    await run('create_note', {
      title: 'Atlas',
      body: 'Kickoff.\n\n- [ ] Call Lume @grok ^lume1\n- [ ] Pay Lume @grok ^lume2',
    })
  })

  it.each([
    ['create_note', { title: 'Borealis' }],
    ['append_to_note', { note: 'Atlas', markdown: 'One line.' }],
    ['edit_note', { note: 'Atlas', oldText: 'Kickoff.', newText: 'Kickoff done.' }],
    ['set_properties', { note: 'Atlas', set: { status: 'active' } }],
    ['move_note', { from: 'notes/atlas.md', to: 'notes/borealis.md' }],
    ['create_task', { text: 'Write to Lume', assignee: 'me', note: 'Atlas' }],
    ['claim_task', { task: 'lume1' }],
    ['update_task', { task: 'lume1', comment: 'Halfway.' }],
    ['complete_task', { task: 'lume1', outcome: 'Called.' }],
    ['remember', { text: 'Atlas ships in May', source: 'chat' }],
    ['log_episode', { title: 'Atlas', summary: 'Set it up.', facts: ['It ships in May'] }],
  ])('%s never carries the run log through the Worker', async (tool, args) => {
    const before = await runsText()
    const traffic = meterTraffic(database)

    expect((await run(tool, args)).error).toBe(false)

    expect(before.length).toBeGreaterThan(400_000)
    expect(traffic.characters).toBeLessThan(120_000)
    const after = await runsText()
    expect(after.startsWith(before)).toBe(true)
    expect(after.slice(before.length)).toMatch(/^\n## \S+ grok \w+\n- agent: grok\n.*\n$/s)
  })

  it.each([
    ['list_tasks', { assignee: 'me' }, 'lume2'],
    ['read_note', { note: 'Atlas' }, 'Kickoff.'],
    ['recent_notes', {}, 'notes/atlas.md'],
    ['facts', { query: 'Garden' }, 'facts'],
    ['brief', { topic: 'Garden' }, 'brief'],
    ['search', { query: 'Atlas' }, 'notes/atlas.md'],
    ['note_neighborhood', { note: 'Atlas' }, 'Atlas'],
  ])('%s never reads the run log whole', async (tool, args, expected) => {
    const traffic = meterTraffic(database)
    const { error, value } = await run(tool, args)
    expect(error).toBe(false)
    expect(JSON.stringify(value)).toContain(expected)
    expect(traffic.characters).toBeLessThan(120_000)
  })

  it('leaves the links a run log quotes as they were when their note moves', async () => {
    const moved = await run('move_note', { from: 'notes/atlas.md', to: 'notes/borealis.md' })
    expect(moved.value).toMatchObject({ rewritten: [], failed: [] })
    expect(await runsText()).toContain('[[notes/atlas]]')
  })

  it('keeps the note and its record together: neither is written alone', async () => {
    const before = await runsText()
    database.sqlite.exec(
      `CREATE TRIGGER full BEFORE UPDATE ON notes WHEN new.path GLOB '*/runs/*'
       BEGIN SELECT RAISE(ABORT, 'disk full'); END`,
    )
    vi.spyOn(console, 'error').mockImplementation(() => {})
    expect(await run('append_to_note', { note: 'Atlas', markdown: 'Lost?' })).toMatchObject({
      error: true,
    })
    database.sqlite.exec('DROP TRIGGER full')

    expect((await store.get('notes/atlas.md'))?.source).not.toContain('Lost?')
    expect(await runsText()).toBe(before)
  })

  it('still keeps the memory when the run log is full', async () => {
    const path = `System/runs/${month()}.md`
    const full = `# Runs\n\n${'x'.repeat(999_900)}\n`
    const { version } = (await store.get(path))!
    await store.write({ path, source: full, baseVersion: version })

    const kept = await run('remember', { text: 'Atlas ships in May', source: 'chat' })

    expect(kept).toMatchObject({ error: false, value: { queued: true } })
    expect(await runsText()).toBe(full)
  })

  it('keeps no copy of a log that only grew, and one of a log that lost text', async () => {
    const path = `System/runs/${month()}.md`
    await run('append_to_note', { note: 'Atlas', markdown: 'More.' })
    expect(await store.history.of(path, 10)).toEqual([])
    const { version } = (await store.get(path))!
    await store.write({ path, source: '# Runs\n', baseVersion: version })
    expect(await store.history.of(path, 10)).toHaveLength(1)
  })
})

describe('openSessionRuns', () => {
  const at = (minute: number) =>
    new Date(Date.UTC(2026, 9, 14, 8, minute)).toISOString().replace('.000Z', 'Z')
  const record = (iso: string, agent: string, skill = 'append_to_note') =>
    formatCyberBrainRunRecord({
      iso,
      agent,
      skill,
      summary: 'x'.repeat(150),
      writes: ['a | b | c'],
    })
  const runsOf = async (records: readonly string[], now: string) => {
    await store.write({
      path: 'System/runs/2026-10.md',
      source: `# Runs\n\n${records.join('\n\n')}\n`,
      baseVersion: 0,
    })
    return await openSessionRuns(store, 'System', 'ada', now)
  }

  it('finds the whole session however long its log is', async () => {
    // One run a minute for ten hours, past the first piece of the log that is read.
    const records = Array.from({ length: 600 }, (_, minute) => record(at(minute), 'ada'))
    const open = await runsOf([record(at(0), 'ada', 'episode'), ...records.slice(1)], at(600))
    expect(open).toHaveLength(599)
    expect(open[0]?.at).toBe(at(1))
  })

  it('stops at a gap, and numbers runs that share a second', async () => {
    const others = Array.from({ length: 600 }, (_, minute) => record(at(minute), 'grok'))
    const records = [record(at(0), 'ada'), ...others, ...[1, 2].map(() => record(at(599), 'ada'))]
    const open = await runsOf(records, at(600))
    expect(open.map((entry) => entry.key)).toEqual([
      `${at(599)} ada append_to_note`,
      `${at(599)} ada append_to_note #2`,
    ])
  })

  it('goes back to the month before only for a session that crosses into it', async () => {
    await store.write({
      path: 'System/runs/2026-09.md',
      source: `# Runs\n\n${record('2026-09-30T23:50:00Z', 'ada')}\n`,
      baseVersion: 0,
    })
    expect(
      await runsOf([record('2026-10-01T00:05:00Z', 'ada')], '2026-10-01T00:10:00Z'),
    ).toHaveLength(2)
  })
})

describe('noteWriteLine', () => {
  it('keeps exact lines only where undo can put them back', () => {
    expect(
      noteWriteLine({ kind: 'append', path: 'a.md', title: 'a', markdown: '\n- single\n' }),
    ).toBe('a.md | (none) | - single')
    expect(
      noteWriteLine({ kind: 'edit', path: 'a.md', title: 'a', oldText: 'x\ny', newText: 'z' }),
    ).toBe('a.md | (edited) | (1 lines)')
    expect(
      noteWriteLine({ kind: 'edit', path: 'a.md', title: 'a', oldText: '', newText: 'tail' }),
    ).toBe('a.md | (none) | tail')
    expect(noteWriteLine({ kind: 'append', path: 'a.md', title: 'a', markdown: '| a | b |' })).toBe(
      'a.md | (none) | (appended 1 lines)',
    )
    expect(
      noteWriteLine({ kind: 'properties', path: 'a.md', title: 'a', keys: ['status', 'tags'] }),
    ).toBe('a.md | (properties) | (status, tags)')
  })
})
