import { mkdirSync, mkdtempSync, rmSync, utimesSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { dirname, join } from 'node:path'
import { pathToFileURL } from 'node:url'
import { afterAll, beforeAll, describe, expect, it } from 'vitest'
import { fakeD1 } from './d1-fake'
import { NoteStore } from './store'
import { callTool } from './tools'

/*
 * The kit reads every note of a vault from the disk, Kore Cloud asks its
 * database for the closest ones: this holds both to the same brief and facts.
 */

/** What the test calls of the kit. */
interface Kit {
  readonly brief: (
    root: string,
    options: { readonly topic: string; readonly agent: string; readonly budget: number },
  ) => { readonly text: string }
  readonly facts: (
    root: string,
    query: string,
  ) => readonly { readonly file: string; readonly line: number }[]
}

/** An answer of the `brief` or the `facts` tool. */
interface Answer {
  readonly brief?: string
  readonly facts?: unknown
}

const KIT = join(import.meta.dirname, '../../../crates/kit-script/kit/scripts/brain.mjs')

const SUBJECTS = ['oven repair', 'price list', 'first customers', 'Bo Rossi', 'città vecchia']

function pick<Item>(items: readonly Item[], at: number): Item {
  return items[at % items.length]!
}

/** A memory of a bakery: many sessions, decisions, facts and plain notes on a few subjects. */
function bakery(): Record<string, string> {
  const files: Record<string, string> = {
    'AGENTS.md': '---\ncyber_brain: "0.7"\n---\n# Brain\n',
    'System/identity/NOW.md': '# NOW\n\n- Open the second bakery\n',
    'System/identity/USER.md': '# USER\n\n- Never write to customers without asking\n',
    'System/memory/loops.md': `# Loops\n\n${SUBJECTS.map(
      (subject, index) =>
        `## loop-${index}\n- title: Finish ${subject}\n- status: ${index === 1 ? 'closed' : 'open'}\n- resurface: 2026-01-1${index}\n`,
    ).join('\n')}`,
    // Nothing but its folder tells what it is about.
    'Škoda/Prices.md': '# Prices\n\nTen a month.\n',
    'System/archive/Old prices.md': '- The oven cost ten [source: chat; since: 2025-01-01]\n',
    'System/memory/inbox/ada/2026-02-01.md':
      '- [fact] The oven is new -> ? [source: chat; since: 2026-02-01]\n',
  }
  for (let index = 0; index < 60; index += 1) {
    const subject = pick(SUBJECTS, index)
    const other = pick(SUBJECTS, index * 3 + 1)
    const day = `2026-${index < 30 ? '01' : '02'}-${String((index % 28) + 1).padStart(2, '0')}`
    files[`System/memory/episodes/${day}-${index}.md`] =
      `---\ntype: episode\nagent: grok\ndate: ${day}\nended: ${day}T10:00:00Z\n---\n# Work on ${subject}\n\nWe looked at it.\n\n## Next\n\n- Go on with ${other.split(' ')[0]}\n`
    if (index % 4 === 0) {
      files[`System/memory/decisions/${day}-${index}.md`] =
        `---\nstatus: ${index % 8 === 0 ? 'accepted' : 'superseded'}\ndate: ${day}\n---\n# About ${subject}\n\nRather than ${other}.\n`
    }
    files[`${pick(['Projects', 'People', 'Places'], index)}/${other} ${index}.md`] = [
      `# ${other} ${index}`,
      `- ${subject} takes ${index} days [source: chat; since: ${day}]`,
      `- Price: ${index % 5} euro [source: chat; since: 2026-01-01]`,
      `- ${day}: ${subject} seen again [source: chat; since: ${day}]`,
      `- ${subject} is over [source: chat; since: 2026-01-01; until: 2026-01-02]\n`,
    ].join('\n')
  }
  return files
}

const TOPICS = [
  '',
  ...SUBJECTS,
  'ovens',
  'oven price',
  'price',
  'the first customer of Bo Rossi',
  'people',
  'skoda',
  'agent',
  'status',
  'nothing here',
]

describe('Kore Cloud and the kit', () => {
  const root = mkdtempSync(join(tmpdir(), 'kore-kit-'))
  const database = fakeD1()
  const store = new NoteStore(database.binding)
  let kit: Kit

  beforeAll(async () => {
    const files = Object.entries(bakery())
    await store.ensureSchema()
    await store.writeMany(files.map(([path, source]) => ({ path, source, baseVersion: 0 })))
    const setChanged = database.sqlite.prepare('UPDATE notes SET updated_at = ? WHERE path = ?')
    for (const [index, [path, source]] of files.entries()) {
      const changed = new Date(Date.UTC(2026, 5, 1 + ((index * 7) % 90)))
      mkdirSync(dirname(join(root, path)), { recursive: true })
      writeFileSync(join(root, path), source)
      utimesSync(join(root, path), changed, changed)
      setChanged.run(changed.toISOString(), path)
    }
    kit = await import(/* @vite-ignore */ pathToFileURL(KIT).href)
  })

  afterAll(() => {
    rmSync(root, { recursive: true })
  })

  async function ask(tool: string, args: Record<string, unknown>): Promise<Answer> {
    const { content } = await callTool(store, tool, args, { agent: 'Ada', canWrite: true })
    const answer: Answer = JSON.parse(content[0]!.text)
    return answer
  }

  it.each(TOPICS)('give the same brief on "%s"', async (topic) => {
    for (const budget of [400, 2000]) {
      const { brief } = await ask('brief', { topic, budget })
      expect(brief).toBe(kit.brief(root, { topic, agent: 'ada', budget }).text)
    }
  })

  it.each(TOPICS.filter(Boolean))('give the same facts on "%s"', async (query) => {
    const { facts } = await ask('facts', { query, limit: 100 })
    const told = kit.facts(root, query)
    expect(facts).toEqual(
      told.slice(0, 100).map(({ file, line, ...fact }) => ({ path: file, ...fact })),
    )
  })
})
