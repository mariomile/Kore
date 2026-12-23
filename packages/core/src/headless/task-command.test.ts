import { afterEach, describe, expect, it } from 'vitest'
import { z } from 'zod'
import { KoreError } from '../errors'
import { setBridge } from '../ipc/bridge'
import { TASK_TOOLS } from '../tasks/task-tools'
import { runTaskCommand } from './task-command'

afterEach(() => setBridge(null))

const argsSchema = z.object({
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
            return Object.keys(files).map(read)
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

/** The CLI's MCP server lists the tools without starting the engine: `vitest -u` rewrites its copy. */
it('keeps the CLI’s copy of the catalog current', async () => {
  const catalog = TASK_TOOLS.map(({ run: _run, ...tool }) => tool)
  await expect(`${JSON.stringify(catalog, null, 2)}\n`).toMatchFileSnapshot(
    '../../../../apps/cli/src/mcp/task-tools.gen.json',
  )
})
