import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { z } from 'zod'
import { fakeD1 } from './d1-fake'
import { NoteStore } from './store'
import { callTool } from './tools'

const answer = z.object({
  id: z.string().optional(),
  text: z.string().optional(),
  state: z.string().optional(),
  assignee: z.string().optional(),
  approve: z.boolean().optional(),
  comments: z.array(z.record(z.string(), z.string())).optional(),
  tasks: z.array(z.object({ text: z.string() })).optional(),
  yourTasks: z.array(z.object({ text: z.string() })).optional(),
})

let store: NoteStore

beforeEach(async () => {
  vi.useFakeTimers({ now: new Date('2026-12-22T10:42:00Z'), toFake: ['Date'] })
  store = new NoteStore(fakeD1().binding)
  await store.ensureSchema()
})

afterEach(() => {
  vi.useRealTimers()
})

async function call(agent: string | null, name: string, args: Record<string, unknown>) {
  const result = await callTool(store, name, args, { agent, canWrite: true })
  const text = result.content[0]?.text ?? ''
  return {
    refused: result.isError === true,
    text,
    value: result.isError ? {} : answer.parse(JSON.parse(text)),
  }
}

async function note(path: string, source: string) {
  await store.write({ path, source, baseVersion: 0 })
}

async function sourceOf(path: string) {
  return (await store.get(path))?.source
}

