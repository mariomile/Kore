import { beforeEach, describe, expect, it } from 'vitest'
import { fakeD1 } from './d1-fake'
import { NoteStore } from './store'
import { callTool } from './tools'

const CALLER = { agent: 'Ada', canWrite: true }

function episode(day: string, title: string, summary: string, next = ''): string {
  return `---\ntype: episode\nagent: grok\ndate: ${day}\nended: ${day}T10:00:00Z\n---\n# ${title}\n\n${summary}\n${next === '' ? '' : `\n## Next\n\n- ${next}\n`}`
}

const VAULT: Readonly<Record<string, string>> = {
  'AGENTS.md': '---\ncyber_brain: "0.7"\n---\n# Brain\n',
  'System/identity/NOW.md': '# NOW\n\n- Open the second bakery\n',
  'System/identity/USER.md': '# USER\n\n- Never write to a customer without asking her\n',
  'System/memory/loops.md': [
    '# Loops',
    '## loop-calls\n- title: Chiamare i primi clienti\n- resurface: 2026-01-10\n- status: open',
    '## loop-oven\n- title: Repair the oven\n- status: open',
    '## loop-done\n- title: Lista dei primi clienti\n- status: closed\n',
  ].join('\n\n'),
  'System/memory/decisions/2026-01-05-famiglie.md':
    '---\nstatus: accepted\ndate: 2026-01-05\n---\n# Le famiglie sono i primi clienti\n',
  'System/memory/decisions/2026-01-06-oven.md':
    '---\nstatus: accepted\ndate: 2026-01-06\n---\n# Electric oven\n',
  'System/memory/episodes/2026/01/2026-01-07-1000-clienti.md': episode(
    '2026-01-07',
    'Primi clienti chiamati',
    'Quattro chiamate.',
    'Chiamare gli altri sei',
  ),
  ...Object.fromEntries(
    Array.from({ length: 8 }, (_, index) => [
      `System/memory/episodes/2026/02/2026-02-0${index + 1}-1000-oven.md`,
      episode(`2026-02-0${index + 1}`, `Oven ${index + 1}`, 'Looked at the oven.'),
    ]),
  ),
  'System/archive/Old.md': '- I primi clienti erano due [source: chat; since: 2025-01-01]\n',
  'System/skills/sell.md': '- I primi clienti pagano [source: example; since: 2025-01-01]\n',
  'System/memory/inbox/grok/2026-02-01.md':
    '- [fact] primi clienti in coda -> ? [source: chat; since: 2026-02-01]\n',
  'Projects/Forno.md': [
    '# Forno',
    '- Il primo cliente è Bo [source: [[2026-01-07-1000-clienti]]; since: 2026-01-07]',
    '- I primi clienti sono due [source: chat; since: 2026-01-01; until: 2026-01-20]',
    '- I primi clienti sono dieci [source: chat; since: 2026-01-20; was: sono due]',
    '- 2026-01-07: chiamati quattro dei primi clienti [source: chat; since: 2026-01-07]',
    '- The oven bakes forty loaves [source: manual; since: 2026-01-02]\n',
  ].join('\n'),
  'Knowledge/Trovare clienti.md': '# Trovare i primi clienti\n\nParlare con dieci persone.\n',
  'Knowledge/Ovens.md': '# Ovens\n\nHow to clean one.\n',
}

let store: NoteStore

async function fill(notes: readonly (readonly [string, string])[]): Promise<void> {
  store = new NoteStore(fakeD1().binding)
  await store.ensureSchema()
  await store.writeMany(notes.map(([path, source]) => ({ path, source, baseVersion: 0 })))
}

beforeEach(async () => {
  await fill(Object.entries(VAULT))
})

async function run(name: string, args: Readonly<Record<string, unknown>>): Promise<unknown> {
  const result = await callTool(store, name, args, CALLER)
  const text = result.content[0]?.text ?? ''
  return result.isError === true ? text : JSON.parse(text)
}

describe('brief', () => {
  it('gathers what is on the topic, however old, and nothing on something else', async () => {
    const { brief } = (await run('brief', { topic: 'primi clienti' })) as { brief: string }

    expect(brief).toContain('## Last session on the topic\n**Primi clienti chiamati**: grok')
    expect(brief).toContain('- next: Chiamare gli altri sei\n- 2026-02-08 grok: Oven 8')
    expect(brief).toContain('- Never write to a customer without asking her')
    expect(brief).toContain('(past 2026-01-10, check if still open)\n- (1 more open')
    expect(brief).toContain('- 2026-01-05 Le famiglie sono i primi clienti (accepted, ')
    expect(brief).toContain('- Knowledge/Trovare clienti.md (changed ')
    expect(brief).toContain(
      '- I primi clienti sono dieci (Projects/Forno, since 2026-01-20, from chat, before: sono due)',
    )
    expect(brief).toContain('## Dated events\n- 2026-01-07: chiamati quattro')
    for (const foreign of ['Electric oven', 'forty loaves', 'Lista dei', 'erano due', 'Ovens.md']) {
      expect(brief).not.toContain(foreign)
    }
  })

  it('gives the same text whatever the order the notes came in', async () => {
    const first = await run('brief', { topic: 'primi clienti' })
    await fill(Object.entries(VAULT).reverse())
    expect(await run('brief', { topic: 'primi clienti' })).toEqual(first)
  })
})

describe('facts', () => {
  it('gives what holds true, the most useful first, and says how much it left out', async () => {
    expect(await run('facts', { query: 'primi clienti', limit: 2 })).toEqual({
      facts: [
        {
          fact: 'I primi clienti sono dieci',
          path: 'Projects/Forno.md',
          source: 'chat',
          since: '2026-01-20',
          was: 'sono due',
        },
        {
          fact: 'Il primo cliente è Bo',
          path: 'Projects/Forno.md',
          source: '[[2026-01-07-1000-clienti]]',
          since: '2026-01-07',
        },
      ],
      leftOut: 1,
    })
  })

  it('looks at another day', async () => {
    const facts = await run('facts', { query: 'clienti', at: '2026-01-02' })
    expect(facts).toMatchObject({ facts: [{ fact: 'I primi clienti sono due' }] })
    expect(await run('facts', { query: 'clienti', at: 'May' })).toContain('YYYY-MM-DD')
  })

  it('says when it read only the closest notes', async () => {
    await fill([
      ...Object.entries(VAULT),
      ...Array.from(
        { length: 101 },
        (_, index) =>
          [
            `People/P${index}.md`,
            `- Buys ${index} loaves [source: chat; since: 2026-01-01]\n`,
          ] as const,
      ),
    ])
    expect(await run('facts', { query: 'loaves', limit: 1 })).toMatchObject({
      leftOut: 99,
      note: expect.stringContaining('closest notes'),
    })
  })

  it('answers with nothing when no fact is on the topic', async () => {
    expect(await run('facts', { query: 'vela' })).toEqual({ facts: [] })
  })
})
