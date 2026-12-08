import { afterEach, describe, expect, it } from 'vitest'
import { DEFAULT_VAULT_LAYOUT, setVaultLayout } from '../graph/vault-layout'
import { gistBodyHash, parseNote } from '../markdown'
import { buildIndexedNote, CLAIM_TIER, indexedNoteSchema, PROJECTION_VERSION } from './indexed-note'

describe('buildIndexedNote', () => {
  it('pins the projection version so a bump is always deliberate', () => {
    // Changing this number makes every existing install wipe and rebuild its
    // index on next open. That is the intended cost of a projection change,
    // but it must never happen by accident: bump it here together with the
    // migration that requires it, and with the changelog entry in
    // `indexed-note.ts` saying what the new rows carry.
    expect(PROJECTION_VERSION).toBe(42)
  })

  it('indexes a cyber-brain sensitivity: private note as private', () => {
    for (const [frontmatter, expected] of [
      ['sensitivity: private', true],
      ['sensitivity: personal', false],
      ['sensitivity: shareable', false],
    ] as const) {
      const source = `---\n${frontmatter}\n---\n# Alice\n`
      const indexed = buildIndexedNote(parseNote({ path: 'CRM/People/Alice.md', source }), {
        fileHash: 'h',
        mtime: 1,
        source,
      })
      expect(indexed.isPrivate).toBe(expected)
    }
  })

  it('flattens a parsed note into the index payload', () => {
    const source =
      '---\nid: 01H\naliases: [PJX, "Proj X"]\nprivate: true\npinned: true\n---\n' +
      '# Project X\n\nLinks [[Charlotte]] and [[Note|alias]] and #status. ' +
      'See [site](https://x.com) and ![p](assets/p.png).'
    const indexed = buildIndexedNote(parseNote({ path: 'notes/project-x.md', source }), {
      fileHash: 'abc',
      mtime: 123,
      source,
    })

    expect(indexed.path).toBe('notes/project-x.md')
    expect(indexed.id).toBe('01H')
    expect(indexed.title).toBe('Project X')
    expect(indexed.titleKey).toBe('project x')
    expect(indexed.isPrivate).toBe(true)
    expect(indexed.isPinned).toBe(true)
    expect(indexed.pinnedOrder).toBeNull() // bare `pinned: true` carries no order
    expect(indexed.fileHash).toBe('abc')
    expect(indexed.mtime).toBe(123)
    expect(indexed.aliases).toEqual([
      { alias: 'PJX', aliasKey: 'pjx' },
      { alias: 'Proj X', aliasKey: 'proj x' },
    ])
    expect(indexed.tags).toEqual([{ tag: 'status', tagKey: 'status', member: false }])

    const wiki = indexed.links.filter((link) => link.kind === 'wiki')
    expect(
      wiki.map((link) => ({
        targetRaw: link.targetRaw,
        targetKey: link.targetKey,
        alias: link.alias,
      })),
    ).toEqual([
      { targetRaw: 'Charlotte', targetKey: 'charlotte', alias: null },
      { targetRaw: 'Note', targetKey: 'note', alias: 'alias' },
    ])
    expect(
      indexed.links.some((link) => link.kind === 'md' && link.targetRaw === 'https://x.com'),
    ).toBe(true)
    expect(indexed.assets).toEqual(['notes/assets/p.png', 'assets/p.png'])
  })

  it('projects non-reserved frontmatter keys as properties (TDR 0005)', () => {
    const source =
      '---\nid: 01H\nprivate: true\nauthor: Le Guin\nrating: 4.5\nread: true\ntopics: [ai, product]\nweird: {a: 1}\n---\n# Book'
    const indexed = buildIndexedNote(parseNote({ path: 'notes/book-note.md', source }), {
      fileHash: 'h',
      mtime: 0,
      source,
    })
    expect(indexed.properties).toEqual([
      { key: 'author', value: 'Le Guin', valueType: 'string', valueNumber: null },
      { key: 'rating', value: '4.5', valueType: 'number', valueNumber: 4.5 },
      { key: 'read', value: 'true', valueType: 'boolean', valueNumber: null },
      { key: 'topics', value: '["ai","product"]', valueType: 'list', valueNumber: null },
    ])
    expect(indexed.tagType).toBeNull()
    expect(indexed.kind).toBe('note')
  })

  it('projects frontmatter relation links into links, searchable via propertiesText', () => {
    const source = '---\nauthor: "[[James Clear]]"\nstatus: reading\n---\n# Habits'
    const indexed = buildIndexedNote(parseNote({ path: 'notes/habits.md', source }), {
      fileHash: 'h',
      mtime: 0,
      source,
    })
    const wiki = indexed.links.filter((link) => link.kind === 'wiki')
    expect(wiki).toHaveLength(1)
    expect(wiki[0]).toMatchObject({
      targetRaw: 'James Clear',
      targetKey: 'james clear',
      relation: 'author',
    })
    // Real spans: the retitle splice reaches the YAML value.
    expect(source.slice(wiki[0]!.posFrom, wiki[0]!.posTo)).toBe('[[James Clear]]')
    expect(indexed.propertiesText).toBe('author [[James Clear]]\nstatus reading')
  })

  it('indexes a marked tags/ note as a tag definition with its schema', () => {
    const source =
      '---\nkore: tag\nproperties:\n  - {name: Author, key: author, type: text}\n---\nBooks.'
    const indexed = buildIndexedNote(parseNote({ path: 'tags/Book.md', source }), {
      fileHash: 'h',
      mtime: 0,
      source,
    })
    expect(indexed.kind).toBe('tag')
    expect(indexed.tagType).toEqual({
      tagKey: 'book',
      schemaJson: '[{"name":"Author","key":"author","type":"text"}]',
    })
    // The definition's own schema keys are reserved, never property rows.
    expect(indexed.properties).toEqual([])
  })

  it('keeps an unmarked tags/ note an ordinary note', () => {
    const source = '# Just a note that lives in tags/'
    const indexed = buildIndexedNote(parseNote({ path: 'tags/book.md', source }), {
      fileHash: 'h',
      mtime: 0,
      source,
    })
    expect(indexed.kind).toBe('note')
    expect(indexed.tagType).toBeNull()
  })

  it('derives v1 subject aliases from a `//` title, after frontmatter aliases', () => {
    const source = '---\naliases: [Mummy]\n---\n# Charlotte MacCaw // Mum\n\nHi.'
    const indexed = buildIndexedNote(parseNote({ path: 'notes/charlotte.md', source }), {
      fileHash: 'h',
      mtime: 0,
      source,
    })
    expect(indexed.title).toBe('Charlotte MacCaw // Mum')
    expect(indexed.titleKey).toBe('charlotte maccaw // mum')
    expect(indexed.aliases).toEqual([
      { alias: 'Mummy', aliasKey: 'mummy' },
      { alias: 'Charlotte MacCaw', aliasKey: 'charlotte maccaw' },
      { alias: 'Mum', aliasKey: 'mum' },
    ])
  })

  it('skips derived subject aliases a frontmatter alias already claims', () => {
    const source = '---\naliases: [MUM]\n---\n# Charlotte MacCaw // Mum\n\nHi.'
    const indexed = buildIndexedNote(parseNote({ path: 'notes/charlotte.md', source }), {
      fileHash: 'h',
      mtime: 0,
      source,
    })
    expect(indexed.aliases).toEqual([
      { alias: 'MUM', aliasKey: 'mum' },
      { alias: 'Charlotte MacCaw', aliasKey: 'charlotte maccaw' },
    ])
  })

  it('projects Email field bullets with folded keys, ignoring prose mentions', () => {
    const source =
      '# Ada Lovelace\n\n- Type: #person\n- Email: Ada@Example.com\n\nIntro via bob@corp.example.'
    const indexed = buildIndexedNote(parseNote({ path: 'notes/ada.md', source }), {
      fileHash: 'h',
      mtime: 0,
      source,
    })
    expect(indexed.emails).toEqual([{ email: 'Ada@Example.com', emailKey: 'ada@example.com' }])
  })

  it('reads email fields from the body with frontmatter split off', () => {
    const source = '---\nid: 01H\n---\n# Ada\n\n- Email: ada@example.com'
    const indexed = buildIndexedNote(parseNote({ path: 'notes/ada.md', source }), {
      fileHash: 'h',
      mtime: 0,
      source,
    })
    expect(indexed.emails).toEqual([{ email: 'ada@example.com', emailKey: 'ada@example.com' }])
  })

  it('projects legacy nested email fields', () => {
    const source = [
      '# Ada',
      '',
      '- Type: #person',
      '- Emails',
      '  - <Ada@Example.com>',
      '  - [work@example.com](mailto:work@example.com)',
    ].join('\n')
    const indexed = buildIndexedNote(parseNote({ path: 'notes/ada.md', source }), {
      fileHash: 'h',
      mtime: 0,
      source,
    })
    expect(indexed.emails).toEqual([
      { email: 'Ada@Example.com', emailKey: 'ada@example.com' },
      { email: 'work@example.com', emailKey: 'work@example.com' },
    ])
  })

  it('derives the list preview and folded tag keys at index time', () => {
    const source = '# Plans\n\nFirst body line. #CAFÉ'
    const indexed = buildIndexedNote(parseNote({ path: 'notes/p.md', source }), {
      fileHash: 'h',
      mtime: 0,
      source,
    })
    expect(indexed.preview).toBe('First body line. #CAFÉ')
    // Folding is Unicode-aware — exactly what SQLite's ASCII-only lower() misses.
    expect(indexed.tags).toEqual([{ tag: 'CAFÉ', tagKey: 'café', member: false }])
  })

  it('previews an aliased link as its alias and drops a linked title', () => {
    const source = [
      '# [[Resources/Frameworks/HEART Framework|HEART Framework]]',
      '',
      'Measures UX, see [[Product Analytics|analytics]] and [[North Star]].',
    ].join('\n')
    const indexed = buildIndexedNote(parseNote({ path: 'Knowledge/HEART.md', source }), {
      fileHash: 'h',
      mtime: 0,
      source,
    })
    expect(indexed.preview).toBe('Measures UX, see analytics and North Star.')
    // Search keeps both halves of an aliased link.
    expect(indexed.text).toContain('Product Analytics analytics')
  })

  it('previews the prose under an Obsidian query block, not the query', () => {
    const source = [
      '---',
      'created: 2026-01-01',
      '---',
      '# Roadmap',
      '',
      '```dataview',
      'TABLE status FROM "Active"',
      '```',
      '',
      'Where the quarter is going.',
    ].join('\n')
    const indexed = buildIndexedNote(parseNote({ path: 'Active/Roadmap.md', source }), {
      fileHash: 'h',
      mtime: 0,
      source,
    })
    expect(indexed.preview).toBe('Where the quarter is going.')
    expect(indexed.text).toContain('TABLE status')
  })

  it('folds asset description text from meta, defaulting to empty', () => {
    const source = '# Has image\n\n![p](assets/p.png)'
    const withText = buildIndexedNote(parseNote({ path: 'notes/n.md', source }), {
      fileHash: 'h',
      mtime: 0,
      source,
      assetText: 'A flow diagram of the pipeline.',
    })
    expect(withText.assetText).toBe('A flow diagram of the pipeline.')
    // Asset text enriches the FTS body only — never the All-Notes preview.
    expect(withText.preview).not.toContain('flow diagram')

    const withoutText = buildIndexedNote(parseNote({ path: 'notes/n.md', source }), {
      fileHash: 'h',
      mtime: 0,
      source,
    })
    expect(withoutText.assetText).toBe('')
  })

  it('puts a vault-file cover first among the assets, and leaves a remote one out', () => {
    const source = '---\ncover: "[[assets/hero.png]]"\n---\n# Trip\n\n![p](assets/p.png)'
    const indexed = buildIndexedNote(parseNote({ path: 'notes/n.md', source }), {
      fileHash: 'h',
      mtime: 0,
      source,
    })
    expect(indexed.assets).toEqual(['assets/hero.png', 'notes/assets/p.png', 'assets/p.png'])

    const remote = '---\ncover: https://example.com/c.png\n---\n# Trip'
    const remoteIndexed = buildIndexedNote(parseNote({ path: 'notes/n.md', source: remote }), {
      fileHash: 'h',
      mtime: 0,
      source: remote,
    })
    expect(remoteIndexed.assets).toEqual([])
  })

  it('marks daily notes with their date and carries no id', () => {
    const indexed = buildIndexedNote(parseNote({ path: 'daily/2026-06-09.md', source: 'today' }), {
      fileHash: 'h',
      mtime: 0,
      source: 'today',
    })
    expect(indexed.dailyDate).toBe('2026-06-09')
    expect(indexed.title).toBe('2026-06-09')
    expect(indexed.id).toBeNull()
    expect(indexed.isPrivate).toBe(false)
    expect(indexed.isPinned).toBe(false)
  })

  it('derives the note kind from the path', () => {
    const kindOf = (path: string): string =>
      buildIndexedNote(parseNote({ path, source: 'body' }), {
        fileHash: 'h',
        mtime: 0,
        source: 'body',
      }).kind
    expect(kindOf('daily/2026-06-09.md')).toBe('daily')
    expect(kindOf('notes/n.md')).toBe('note')
    expect(kindOf('templates/journal.md')).toBe('template')
  })

  it('projects an explicit pin order', () => {
    const source = '---\npinned: 2\n---\n# N'
    const indexed = buildIndexedNote(parseNote({ path: 'notes/n.md', source }), {
      fileHash: 'h',
      mtime: 0,
      source,
    })
    expect(indexed.isPinned).toBe(true)
    expect(indexed.pinnedOrder).toBe(2)
  })

  it('projects no gist state for an unpublished note', () => {
    const source = '# N\n\nbody'
    const indexed = buildIndexedNote(parseNote({ path: 'notes/n.md', source }), {
      fileHash: 'h',
      mtime: 0,
      source,
    })
    expect(indexed.gistUrl).toBeNull()
    expect(indexed.gistStale).toBe(false)
  })

  it('projects the gist url and computes staleness from the body hash', () => {
    const body = '# N\n\npublished body\n'
    const block = (hash: string): string =>
      `---\ngist:\n  id: g1\n  url: https://gist.github.com/alex/g1\n  file: N.md\n  hash: ${hash}\n---\n`

    const fresh = block(gistBodyHash(body)) + body
    const indexedFresh = buildIndexedNote(parseNote({ path: 'notes/n.md', source: fresh }), {
      fileHash: 'h',
      mtime: 0,
      source: fresh,
    })
    expect(indexedFresh.gistUrl).toBe('https://gist.github.com/alex/g1')
    expect(indexedFresh.gistStale).toBe(false)

    const edited = block(gistBodyHash(body)) + body + 'an edit'
    const indexedEdited = buildIndexedNote(parseNote({ path: 'notes/n.md', source: edited }), {
      fileHash: 'h2',
      mtime: 1,
      source: edited,
    })
    expect(indexedEdited.gistStale).toBe(true)
  })

  it('frontmatter-only changes never flag the gist stale (the hash covers the body alone)', () => {
    const body = '# N\n\npublished body\n'
    const hash = gistBodyHash(body)
    const source = `---\npinned: true\nprivate: true\ngist:\n  id: g1\n  url: u\n  file: N.md\n  hash: ${hash}\n---\n${body}`
    const indexed = buildIndexedNote(parseNote({ path: 'notes/n.md', source }), {
      fileHash: 'h',
      mtime: 0,
      source,
    })
    expect(indexed.gistStale).toBe(false)
  })

  it('maps every bullet-list checkbox into task rows, but not ordered ones', () => {
    const source =
      '# Todo\n\n+ [ ] buy milk\n- [ ] checklist\n* [x] starred\n1. [ ] ordered\n+ [x] call mum\n'
    const indexed = buildIndexedNote(parseNote({ path: 'notes/n.md', source }), {
      fileHash: 'h',
      mtime: 0,
      source,
    })
    expect(indexed.tasks.map(({ text, checked }) => ({ text, checked }))).toEqual([
      { text: 'buy milk', checked: false },
      { text: 'checklist', checked: false },
      { text: 'starred', checked: true },
      { text: 'call mum', checked: true },
    ])
  })

  it('maps an explicit task due date from a [[YYYY-MM-DD]] link', () => {
    const source = '# Todo\n\n+ [ ] pay bill [[2026-06-20]]\n'
    const indexed = buildIndexedNote(parseNote({ path: 'notes/n.md', source }), {
      fileHash: 'h',
      mtime: 0,
      source,
    })
    expect(indexed.tasks[0]?.dueDate).toBe('2026-06-20')
    expect(indexed.tasks[0]?.dueTime).toBeNull()
  })

  it('maps @HH:MM after the due-date link onto the task row', () => {
    const source = '# Todo\n\n+ [ ] pay bill [[2026-06-20]] @09:15\n'
    const indexed = buildIndexedNote(parseNote({ path: 'notes/n.md', source }), {
      fileHash: 'h',
      mtime: 0,
      source,
    })
    expect(indexed.tasks[0]?.dueDate).toBe('2026-06-20')
    expect(indexed.tasks[0]?.dueTime).toBe('09:15')
  })

  it('flags notes carrying sync conflict markers', () => {
    const source = '# Shared\n\n<<<<<<< this device\nmine\n=======\ntheirs\n>>>>>>> other device\n'
    const indexed = buildIndexedNote(parseNote({ path: 'notes/shared.md', source }), {
      fileHash: 'h',
      mtime: 0,
      source,
    })
    expect(indexed.hasConflict).toBe(true)
  })

  it('does not flag a note quoting a conflict inside a code block', () => {
    const source =
      '# How to resolve\n\n```\n<<<<<<< HEAD\nours\n=======\ntheirs\n>>>>>>> branch\n```\n'
    const indexed = buildIndexedNote(parseNote({ path: 'notes/howto.md', source }), {
      fileHash: 'h',
      mtime: 0,
      source,
    })
    expect(indexed.hasConflict).toBe(false)
  })

  it('produces a payload that satisfies the cross-language contract schema', () => {
    // Guards the TS half of the TS↔Rust `IndexedNote` contract: if a field is
    // dropped or mistyped here, the schema parse fails before it can desync from
    // the serde struct in db.rs.
    const source = '---\naliases: [Alt]\n---\n# Title\n\n[[Link]] #tag [x](http://x)'
    const indexed = buildIndexedNote(parseNote({ path: 'notes/n.md', source }), {
      fileHash: 'h',
      mtime: 1,
      source,
    })
    expect(() => indexedNoteSchema.parse(indexed)).not.toThrow()
  })
})

