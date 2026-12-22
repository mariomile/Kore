import { describe, expect, it } from 'vitest'
import { newSharedTask, patchSharedTask, readSharedTasks } from './shared-task'

const NOTE = `---
title: Lume
---
# Lume

- [?] !! Proposal for Lume @ada [[2026-12-22]] @15:00 #approve ^t7k2m9
  - Fixed price per project
  - 2026-12-22 10:42Z, Ada: three packages: small, medium, large
- [ ] Ask @ada about the logo

\`\`\`
- [ ] sample @leo
\`\`\`
`

describe('shared tasks', () => {
  it('reads who has a task, its stamps, its details and its comments', () => {
    const [proposal, ask, ...rest] = readSharedTasks(NOTE)
    expect(rest).toEqual([])
    expect(proposal).toMatchObject({
      line: 5,
      end: 8,
      state: 'to_approve',
      text: 'Proposal for Lume',
      id: 't7k2m9',
      assignee: 'ada',
      dueDate: '2026-12-22',
      dueTime: '15:00',
      priority: 'high',
      needsApproval: true,
      details: ['Fixed price per project'],
      comments: [
        { at: '2026-12-22 10:42Z', by: 'Ada', text: 'three packages: small, medium, large' },
      ],
    })
    expect(ask).toMatchObject({ assignee: null, text: 'Ask @ada about the logo', id: null })
  })

  it('changes only the task it is given, and keeps every other byte', () => {
    const task = readSharedTasks(NOTE)[0]!
    const next = patchSharedTask(
      NOTE,
      task,
      {
        state: 'todo',
        assignee: 'leo',
        dueDate: '2026-12-24',
        needsApproval: false,
        comment: { at: '2026-12-22 11:00Z', by: 'Ada', text: 'your turn' },
      },
      't7k2m9',
      '2026-12-22',
    )
    expect(next).toBe(
      NOTE.replace(
        '- [?] !! Proposal for Lume @ada [[2026-12-22]] @15:00 #approve ^t7k2m9',
        '- [ ] !! Proposal for Lume @leo [[2026-12-24]] @15:00 ^t7k2m9',
      ).replace('large\n', 'large\n  - 2026-12-22 11:00Z, Ada: your turn\n'),
    )
  })

  it('nests a comment under a tabbed CRLF task and rewords it without losing its stamps', () => {
    const source = '- Trip\r\n\t- [ ] Book train @ada [[2026-12-23]] @repeat(weekly)\r\n'
    const next = patchSharedTask(
      source,
      readSharedTasks(source)[0]!,
      { text: 'Book the night train', comment: { at: '2026-12-22 11:00Z', by: 'Ada', text: 'ok' } },
      'abc123',
      '2026-12-22',
    )
    expect(next).toBe(
      '- Trip\r\n\t- [ ] Book the night train @repeat(weekly) @ada [[2026-12-23]] ^abc123\r\n\t  - 2026-12-22 11:00Z, Ada: ok\r\n',
    )
  })

  it('adds the next occurrence of a repeating task, without the finished one’s id', () => {
    const source = '- [ ] Water plants @ada [[2026-12-22]] @repeat(weekly) ^aaaaaa\n'
    const next = patchSharedTask(
      source,
      readSharedTasks(source)[0]!,
      { state: 'done' },
      'aaaaaa',
      '2026-12-22',
    )
    expect(next).toBe(
      '- [x] Water plants @ada [[2026-12-22]] @repeat(weekly) ^aaaaaa\n- [ ] Water plants @ada [[2026-12-29]] @repeat(weekly)\n',
    )
  })

  it('writes a new task so it reads back the same', () => {
    const lines = newSharedTask(
      {
        text: 'Compare\nthree printers',
        assignee: 'leo',
        dueDate: '2026-12-24',
        needsApproval: true,
      },
      ['A2, 200 copies'],
      'zz11aa',
    )
    expect(lines).toEqual([
      '- [ ] Compare three printers @leo [[2026-12-24]] #approve ^zz11aa',
      '  - A2, 200 copies',
    ])
  })
})
