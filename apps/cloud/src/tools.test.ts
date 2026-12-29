import { afterEach, beforeEach, describe, expect, it } from 'vitest'
import { DEFAULT_VAULT_LAYOUT, setVaultLayout } from '@kore/core/graph/vault-layout'
import { fakeD1 } from './d1-fake'
import { NoteStore } from './store'
import { callTool, toolsFor } from './tools'

let store: NoteStore

beforeEach(async () => {
  store = new NoteStore(fakeD1().binding)
  await store.ensureSchema()
})

afterEach(() => {
  setVaultLayout(DEFAULT_VAULT_LAYOUT)
})

async function call(name: string, args: Record<string, unknown>) {
  const result = await callTool(store, name, args)
  const text = result.content[0]?.text ?? ''
  return {
    error: result.isError === true,
    text,
    value: (result.isError ? null : JSON.parse(text)) as unknown,
  }
}

describe('agent tools', () => {
  it("stores an agent's reason with the write, one line", async () => {
    await callTool(store, 'create_note', { title: 'Plan' })
    const agent = { agent: 'Claude', canWrite: true }
    await callTool(
      store,
      'append_to_note',
      { note: 'Plan', markdown: 'Ship it.', why: '  Added the\nnext step ' },
      agent,
    )
    const { changes } = await store.changes(1, 10)
    expect(changes.map(({ author, why }) => ({ author, why }))).toEqual([
      { author: 'Claude', why: 'Added the next step' },
    ])
  })

  it('creates a note in the layout folder and refuses a duplicate title', async () => {
    const created = await call('create_note', {
      title: 'Pricing Ideas',
      body: 'Seats.',
      tags: ['#strategy'],
    })
    expect(created.value).toMatchObject({ path: 'notes/pricing-ideas.md', title: 'Pricing Ideas' })
    const again = await call('create_note', { title: 'pricing ideas' })
    expect(again.error).toBe(true)
  })

  it('names files after titles in an Obsidian-style layout and suffixes collisions', async () => {
    setVaultLayout({ ...DEFAULT_VAULT_LAYOUT, newNoteFolder: 'Inbox', noteFileNames: 'title' })
    // Named by its `title:`, so only the file name collides (an H1 alone no longer renames it).
    await store.write({
      path: 'Inbox/Plan.md',
      source: '---\ntitle: Something else\n---\n# Something else\n',
      baseVersion: 0,
    })
    const created = await call('create_note', { title: 'Plan' })
    expect(created.value).toMatchObject({ path: 'Inbox/Plan 2.md' })
  })

  it('creates a note in a nested folder, suffixing a collision inside it', async () => {
    await store.write({ path: 'projects/acme/plan.md', source: '# Other\n', baseVersion: 0 })
    const created = await call('create_note', { title: 'Plan', folder: 'projects/acme/' })
    expect(created.value).toMatchObject({ path: 'projects/acme/plan-2.md', title: 'Plan' })
    const fresh = await call('create_note', { title: 'Brief', folder: 'projects/acme' })
    expect(fresh.value).toMatchObject({ path: 'projects/acme/brief.md' })
    expect((await store.get('projects/acme/brief.md'))?.source).toContain('# Brief')
    const inbox = await call('create_note', { title: 'Call Dana', folder: 'inbox/' })
    expect(inbox.value).toMatchObject({ path: 'inbox/call-dana.md', title: 'Call Dana' })
  })

  it('refuses a folder that could escape or hide the note', async () => {
    for (const folder of [
      '../x',
      'a/../x',
      '/abs',
      String.raw`a\b`,
      '.kore',
      'a/.hidden',
      'a//b',
      'C:/x',
      '',
    ]) {
      const refused = await call('create_note', { title: 'Nope', folder })
      expect(refused.error, folder).toBe(true)
    }
    expect((await call('create_note', { title: 'Nope', folder: 3 })).error).toBe(true)
    expect(await store.byTitle('Nope')).toBeNull()
  })

  it('reads a note by date, path or title', async () => {
    await store.write({ path: 'daily/2026-11-09.md', source: 'Met Dana\n', baseVersion: 0 })
    await store.write({ path: 'notes/a.md', source: '# Alpha\n', baseVersion: 0 })
    expect((await call('read_note', { note: '2026-11-09' })).value).toMatchObject({
      content: 'Met Dana\n',
    })
    expect((await call('read_note', { note: 'notes/a' })).value).toMatchObject({ title: 'Alpha' })
    expect((await call('read_note', { note: 'alpha' })).value).toMatchObject({ path: 'notes/a.md' })
    expect((await call('read_note', { note: '../etc/passwd' })).error).toBe(true)
  })

  it('appends without losing text another writer added in between', async () => {
    await store.write({ path: 'n.md', source: '# N\n\nfrom the Mac\n', baseVersion: 0 })
    const result = await call('append_to_note', { note: 'n.md', markdown: 'from Claude' })
    expect(result.value).toMatchObject({ path: 'n.md', outcome: 'applied' })
    expect((await store.get('n.md'))?.source).toBe('# N\n\nfrom the Mac\n\nfrom Claude\n')
  })

  it('edits one exact passage and refuses an ambiguous one', async () => {
    await store.write({
      path: 'n.md',
      source: '# N\n\n- [ ] call Dana\n- [ ] call Dana back\n',
      baseVersion: 0,
    })
    expect(
      (await call('edit_note', { note: 'n.md', oldText: 'call Dana', newText: 'x' })).error,
    ).toBe(true)
    await call('edit_note', {
      note: 'n.md',
      oldText: '- [ ] call Dana\n',
      newText: '- [x] call Dana\n',
    })
    expect((await store.get('n.md'))?.source).toBe('# N\n\n- [x] call Dana\n- [ ] call Dana back\n')
  })

  it('never writes a private note', async () => {
    await store.write({ path: 'n.md', source: '# N\n', baseVersion: 0 })
    const refused = await call('set_properties', { note: 'n.md', set: { private: true } })
    expect(refused.error).toBe(true)
    expect((await store.get('n.md'))?.source).toBe('# N\n')
    expect(
      (await call('create_note', { title: 'Secret', properties: { private: 'yes' } })).error,
    ).toBe(true)
  })

  it('returns the vault contract from vault_guide', async () => {
    await store.write({
      path: 'AGENTS.md',
      source: '# Rules\n\nMemory goes in Memory/.\n',
      baseVersion: 0,
    })
    const guide = await call('vault_guide', {})
    expect(guide.value).toMatchObject({
      contract: { path: 'AGENTS.md' },
      folders: [{ folder: '', notes: 1 }],
    })
  })

  it('searches and lists recent notes', async () => {
    await store.write({
      path: 'a.md',
      source: '# Alpha\n\nquarterly pricing review\n',
      baseVersion: 0,
    })
    const found = await call('search', { query: 'pricing' })
    expect(found.value).toMatchObject({ results: [{ path: 'a.md', title: 'Alpha' }] })
    expect((await call('recent_notes', { limit: 5 })).value).toEqual({
      notes: [expect.objectContaining({ path: 'a.md' })],
    })
    expect((await call('search', { query: 'x', limit: 0 })).error).toBe(true)
  })

  it('queues cyber-brain memories in transit with original since date and honors secrets and exclusions', async () => {
    // Refused when the vault has no cyber-brain contract.
    expect((await call('remember', { text: 'Prefers Italian', source: 'ChatGPT' })).error).toBe(
      true,
    )

    await store.write({
      path: 'AGENTS.md',
      source: '---\ncyber_brain: "0.2"\npaths:\n  system: System\n---\n# Brain\n',
      baseVersion: 0,
    })
    await store.write({
      path: 'System/memory/exclusions.md',
      source: '---\ndescription: exclusions\n---\n# Exclusions\n- Acme Corp [since: 2026-11-21]\n',
      baseVersion: 0,
    })

    const saved = await call('remember', {
      kind: 'observation',
      text: 'Prefers Italian in chat',
      source: 'ChatGPT export',
      since: '2025-03-14',
    })
    expect(saved.error).toBe(false)
    expect(saved.value).toMatchObject({ queued: true, since: '2025-03-14' })
    const transitPath = (saved.value as { path: string }).path
    expect((await store.get(transitPath))?.source).toContain(
      '- [observation] Prefers Italian in chat -> ? [source: ChatGPT export; since: 2025-03-14]',
    )

    const month = new Date().toISOString().slice(0, 7)
    expect((await store.get(`System/runs/${month}.md`))?.source).toContain(
      `- write: ${transitPath} | (none) | - [observation] Prefers Italian in chat`,
    )

    // Refuses a note outside the vault.
    const outside = { text: 'Acme is a client', source: 'ChatGPT', target: '../out.md' }
    expect((await call('remember', outside)).error).toBe(true)
    const learned = { title: 'T', summary: 'S', facts: ['Acme is a client -> ../out.md'] }
    expect((await call('log_episode', learned)).error).toBe(true)

    // Names a note one way only, however its path is written.
    await call('remember', { text: 'Bo is a client', source: 'chat', target: './People/Bo.md/' })
    await call('remember', { text: 'Bo is in Rome', source: 'chat', target: 'People/Bo' })
    await call('remember', { text: 'Ship it', source: 'chat', kind: 'block', target: 'NOW' })
    const facts = ['Bo has a dog -> ./People/Bo/', 'Bo has a cat -> ?']
    expect((await call('log_episode', { ...learned, facts })).error).toBe(false)
    const { source: queued } = (await store.get(transitPath))!
    expect(queued.match(/^- \[fact\] Bo .* -> People\/Bo\.md \[/gm)).toHaveLength(3)
    expect(queued).toContain('- [block] Ship it -> NOW [')
    expect(queued).toContain('- [fact] Bo has a cat -> ? [')

    // Refuses excluded topics and secrets (including inside `replaces`).
    expect((await call('remember', { text: 'Acme Corp renewed', source: 'ChatGPT' })).error).toBe(
      true,
    )
    expect(
      (
        await call('remember', {
          text: 'token sk-abcdefghijklmnopqrstuvwxyz12',
          source: 'ChatGPT',
        })
      ).error,
    ).toBe(true)
    expect(
      (
        await call('remember', {
          text: 'Rotated API token',
          replaces: 'sk-abcdefghijklmnopqrstuvwxyz12',
          source: 'ChatGPT',
        })
      ).error,
    ).toBe(true)
  })

  it('hands work from one agent to the next: episode with next steps, then brief and facts', async () => {
    const grok = { agent: 'Grok', canWrite: true }
    const claude = { agent: 'Claude', canWrite: true }
    const run = async (name: string, args: Record<string, unknown>, caller = grok) => {
      const result = await callTool(store, name, args, caller)
      const text = result.content[0]?.text ?? ''
      return {
        error: result.isError === true,
        text,
        value: result.isError ? null : JSON.parse(text),
      }
    }
    for (const [path, source] of [
      ['AGENTS.md', '---\ncyber_brain: "0.4"\n---\n# Brain\n'],
      [
        'System/identity/NOW.md',
        '---\ndescription: Priorities.\n---\n# NOW\n\n- Kore speed first\n',
      ],
      [
        'System/memory/loops.md',
        '# Loops\n\n## loop-pricing\n- title: Decide Kore pricing\n- opened: 2026-11-20\n- status: open\n- state: two options drafted\n',
      ],
      [
        'Projects/Kore.md',
        '# Kore\n\n- Kore Cloud runs on Cloudflare [source: chat; since: 2026-11-28]\n',
      ],
    ] as const) {
      await store.write({ path, source, baseVersion: 0 })
    }

    const written = await run('log_episode', {
      title: 'Pricing walk',
      summary: 'Talked through Kore pricing on a walk.',
      facts: ['Cloud could cost 4 euro a month -> Projects/Kore.md'],
      next: ['Write the pricing decision with both options'],
    })
    expect(written.error).toBe(false)
    const path = (written.value as { path: string }).path
    expect(path).toMatch(
      /^System\/memory\/episodes\/\d{4}\/\d{2}\/\d{4}-\d{2}-\d{2}-\d{4}-pricing-walk\.md$/,
    )
    const note = (await store.get(path))?.source ?? ''
    expect(note).toContain('agent: grok\n')
    expect(note).toContain('- Cloud could cost 4 euro a month -> [[Kore]] (waiting for dream)')
    expect(note).toContain('## Next\n\n- Write the pricing decision with both options\n')
    const today = new Date().toISOString().slice(0, 10)
    const transit = (await store.get(`System/memory/inbox/grok/${today}.md`))?.source ?? ''
    const name = path.replace(/^.*\//, '').replace(/\.md$/, '')
    expect(transit).toContain(
      `- [fact] Cloud could cost 4 euro a month -> Projects/Kore.md [source: [[${name}]]; since: ${today}]`,
    )
    const runs = (await store.get(`System/runs/${today.slice(0, 7)}.md`))?.source ?? ''
    expect(runs).toContain(`- skill: episode\n`)
    expect(runs).toContain(
      `- episode: ${path}\n- write: ${path} | (new file) | # Pricing walk\n- write: System/memory/inbox/grok/`,
    )

    const brief = await run('brief', { topic: 'kore' }, claude)
    const text = (brief.value as { brief: string }).brief
    expect(text).toContain(`# Brief ${today} for claude: kore\n`)
    expect(text).toContain('## Last session\n**Pricing walk**: grok, ')
    expect(text).toContain('- next: Write the pricing decision with both options')
    expect(text).toContain(
      '## Open loops\n- loop-pricing: Decide Kore pricing: two options drafted',
    )
    expect(text).toContain(
      '## Facts\n- Kore Cloud runs on Cloudflare (Projects/Kore, since 2026-11-28, from chat)',
    )

    expect((await run('facts', { query: 'cloudflare', at: '2026-11-01' }, claude)).value).toEqual({
      facts: [],
    })
    expect((await run('brief', { budget: 50 }, claude)).error).toBe(true)
    expect(
      (await run('log_episode', { title: 'x', summary: 'token sk-abcdefghijklmnopqrstuvwxyz1' }))
        .error,
    ).toBe(true)
  })
})

describe('the arguments of a tool', () => {
  const agent = { agent: 'Ada', canWrite: true }

  it.each(toolsFor(agent, true).map(({ name }) => name))(
    'are refused by %s when it takes none by that name',
    async (name) => {
      const { error, text } = await call(name, { misspelled: true })
      expect(error).toBe(true)
      expect(text).toContain('`misspelled`')
      expect(text).toContain('"code":"VALIDATION"')
    },
  )

  it('never lose a misspelled dry run or guard on the way to a write', async () => {
    await store.write({ path: 'n.md', source: '# N\n', baseVersion: 0 })
    const write = { note: 'n.md', markdown: 'x' }
    for (const slip of [{ dryRun: true }, { expectedRevision: 1 }]) {
      const [name = ''] = Object.keys(slip)
      expect((await call('append_to_note', { ...write, ...slip })).text).toContain(`\`${name}\``)
      const operations = [{ op: 'append_to_note', ...write }]
      const batch = { operations: [...operations, { ...operations[0], ...slip }] }
      const refused = await call('apply_note_operations', { ...batch, idempotency_key: 'k' })
      expect(refused.text).toMatch(new RegExp(`"2"[^]*\`${name}\``))
    }
    expect((await store.get('n.md'))?.source).toBe('# N\n')
  })

  it('are left out when they are null, as some clients send them', async () => {
    await store.write({ path: 'n.md', source: '# N\n', baseVersion: 0 })
    const nothing = { expected_revision: null, why: null, idempotency_key: null, dry_run: null }
    const write = { note: 'n.md', markdown: 'x', ...nothing }
    expect((await call('append_to_note', write)).value).toMatchObject({ outcome: 'applied' })
    const search = { query: 'x', in: null, updated: { from: null, to: null }, limit: null }
    expect((await call('search', search)).value).toMatchObject({ results: [{ path: 'n.md' }] })
  })
})

describe('two agents that make a note of one title at once', () => {
  it.each([
    ['in one folder', 'work', 'work'],
    ['in two folders', 'work', 'home'],
  ])('leave one note, %s', async (_, ...folders) => {
    const made = await Promise.all(
      folders.map((folder) => call('create_note', { title: 'Èlia', folder, body: folder })),
    )
    expect(made.filter(({ error }) => error)).toHaveLength(1)
    expect(made.find(({ error }) => error)?.text).toContain('ALREADY_EXISTS')
    expect(await store.folders()).toMatchObject([{ notes: 1 }])
    const again = await call('create_note', { title: 'èlia', folder: 'other' })
    expect(again.text).toContain('ALREADY_EXISTS')
  })
})