describe('projectNoteAliases — derived linkable rich-title aliases', () => {
  function aliasesOf(source: string, path = 'notes/rich.md') {
    return buildIndexedNote(parseNote({ path, source }), {
      fileHash: 'h',
      mtime: 0,
      source,
    }).aliases
  }

  it('derives a linkable alias from a rich title, keeping the raw title', () => {
    const source = '# Meeting with [[Ada Lovelace|Ada]]\n\nHi.'
    const indexed = buildIndexedNote(parseNote({ path: 'notes/rich.md', source }), {
      fileHash: 'h',
      mtime: 0,
      source,
    })
    expect(indexed.title).toBe('Meeting with [[Ada Lovelace|Ada]]')
    expect(indexed.aliases).toEqual([{ alias: 'Meeting with Ada', aliasKey: 'meeting with ada' }])
  })

  it('does not duplicate a frontmatter alias that owns the same key', () => {
    expect(
      aliasesOf('---\naliases: ["Meeting with Ada"]\n---\n# Meeting with [[Ada Lovelace|Ada]]\n'),
    ).toEqual([{ alias: 'Meeting with Ada', aliasKey: 'meeting with ada' }])
  })

  it('derives from a rich frontmatter alias too', () => {
    expect(
      aliasesOf('---\naliases: ["Meeting with [[Ada Lovelace|Ada]]"]\n---\n# Plain Title\n'),
    ).toEqual([
      {
        alias: 'Meeting with [[Ada Lovelace|Ada]]',
        aliasKey: 'meeting with [[ada lovelace|ada]]',
      },
      { alias: 'Meeting with Ada', aliasKey: 'meeting with ada' },
    ])
  })

  it('projects nothing for a degenerate rich title', () => {
    expect(aliasesOf('# [[ [ ]]\n')).toEqual([])
  })

  it('skips a derived form the wiki-link syntax cannot address', () => {
    expect(aliasesOf('# C:\\notes [[Ada Lovelace|Ada]]\n')).toEqual([])
  })
})

