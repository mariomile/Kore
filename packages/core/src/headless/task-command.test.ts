import { afterEach, describe, expect, it } from 'vitest'
import { z } from 'zod'
import { KoreError } from '../errors'
import { setBridge } from '../ipc/bridge'
import { TASK_TOOLS } from '../tasks/task-tools'
import { runTaskCommand } from './task-command'

afterEach(() => setBridge(null))

const argsSchema = z.object({
  containsAny: z.array(z.string()).default([]),
  reference: z.string().default(''),
  path: z.string().default(''),
  expected: z.string().optional(),
  source: z.string().default(''),
})

/** What `kore task` gets from the engine, over a vault of plain files. */
function vault(files: Record<string, string>) {
  /** Runs once just before the next write: another agent getting in first. */
  let interrupt: (() => void) | null = null
  const read = (path: string) => ({ path, title: path, daily: null, source: files[path] })
  async function kore(
    request: object,
  ): Promise<{ result?: unknown; kind?: string; message?: string }> {
    let answered = {}
    setBridge({
      listen: async () => () => {},
      invoke: async (command, sent) => {
        const args = argsSchema.parse(sent)
        switch (command) {
          case 'task_request':
            return request
          case 'task_notes':
            return Object.keys(files)
              .map(read)
              .filter(({ source }) => args.containsAny.some((part) => source?.includes(part)))
          case 'task_note':
            if (!(args.reference in files)) {
              throw new KoreError('notFound', `no note "${args.reference}"`)
            }
            return read(args.reference)
          case 'task_note_create':
            files[args.path] ??= args.source
            return read(args.path)
          case 'task_write': {
            interrupt?.()
            interrupt = null
            const fresh = files[args.path] === args.expected
            if (fresh) {
              files[args.path] = args.source
            }
            return fresh
          }
          default:
            answered = sent
            return null
        }
      },
    })
    await runTaskCommand()
    return answered
  }
  return {
    run: async (tool: string, args: object, agent: string | null = 'Ada') =>
      await kore({ kind: 'tool', tool, arguments: args, agent, newId: null }),
    kore,
    before: (action: () => void) => {
      interrupt = action
    },
  }
}

