import { beforeEach, describe, expect, it } from 'vitest'
import { implicitSessions } from '@kore/core/cyber-brain/sessions'
import { noteWriteLine } from './cyber-brain-runs'
import { fakeD1 } from './d1-fake'
import { NoteStore } from './store'
import { callTool } from './tools'

let store: NoteStore

beforeEach(async () => {
  store = new NoteStore(fakeD1().binding)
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