describe('projectNoteClaims (via buildIndexedNote)', () => {
  const meta = { fileHash: 'h', mtime: 1, source: '' }

  it('claims the filename stem only when the authored title differs', () => {
    const titled = buildIndexedNote(
      parseNote({ path: 'Projects/Plan.md', source: '# Weekly Planning' }),
      { ...meta, source: '# Weekly Planning' },
    )
    expect(titled.claims).toEqual([
      { key: 'weekly planning', tier: CLAIM_TIER.title },
      { key: 'plan', tier: CLAIM_TIER.basename },
    ])

    // An untitled note already carries its filename as its title.
    const untitled = buildIndexedNote(
      parseNote({ path: 'Projects/Plan.md', source: 'no heading here' }),
      { ...meta, source: 'no heading here' },
    )
    expect(untitled.claims).toEqual([{ key: 'plan', tier: CLAIM_TIER.title }])
  })

  it('claims a calendar-valid daily date but not an impossible one', () => {
    expect(
      buildIndexedNote(parseNote({ path: 'daily/2026-07-26.md', source: '' }), meta).claims,
    ).toContainEqual({ key: '2026-07-26', tier: CLAIM_TIER.dailyDate })
    expect(
      buildIndexedNote(parseNote({ path: 'daily/2026-02-31.md', source: '' }), meta).claims,
    ).not.toContainEqual({ key: '2026-02-31', tier: CLAIM_TIER.dailyDate })
  })

  it('claims aliases between the title and the stem', () => {
    const source = '---\naliases: [Roadmap]\n---\n# Weekly Planning'
    const indexed = buildIndexedNote(parseNote({ path: 'Projects/Plan.md', source }), {
      ...meta,
      source,
    })
    expect(indexed.claims).toEqual([
      { key: 'weekly planning', tier: CLAIM_TIER.title },
      { key: 'roadmap', tier: CLAIM_TIER.alias },
      { key: 'plan', tier: CLAIM_TIER.basename },
    ])
  })

  describe('in a vault that names files after titles', () => {
    afterEach(() => setVaultLayout(DEFAULT_VAULT_LAYOUT))
    const claimsOf = (path: string, source: string) =>
      buildIndexedNote(parseNote({ path, source }), { ...meta, source }).claims

    it('demotes an H1 that differs from the filename to the alias tier', () => {
      setVaultLayout({ ...DEFAULT_VAULT_LAYOUT, noteFileNames: 'title' })
      // A CV whose header is the owner's name must not claim the person note's name.
      expect(claimsOf('Jobs/CV Cohere.md', '# Mario Miletta\n\nHead of Product')).toEqual([
        { key: 'mario miletta', tier: CLAIM_TIER.alias },
        { key: 'cv cohere', tier: CLAIM_TIER.basename },
      ])
      expect(claimsOf('CRM/People/Mario Miletta.md', '# Mario Miletta')).toEqual([
        { key: 'mario miletta', tier: CLAIM_TIER.title },
      ])
    })

    it('titles a note by its filename when its H1 says something else', () => {
      setVaultLayout({ ...DEFAULT_VAULT_LAYOUT, noteFileNames: 'title' })
      const titleOf = (path: string, source: string) => parseNote({ path, source }).title
      expect(titleOf('Jobs/CV Cohere.md', '# Mario Miletta\n\nHead of Product')).toBe('CV Cohere')
      expect(titleOf('CRM/People/Mario Miletta.md', '# mario miletta')).toBe('mario miletta')
      expect(titleOf('Jobs/CV Cohere.md', '---\ntitle: Cohere CV\n---\n# Mario Miletta')).toBe(
        'Cohere CV',
      )
      expect(titleOf('daily/2026-12-07.md', '# Monday')).toBe('Monday')
      expect(titleOf('01jf3z5w6k8m9n0p1q2r3s4t5v.md', '# Fresh idea')).toBe('Fresh idea')
    })

    it('keeps an explicit frontmatter title at the title tier', () => {
      setVaultLayout({ ...DEFAULT_VAULT_LAYOUT, noteFileNames: 'title' })
      expect(claimsOf('Projects/Plan.md', '---\ntitle: Weekly Planning\n---\n# Plan')).toEqual([
        { key: 'weekly planning', tier: CLAIM_TIER.title },
        { key: 'plan', tier: CLAIM_TIER.basename },
      ])
    })

    it('leaves slug vaults on the H1', () => {
      expect(claimsOf('notes/meeting-notes.md', '# Meeting Notes')).toEqual([
        { key: 'meeting notes', tier: CLAIM_TIER.title },
        { key: 'meeting-notes', tier: CLAIM_TIER.basename },
      ])
    })
  })

  it('claims nothing for a template', () => {
    expect(
      buildIndexedNote(parseNote({ path: 'templates/meeting.md', source: '# Meeting' }), {
        ...meta,
        source: '# Meeting',
      }).claims,
    ).toEqual([])
  })
})