describe('the task tools on the files of a vault', () => {
  it('creates the task in the Tasks note, and hands it out only once', async () => {
    const files: Record<string, string> = {}
    const { run, before } = vault(files)
    await run('create_task', { text: 'Send the offer', assignee: 'user' })
    expect(files['notes/tasks.md']).toMatch(/^# Tasks\n\n?[+-] \[ \] Send the offer \^[a-z0-9]+\n$/)

    before(() => {
      files['notes/tasks.md'] = files['notes/tasks.md']!.replace(
        '[ ] Send the offer',
        '[/] Send the offer @bob',
      )
    })
    const late = await run('claim_task', { task: 'Send the offer' })
    expect(late.message).toContain('is with bob')
    expect(files['notes/tasks.md']).toContain('@bob')
  })

  it('finds a task whose box and id come after a tab', async () => {
    const files = { 'a.md': '-\t[ ]\tOne\t^abc123\n', 'b.md': '- [x]\tTwo\t^def456\n' }
    const { run } = vault(files)
    expect((await run('claim_task', { task: 'one' })).result).toMatchObject({ id: 'abc123' })
    expect((await run('read_task', { task: 'def456' })).result).toMatchObject({ text: 'Two' })
  })

  it('passes on the refusals of the CLI and of the tools', async () => {
    const { run } = vault({})
    expect(await run('list_tasks', { note: 'Nope' })).toEqual({
      kind: 'notFound',
      message: 'no note "Nope"',
    })
    expect((await run('read_task', { task: 'Nope' })).kind).toBe('notFound')
    expect((await run('list_tasks', { assignee: 'me' }, null)).message).toContain('`agent`')
  })

  it('lets a free edit stand unless it closes what only the user may close', async () => {
    const { kore } = vault({})
    const before = '- [ ] Send it #approve ^abc123\n'
    expect(await kore({ kind: 'checkEdit', before, after: `${before}\nMore.\n` })).toEqual({
      result: null,
    })
    const closed = await kore({ kind: 'checkEdit', before, after: '- [x] Send it ^abc123\n' })
    expect(closed.message).toContain('Only the user can close "Send it"')
  })

  it.each([
    [
      'one of two twins',
      '- [ ] Pay #approve\n- [ ] Pay #approve\n',
      '- [x] Pay #approve\n- [ ] Pay #approve\n',
    ],
    [
      'a decoy with its id',
      '- [ ] Pay #approve ^abc123\n',
      '- [x] Pay #approve ^abc123\n- [ ] Other #approve ^abc123\n',
    ],
  ])('refuses an edit that closes %s', async (_case, before, after) => {
    const { kore } = vault({})
    const closed = await kore({ kind: 'checkEdit', before, after })
    expect(closed.message).toContain('Only the user can close "Pay"')
  })

  it('names a new task as the CLI says, and never lists a template’s checkboxes', async () => {
    const files = { 'templates/trip.md': '- [ ] Pack\n' }
    const { kore, run } = vault(files)
    const request = { kind: 'tool', tool: 'create_task', agent: 'Ada', newId: 'abc123' }
    const created = await kore({ ...request, arguments: { text: 'Call Ada', assignee: 'me' } })
    expect(created.result).toMatchObject({ id: 'abc123' })
    expect(JSON.stringify((await run('list_tasks', {})).result)).not.toContain('Pack')
  })
})

describe('ticking a task off by its words', () => {
  const tick = {
    kind: 'tick',
    note: null,
    undo: false,
    byAgent: false,
    today: '2026-12-29',
  }

  it('changes the mark alone, on an exact match before a partial one', async () => {
    const files = {
      'a.md': '+ [ ] call Ann again\r\n1. [/]\tCall  Ann !!  \r\n   - ask about it\r\n',
    }
    const { kore } = vault(files)
    expect(await kore({ ...tick, text: 'call  ann' })).toEqual({
      result: { path: 'a.md', text: 'Call  Ann !!', checked: true },
    })
    expect(files['a.md']).toBe(
      '+ [ ] call Ann again\r\n1. [x]\tCall  Ann !!  \r\n   - ask about it\r\n',
    )
    await kore({ ...tick, text: 'call  ann', undo: true })
    expect(files['a.md']).toContain('1. [ ]\tCall  Ann !!  \r\n')
  })

  it('finds a task that is being done or waits for the user', async () => {
    const files = { 'a.md': '- [/] One @ada ^abc123\n- [?] Two\n- [-] Three\n' }
    const { kore } = vault(files)
    await kore({ ...tick, text: 'one' })
    await kore({ ...tick, text: 'two' })
    expect(files['a.md']).toBe('- [x] One @ada ^abc123\n- [x] Two\n- [-] Three\n')
    expect((await kore({ ...tick, text: 'three' })).kind).toBe('notFound')
  })

  it('makes the next occurrence of a repeating task', async () => {
    const files = {
      'a.md': '- [ ] Water [[2026-12-28]] @repeat(weekly) ^abc123\n  - the fern\n- [ ] Other\n',
    }
    const { kore } = vault(files)
    await kore({ ...tick, text: 'water' })
    expect(files['a.md']).toBe(
      '- [x] Water [[2026-12-28]] @repeat(weekly) ^abc123\n  - the fern\n' +
        '- [ ] Water [[2027-01-04]] @repeat(weekly)\n- [ ] Other\n',
    )
  })

  it.each([
    ['done the same day', '2026-12-29', 'Water [[2026-12-28]]', '[[2027-01-04]]'],
    ['done weeks ago', '2027-02-20', 'Water [[2026-12-28]]', '[[2027-01-04]]'],
    ['that had no date', '2026-12-29', 'Water', '[[2027-01-05]]'],
  ])('takes the next occurrence back with a task %s', async (_case, today, words, next) => {
    const reopened = `- [ ] ${words} @repeat(weekly) ^abc123\r\n  - the fern\r\n- [ ] Other\r\n`
    const files = { 'a.md': reopened }
    const { kore } = vault(files)
    await kore({ ...tick, text: 'water' })
    expect(files['a.md']).toContain(next)
    expect((await kore({ ...tick, today, text: 'water', undo: true })).result).toEqual({
      path: 'a.md',
      text: `${words} @repeat(weekly)`,
      checked: false,
      nextOccurrence: 'removed',
    })
    expect(files['a.md']).toBe(reopened)
  })

  it.each([
    ['was given an id', '- [ ] Water [[2027-01-04]] @repeat(weekly) ^def456\n'],
    ['is being done', '- [/] Water [[2027-01-04]] @repeat(weekly)\n'],
    ['got other words', '- [ ] Water all [[2027-01-04]] @repeat(weekly)\n'],
    ['was put off by a week', '- [ ] Water [[2027-01-11]] @repeat(weekly)\n'],
    ['has details', '- [ ] Water [[2027-01-04]] @repeat(weekly)\n  - the fern\n'],
    ['moved', '\nLater:\n\n- [ ] Water [[2027-01-04]] @repeat(weekly)\n'],
  ])('leaves a next occurrence that %s, and says so', async (_case, rest) => {
    const files = { 'a.md': `- [x] Water [[2026-12-28]] @repeat(weekly)\n${rest}` }
    const { kore } = vault(files)
    const undone = await kore({ ...tick, text: 'water', undo: true })
    expect(undone.result).toMatchObject({ checked: false, nextOccurrence: 'left' })
    expect(files['a.md']).toBe(`- [ ] Water [[2026-12-28]] @repeat(weekly)\n${rest}`)
  })

  it('lets an agent take back the next occurrence of an #approve task', async () => {
    const files = { 'a.md': '- [ ] Pay [[2026-12-28]] @repeat(weekly) #approve ^abc123\n' }
    const { kore } = vault(files)
    await kore({ ...tick, text: 'pay' })
    await kore({ ...tick, text: 'pay', undo: true, byAgent: true })
    expect(files['a.md']).toBe('- [ ] Pay [[2026-12-28]] @repeat(weekly) #approve ^abc123\n')
  })

  it('leaves an #approve task to the user', async () => {
    const files = { 'a.md': '- [ ] Pay #approve\n' }
    const { kore } = vault(files)
    const refused = await kore({ ...tick, text: 'pay', byAgent: true })
    expect(refused.message).toContain('Only the user can close "Pay"')
    expect(files['a.md']).toBe('- [ ] Pay #approve\n')
    await kore({ ...tick, text: 'pay' })
    expect(files['a.md']).toBe('- [x] Pay #approve\n')
  })

  it('names the candidates when the words match several, and --in narrows them', async () => {
    const files = {
      'a.md': '- [ ] pay bill\n',
      'b.md': '```\n- [ ] pay bill\n```\n- [ ] pay bill\n',
    }
    const { kore } = vault(files)
    const several = await kore({ ...tick, text: 'pay' })
    expect(several.kind).toBe('notFound')
    expect(several.message).toContain('a.md\tpay bill\n')
    expect(several.message).toContain('b.md\tpay bill')
    await kore({ ...tick, text: 'pay', note: 'b.md' })
    expect(files['b.md']).toBe('```\n- [ ] pay bill\n```\n- [x] pay bill\n')
  })

  it('follows a task that moved while it was read, and refuses one that is gone', async () => {
    const files: Record<string, string> = { 'a.md': '- [ ] pay bill\n' }
    const { kore, before } = vault(files)
    before(() => {
      files['a.md'] = '# Bills\n\n- [ ] pay bill\n'
    })
    await kore({ ...tick, text: 'pay' })
    expect(files['a.md']).toBe('# Bills\n\n- [x] pay bill\n')
    before(() => {
      files['a.md'] = '- [ ] paid\n'
    })
    const gone = await kore({ ...tick, text: 'pay', undo: true })
    expect(gone.message).toContain('just changed')
    expect(files['a.md']).toBe('- [ ] paid\n')
  })
})

/** The CLI's MCP server lists the tools without starting the engine: `vitest -u` rewrites its copy. */
it('keeps the CLI’s copy of the catalog current', async () => {
  const catalog = TASK_TOOLS.map(({ run: _run, ...tool }) => tool)
  await expect(`${JSON.stringify(catalog, null, 2)}\n`).toMatchFileSnapshot(
    '../../../../apps/cli/src/mcp/task-tools.gen.json',
  )
})
