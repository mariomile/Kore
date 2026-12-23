import { describe, expect, it } from 'vitest'
import { z } from 'zod'
import { TASK_TOOLS } from '../tasks/task-tools'
import { runTaskCommand } from './task-command'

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
  async function kore(request: object): Promise<{ result?: unknown; message?: string }> {
    let answered = {}
    await runTaskCommand((command, json) => {
      const sent: object = JSON.parse(json)
      const args = argsSchema.parse(sent)
      switch (command) {
        case 'task_request':
          return JSON.stringify({ ok: request })
        case 'task_notes':
          return JSON.stringify({ ok: Object.keys(files).map(read) })
        case 'task_note':
          return JSON.stringify(
            args.reference in files
              ? { ok: read(args.reference) }
              : { error: { kind: 'notFound', message: `no note "${args.reference}"` } },
          )
        case 'task_note_or_new':
          files['Tasks.md'] ??= '# Tasks\n'
          return JSON.stringify({ ok: read('Tasks.md') })
        case 'task_write': {
          interrupt?.()
          interrupt = null
          const fresh = files[args.path] === args.expected
          if (fresh) {
            files[args.path] = args.source
          }
          return JSON.stringify({ ok: fresh })
        }
        default:
          answered = sent
          return JSON.stringify({ ok: null })
      }
    })
    return answered
  }
  return {
    run: async (tool: string, args: object, agent: string | null = 'Ada') =>
      await kore({ kind: 'tool', tool, arguments: args, agent }),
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
    expect(files['Tasks.md']).toMatch(/^# Tasks\n\n?[+-] \[ \] Send the offer \^[a-z0-9]+\n$/)

    before(() => {
      files['Tasks.md'] = files['Tasks.md']!.replace(
        '[ ] Send the offer',
        '[/] Send the offer @bob',
      )
    })
    const late = await run('claim_task', { task: 'Send the offer' })
    expect(late.message).toContain('is with bob')
    expect(files['Tasks.md']).toContain('@bob')
  })

  it('passes on the refusals of the CLI and of the tools', async () => {
    const { run } = vault({})
    expect((await run('list_tasks', { note: 'Nope' })).message).toBe('no note "Nope"')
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
})

/** The CLI's MCP server lists the tools without starting the engine: `vitest -u` rewrites its copy. */
it('keeps the CLI’s copy of the catalog current', async () => {
  const catalog = TASK_TOOLS.map(({ run: _run, ...tool }) => tool)
  await expect(`${JSON.stringify(catalog, null, 2)}\n`).toMatchFileSnapshot(
    '../../../../apps/cli/src/mcp/task-tools.json',
  )
})