describe('path addressing (via buildIndexedNote)', () => {
  const meta = { fileHash: 'h', mtime: 1, source: '' }

  it('folds the note path into pathKey', () => {
    expect(
      buildIndexedNote(parseNote({ path: 'Projects/Plan.md', source: '' }), meta).pathKey,
    ).toBe('projects/plan.md')
  })

  it('stamps targetPathKey for path-form links and null for name-form links', () => {
    const source = 'See [[Projects/Plan]] and [[Plan]] and [rel](./Sibling.md).'
    const indexed = buildIndexedNote(parseNote({ path: 'Journal/Today.md', source }), {
      ...meta,
      source,
    })
    expect(
      indexed.links.map((link) => ({ raw: link.targetRaw, pathKey: link.targetPathKey })),
    ).toEqual([
      { raw: 'Projects/Plan', pathKey: 'projects/plan.md' },
      { raw: 'Plan', pathKey: null },
      { raw: './Sibling.md', pathKey: 'journal/sibling.md' },
    ])
  })

  it('stores the classifier name key, empty when the target has no name reading', () => {
    const source = 'See [[Projects/Plan#Next]] and [[Plan.md]] and [[/Rooted]] and [[Plan]].'
    const indexed = buildIndexedNote(parseNote({ path: 'Journal/Today.md', source }), {
      ...meta,
      source,
    })
    expect(indexed.links.map((link) => ({ raw: link.targetRaw, key: link.targetKey }))).toEqual([
      { raw: 'Projects/Plan#Next', key: 'projects/plan' },
      { raw: 'Plan.md', key: 'plan' },
      { raw: '/Rooted', key: '' },
      { raw: 'Plan', key: 'plan' },
    ])
  })
})