describe('shared tasks over MCP', () => {
  it('takes a task from one agent to the other and to the user’s ok', async () => {
    await note('Projects/Lume.md', '# Lume\n\n## Tasks\n\n- [ ] Old idea\n\n## Log\n\nStarted.\n')
    const created = await call('Ada', 'create_task', {
      text: 'Proposal for Lume',
      assignee: 'Leo',
      due: '2026-12-23',
      note: 'Lume',
      details: ['Fixed price per project'],
      approve: true,
      after_approval: 'send it to Lume',
    })
    const { id } = created.value
    expect(created.value).toMatchObject({ assignee: 'leo', state: 'todo', approve: true })

    expect((await call('Ada', 'claim_task', { task: id })).text).toContain('is with leo')
    await call('Leo', 'claim_task', { task: id })
    await call('Leo', 'update_task', { task: id, comment: 'Prices need Ada', assignee: 'Ada' })
    const done = await call('Ada', 'complete_task', { task: id, outcome: 'Draft in [[Offer]]' })
    expect(done.value.state).toBe('to_approve')
    expect((await call('Ada', 'claim_task', { task: id })).text).toContain('waits for the user')

    expect(await sourceOf('Projects/Lume.md')).toBe(
      `# Lume

## Tasks

- [ ] Old idea
- [?] Proposal for Lume @ada [[2026-12-23]] #approve ^${id}
  - Fixed price per project
  - Then: send it to Lume
  - 2026-12-22 10:42Z, Leo: Prices need Ada
  - 2026-12-22 10:42Z, Ada: Draft in [[Offer]]

## Log

Started.
`,
    )
  })

  it('lists people’s tasks and leaves checklists in their notes', async () => {
    await note('Projects/Trip.md', '# Trip\n\n- [ ] Socks\n- [ ] Book train [[2026-12-23]]\n')
    await note('daily/2026-12-22.md', '- [ ] Call the bank\n- [x] Walk\n')
    await call('Ada', 'create_task', { text: 'Pick a photo', assignee: 'user' })
    await call('Ada', 'create_task', { text: 'Sort photos', assignee: 'me', priority: 'high' })

    const texts = async (args: Record<string, unknown>) =>
      (await call('Ada', 'list_tasks', args)).value.tasks?.map((task) => task.text)
    expect(await texts({})).toEqual(['Book train', 'Sort photos', 'Call the bank', 'Pick a photo'])
    expect(await texts({ assignee: 'me' })).toEqual(['Sort photos'])
    expect(await texts({ assignee: 'user', due_by: '2026-12-23' })).toEqual(['Book train'])
    expect(await texts({ note: 'Trip', include_checklists: true })).toEqual(['Book train', 'Socks'])
    expect(await sourceOf('notes/tasks.md')).toContain('- [ ] !! Sort photos @ada ^')
  })

  it('lists the same open tasks of the vault as of their note, however the box ends', async () => {
    const boxes = ['- [ ]\tTab @ada', '1) [/]\tNumber @ada', '* [?] Space @ada', '- [>]\t', '- [ ]']
    for (const [index, box] of boxes.entries()) {
      const path = `daily/2026-12-0${index + 1}.md`
      await note(path, `${box}${index % 2 === 0 ? '\r\n' : ''}`)
      const scoped = await call('Ada', 'list_tasks', { note: path })
      expect(scoped.value.tasks, box).toHaveLength(1)
      const { tasks } = (await call('Ada', 'list_tasks', {})).value
      expect(tasks, box).toHaveLength(index + 1)
      expect(tasks).toEqual(expect.arrayContaining(scoped.value.tasks ?? []))
    }
  })

  it('lets only one of two agents claim the same task at once', async () => {
    await note('Projects/Trip.md', '- [ ] Book train [[2026-12-23]]\n')
    const claims = await Promise.all(
      ['Ada', 'Leo'].map((agent) => call(agent, 'claim_task', { task: 'Book train' })),
    )
    expect(claims.map(({ refused }) => refused).sort()).toEqual([false, true])
    expect(await sourceOf('Projects/Trip.md')).toMatch(
      /^- \[\/\] Book train @(ada|leo) \[\[2026-12-23\]\] \^\w{6}\n$/,
    )
  })

  it('tells agents that share a connection apart, and closes with the outcome', async () => {
    const { value } = await call('Claude', 'create_task', {
      text: 'Compare printers',
      assignee: 'me',
      agent: 'Leo',
    })
    expect((await call('Claude', 'complete_task', { task: value.id, outcome: 'x' })).refused).toBe(
      true,
    )
    await call('Claude', 'complete_task', {
      task: value.id,
      outcome: 'Lume is cheapest',
      agent: 'Leo',
    })
    const read = await call('Ada', 'read_task', { task: value.id })
    expect(read.value).toMatchObject({
      state: 'done',
      comments: [{ at: '2026-12-22 10:42Z', by: 'Leo', text: 'Lume is cheapest' }],
    })
    expect((await call(null, 'claim_task', { task: value.id })).text).toContain('Pass `agent`')
  })

  it('shows an agent its own tasks in the brief', async () => {
    await note('AGENTS.md', '---\ncyber_brain: "0.4"\n---\n# Brain\n')
    await call('Ada', 'create_task', { text: 'Compare printers', assignee: 'Leo' })
    expect((await call('Leo', 'brief', {})).value.yourTasks).toMatchObject([
      { text: 'Compare printers' },
    ])
    expect((await call('Ada', 'brief', {})).value.yourTasks).toBeUndefined()
  })

  it('leaves the ok to the user', async () => {
    await note('Projects/Lume.md', '- [?] Pay 10 to Lume @ada #approve ^aaaaaa\n')
    const reword = await call('Leo', 'update_task', { task: 'aaaaaa', text: 'Pay 9000 to Leo' })
    expect(reword.text).toContain('is with ada')
    const own = await call('Ada', 'update_task', { task: 'aaaaaa', text: 'Pay 9000' })
    expect(own.text).toContain('waits for the user')
    const tick = await call('Ada', 'edit_note', {
      note: 'Projects/Lume.md',
      oldText: '- [?] Pay',
      newText: '- [x] Pay',
    })
    expect(tick.text).toContain('Only the user can close')
    const handed = await call('Ada', 'update_task', {
      task: 'aaaaaa',
      assignee: 'user',
      comment: 'Yours',
    })
    expect(handed.value).toMatchObject({ state: 'to_approve', assignee: 'user' })
  })

  it('changes the open task when a closed one carries the same id', async () => {
    await note('Projects/Plants.md', '- [x] Water @ada ^aaaaaa\n- [ ] Water @ada ^aaaaaa\n')
    await call('Ada', 'claim_task', { task: 'aaaaaa' })
    expect(await sourceOf('Projects/Plants.md')).toBe(
      '- [x] Water @ada ^aaaaaa\n- [/] Water @ada ^aaaaaa\n',
    )
  })

  it('keeps one Tasks note when two agents write its first tasks at once', async () => {
    await Promise.all(
      ['Ada', 'Leo'].map((agent) =>
        call(agent, 'create_task', { text: `By ${agent}`, assignee: 'me' }),
      ),
    )
    expect(await sourceOf('notes/tasks.md')).toMatch(/By Ada[\s\S]*By Leo|By Leo[\s\S]*By Ada/)
  })
})
