import { mkdirSync, writeFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import { it } from 'vitest'
import { inferDailySetup } from '#core/graph/daily-setup'
import { foldGraphPath } from '#core/graph/paths'
import {
  setVaultLayout,
  vaultLayoutFromObsidian,
  withDailySetup,
  type VaultLayout,
} from '#core/graph/vault-layout'
import { parseSearchQuery } from '#core/indexing/filter-query'
import { searchWithFilters } from '#core/indexing/filtered-search'
import {
  applyProjection,
  applyTagTypeRow,
  connectIndex,
  openMigratedIndex,
  project,
} from '#core/indexing/flow-test-harness'
import { listNotes } from '#core/indexing/note-list'
import { resolveWikiTarget } from '#core/indexing/queries'
import { getBacklinksWithContext } from '#core/indexing/queries-backlinks'
import { listTagTreeCounts, listUsedTagCounts } from '#core/indexing/tag-tree'
import { nextOccurrenceAppends } from '#core/indexing/task-repeat'
import { wikiNoteReference } from '#core/graph/note-reference'
import { appendBlock } from '#core/markdown/append-section'
import { splitFrontmatter } from '#core/markdown/frontmatter'

interface Vault {
  name: string
  files: Record<string, string>
  queries: string[]
  targets: string[]
}

const long = Array.from({ length: 160 }, (_, i) => `Line ${i} of a long opening paragraph.`).join(
  '\n',
)

/** No `.kore.json` and no Obsidian: the daily notes' place is found from the files. */
const kore: Vault = {
  name: 'kore',
  files: {
    // Daily notes, in a folder and a format nothing names.
    'Journal/2026-01-05.md':
      '# Monday\n\n#work\n\nMet [[Ada Lovelace]] and [[Atlas]] again: [[Atlas]].\n\n- [ ] Call the bank [[2026-01-09]]\n',
    'Journal/2026-01-06.md': 'Shipped the [[projects/atlas]] page. #launch\n',
    'Journal/2026-01-07.md': '---\ntags: [work]\n---\nQuiet day, see [[2026-01-05]].\n',
    // Named like a day, outside the daily folder: an ordinary note and a member.
    'Archive/2025-11-02.md': '#work\n\nAn old day, moved.\n',
    // Titles.
    'Titles/quoted.md': '---\ntitle: "Trailing space "\n---\nBody of the quoted one.\n',
    'Titles/apostrophe.md': "---\ntitle: Qapla'\n---\n# Another heading\n\nVictory.\n",
    'Titles/late.md': `${long}\n\n# Found past four kilobytes\n\nThe rest, with a zebra in it.\n`,
    'Titles/escaped.md': '# C\\# notes \\*not bold\\*\n\nSharp.\n',
    'Titles/frontmatter-wins.md':
      '---\ntitle: The real name\n---\n# The heading\n\n[[The heading]] resolves nowhere.\n',
    'Titles/file name only.md': 'No heading here, only prose.\n\nSecond paragraph.\n',
    'Titles/subject.md':
      '# [[Ada Lovelace|Ada]] // Ada L., Countess\n\nAliases after the slashes.\n',
    'Titles/numeric.md': '---\ntitle: 2026\n---\nA year as a name.\n',
    'Titles/empty.md': '',
    // Links: by title, by alias, by file name, by path, by day, from frontmatter, in Markdown.
    'People/ada.md':
      '---\naliases: [Countess, "The Enchantress"]\ntags: [person, person/scientist]\nproject: "[[Atlas]]"\nrole: engineer\n---\n# Ada Lovelace\n\nWrote the first program.\n\n#friend\n',
    'People/Grace Hopper.md':
      '---\ntags:\n  - person\nknows:\n  - "[[Countess]]"\n  - "[[People/ada|Ada]]"\nrole: admiral\n---\nNo heading: the file names it. ![[assets/shot.png]]\n',
    'projects/atlas.md':
      '# Atlas\n\n#Project\n\nSee [[ada]], [[The Enchantress]], [[Ada Lovelace#Life|her life]], [Grace](../People/Grace%20Hopper.md) and [[Missing note]].\n\n- [ ] Draft the map\n  - [x] Buy paper\n  - [ ] Sharpen pencils @repeat(weekly)\n- plain item\n',
    // The same name twice: the bare link goes to one, the path to the other.
    'notes/Same.md': '# Same\n\nFirst of the two.\n',
    'other/Same.md': '# Same\n\nSecond of the two, [[Same]] points elsewhere.\n',
    'notes/points.md':
      '---\npinned: true\nstatus: in progress\npriority: 2\ndone: false\nlabels: [alpha, Beta two]\ndue: 2026-02-01\n---\n# Points\n\n[[Same]], [[other/Same]], [[other/Same.md]], [[SAME]], [[notes/nowhere/Same]], [[Templates/Meeting]], [[Meeting]].\n\n`[[Atlas]]` in code does not count, nor here:\n\n```\n[[Atlas]] #nottag\n- [ ] not a task\n```\n',
    'notes/crème brûlée.md': '# Crème Brûlée\n\nCaramel, vanilla. [[straße]]\n',
    'notes/strasse.md': '# Straße\n\n[[CRÈME BRÛLÉE]]\n',
    // Tags: members, mentions, nesting, case, and frontmatter YAML refuses.
    'Tagged/nested.md': '# Nested\n\n#work/deep #Work/Deep/er\n\nText.\n',
    'Tagged/mention.md': '# Mention\n\nAbout #work and #Zebra in prose.\n\nEnd.\n',
    'Tagged/closing.md': '# Closing\n\nText first.\n\n#WORK #idea\n',
    'Tagged/broken.md':
      '---\ntags: [work\ntitle: "unclosed\n---\n# Broken frontmatter\n\nStill a note.\n',
    'Tagged/private.md':
      '---\nprivate: true\ntags: [secret, work]\n---\n# Private thoughts\n\nA zebra nobody sees.\n',
    'Tagged/duplicate.md':
      '---\ntags: "#work, idea"\nkey: 1\nkey: 2\n---\n# Duplicate keys\n\nWhat YAML refuses.\n',
    'tags/project.md':
      '---\nkore: tag\nicon: "icon:rocket"\nproperties:\n  - key: status\n    name: Status\n    type: select\n    options: [open, closed]\n---\n# project\n\n#work\n',
    'tags/reading.md': '# Reading list\n\nNot a definition. #work\n',
    // Templates are in no list, no count and no backlink.
    'templates/Meeting.md':
      '---\ntags: [work]\n---\n# Meeting\n\nWith [[Ada Lovelace]]. zebra\n\n- [ ] Template task\n',
    // Tasks: code and nested fences hold none.
    'notes/tasks.md':
      '# Tasks\n\n- [ ] Plain\n* [x] Done star\n+ [ ] Round **bold** [[Atlas]]\n1. [ ] Numbered\n\nText:\n\n    - [ ] indented code\n\n- item\n\n  ```md\n  - [ ] fenced in an item\n  ```\n\n  - [ ] after the fence\n\n~~~~\n~~~\n- [ ] nested fence\n~~~\n~~~~\n\n> - [ ] quoted\n\n- [ ]\n- [ ] \n- [X] Capital\n- [-] dash\n',
    'notes/crlf.md':
      '# Windows\r\n\r\n#work\r\n\r\n- [ ] Pay rent @repeat(monthly) [[2026-01-31]]\r\n- [x] Done\r\n',
    // Search.
    'Search/zebra.md': '# Zebra crossing\n\nStripes on the road.\n',
    'Search/crossing.md':
      '# Road notes\n\nA zebra crossing is a crossing. The zebra waits: zebra zebra.\n',
    'Search/zeb.md': '# Zeb\n\nA name that starts the same.\n',
    'Search/quote.md':
      '# Quotes\n\nShe said "to be or not to be" twice; c++ and a_b, e-mail, 50%.\n',
    'Search/日本語のメモ.md': '# 日本語のメモ\n\n東京で書いた。\n',
    'Search/emoji.md': '# 🚀 Launch\n\nLift off, naïve café.\n',
    // An asset's description speaks for the note that shows it.
    'assets/shot.png.kore.md': '---\nkore: asset\n---\nA whiteboard full of hexagons.\n',
  },
  queries: [
    'z',
    'ze',
    'zeb',
    'zebra',
    'ZEBRA',
    'zebra crossing',
    'crossing zebra',
    'road',
    'ada',
    'ada love',
    'love',
    'countess',
    'hexagons',
    'engineer',
    'admiral',
    'cafe',
    'café',
    'naive',
    'creme',
    'brulee',
    'strasse',
    'straße',
    '日本',
    '語',
    '東京',
    '🚀',
    'launch',
    'c++',
    'a_b',
    'e-mail',
    '50%',
    '*',
    '"',
    '2026',
    '2026-01-05',
    'monday',
    'qapla',
    "qapla'",
    'same',
    'kilobytes',
    'the',
    'meeting',
    '"zebra crossing"',
    '"to be"',
    '"crossing zebra"',
    'zebra -road',
    'zebra -"zebra crossing"',
    '-zebra',
    'zebra #work',
    '#work',
    '#Work',
    '#work/deep',
    '#wor',
    '#zebra',
    '-#work',
    '#work -#idea',
    'tag:work',
    'tag:#person',
    'path:notes',
    'path:"Archive"',
    '-path:notes zebra',
    'file:same',
    'file:Same path:other',
    '-file:same same',
    'prop:role',
    'prop:role=engineer',
    'prop:role=ENGINEER',
    'prop:status="in progress"',
    '[status:in progress]',
    'prop:labels=alpha',
    'prop:labels="beta two"',
    'prop:project=Atlas',
    'prop:project=atlas',
    'prop:priority=2',
    'prop:done=false',
    'prop:due=2026-02-01',
    'prop:nothing',
    'prop:role ada',
    'links:Atlas',
    'links:"Ada Lovelace"',
    'links:countess',
    'links:nobody',
    'links:2026-01-05',
    'linked-from:Atlas',
    'linked-from:points',
    'links:Atlas map',
    'is:daily',
    'is:daily ada',
    'is:pinned',
    'is:pinned zebra',
    'is:daily #work',
    'vanilla caramel',
    'first program',
    'pro gram',
    'prose',
  ],
  targets: [
    'Ada Lovelace',
    'ada lovelace',
    'Ada',
    'countess',
    'The Enchantress',
    'Grace Hopper',
    'Atlas',
    'projects/atlas',
    'projects/atlas.md',
    'Same',
    'other/Same',
    'notes/Same',
    'nowhere/Same',
    '2026-01-05',
    'Monday',
    'Journal/2026-01-05',
    '2025-11-02',
    'Trailing space',
    "Qapla'",
    'Qapla',
    'Found past four kilobytes',
    'C# notes',
    'The real name',
    'The heading',
    'frontmatter-wins',
    'file name only',
    'CRÈME BRÛLÉE',
    'creme brulee',
    'straße',
    'STRASSE',
    'strasse',
    'Meeting',
    'templates/Meeting',
    'project',
    'Missing note',
    'Ada L.',
    '2026',
    'empty',
    '日本語のメモ',
  ],
}

/** An Obsidian vault: notes named after their files, its own daily format and templates folder. */
const obsidian: Vault = {
  name: 'obsidian',
  files: {
    '.obsidian/app.json': '{"attachmentFolderPath": "Files"}',
    '.obsidian/templates.json': '{"folder": "Meta/Templates"}',
    'Diary/2026/2026-02-01.md': '# Slow Sunday\n\n[[CV Adatum]]\n',
    'Diary/2026/2026-02-02.md': 'Work. #cv\n',
    'Diary/2026/2026-02-03.md': '- [ ] Send [[Mario Miletta]]\n',
    'CVs/CV Adatum.md': '# Mario Miletta\n\n#cv\n\nFor Adatum.\n',
    'CVs/CV Acme.md': '# Mario Miletta\n\n#cv\n\nFor Acme, like [[CV Adatum]].\n',
    'CVs/titled.md': '---\ntitle: Acme application\n---\n# Mario Miletta\n\n#cv/sent\n',
    'Resources/HEART Framework.md':
      '# heart framework\n\n[[Meta/Templates/Project]] [[acme application]]\n',
    'Meta/Templates/Project.md': '#cv\n\n[[CV Adatum]]\n',
    'templates/kept.md': '# Not a template here\n\n#cv\n',
  },
  queries: [
    'mario',
    'cohere',
    'cv',
    '#cv',
    'sunday',
    'is:daily',
    'links:"CV Adatum"',
    'path:templates',
    'heart',
  ],
  targets: [
    'Mario Miletta',
    'CV Adatum',
    'cv acme',
    'Acme application',
    'titled',
    '2026-02-01',
    'Slow Sunday',
    'HEART Framework',
    'Project',
    'kept',
  ],
}

/** Kore's own layout: nothing to find, nothing to write. */
const standard: Vault = {
  name: 'standard',
  files: {
    'daily/2026-03-01.md': '# 2026-03-01\n\n[[Plan]] #home\n',
    'daily/2026-03-02.md': '#home\n',
    'notes/plan.md':
      '---\nid: 01jf0zq4x8m2n3p4q5r6s7t8v9\n---\n# Plan\n\n#home\n\n[[2026-03-01]]\n',
  },
  queries: ['plan', '#home', 'is:daily'],
  targets: ['Plan', '2026-03-01', '2026-03-09'],
}

/**
 * Hundreds of notes about the same company, page and tag, each saying so in
 * its own way: the counts must hold past any page of results.
 */
const crowd: Vault = {
  name: 'crowd',
  files: {
    'Companies/Parcel Works.md':
      '---\naliases: [PW, "Parcel Works Ltd"]\ntags: [company]\n---\n# Parcel Works\n\nMoves boxes.\n',
    ...Object.fromEntries(
      Array.from({ length: 360 }, (_, i) => {
        const mention = [
          'Talked to [[Parcel Works]] about rates.',
          'Met [[pw|the parcel people]] again.',
          'See [[Companies/Parcel Works]] and [[Parcel Works Ltd]].',
          'Nobody from parcelworks came.',
          'A parcel went missing.',
        ][i % 5]!
        const tag = [
          ['tags: [concept]\n', ''],
          ['tags:\n  - Concept\n  - work\n', ''],
          ['tags: "concept/idea"\n', ''],
          ['', '\n#concept\n'],
          ['', '\nAbout #concept in prose, and more.\n'],
          ['', ''],
        ][i % 6]!
        const link = i % 7 === 0 ? 'company: "[[Parcel Works]]"\n' : ''
        const filler = i % 30 === 0 ? `${long}\n\n` : ''
        const head = tag[0] === '' && link === '' ? '' : `---\n${tag[0]}${link}---\n`
        return [
          `${['Notes', 'Work/Deep', 'Reading'][i % 3]}/Entry ${i}.md`,
          `${head}# Entry ${i}\n\n${filler}${mention}\n${tag[1]}`,
        ]
      }),
    ),
  },
  queries: [
    'parcel',
    'parc',
    'works',
    '"parcel works"',
    'parcel #concept',
    '#concept',
    '#concept/idea',
    'links:"Parcel Works"',
    'links:pw #concept',
    'prop:company',
    'path:Deep parcel',
    'concept',
  ],
  targets: ['Parcel Works', 'pw', 'parcel works ltd', 'Companies/Parcel Works'],
}

const MTIME = Date.UTC(2026, 0, 10, 12)

const isNote = (path: string): boolean =>
  path.endsWith('.md') && !path.endsWith('.kore.md') && !path.startsWith('.')

async function answers({ files, queries, targets }: Vault) {
  const paths = Object.keys(files).filter(isNote)
  let layout: VaultLayout = vaultLayoutFromObsidian({
    dailyNotes: files['.obsidian/daily-notes.json'] ?? null,
    app: files['.obsidian/app.json'] ?? null,
    templates: files['.obsidian/templates.json'] ?? null,
  } as Parameters<typeof vaultLayoutFromObsidian>[0])
  const found = layout.dailySource === 'kore' ? inferDailySetup(paths) : null
  if (found !== null) {
    layout = withDailySetup(layout, found, 'files')
  }
  setVaultLayout(layout)

  const database = openMigratedIndex()
  connectIndex(database)
  const modified: Record<string, number> = {}
  const notes = []
  for (const [index, path] of paths.entries()) {
    // Every third note shares its time with the one before.
    modified[path] = MTIME + (index - (index % 3 === 2 ? 1 : 0)) * 60_000
    const note = project(path, files[path]!, modified[path])
    applyProjection(database, note)
    applyTagTypeRow(database, note)
    const described = note.assets
      .map((asset) => files[`${asset}.kore.md`])
      .filter((text) => text !== undefined)
      .map((text) => splitFrontmatter(text).body.trim())
      .join('\n\n')
    const body = [
      note.text,
      described,
      note.properties.map((p) => `${p.key} ${p.value}`).join('\n'),
    ]
    database
      .prepare(
        'INSERT INTO search_fts(rowid, path, title, body) SELECT rowid, path, title, ? FROM notes WHERE path = ?',
      )
      .run(body.filter((part) => part !== '').join('\n'), path)
    database.prepare('UPDATE notes SET updated_at = mtime WHERE path = ?').run(path)
    notes.push({
      path,
      kind: note.kind,
      day: note.dailyDate,
      title: note.title,
      preview: note.preview,
      isPrivate: note.isPrivate,
      isPinned: note.isPinned,
      aliases: note.aliases.map((alias) => alias.alias),
      tags: note.tags.map((tag) => ({ name: tag.tag, isMember: tag.member })),
      properties: note.properties.map((p) => ({ key: p.key, value: p.value, kind: p.valueType })),
      tasks: note.tasks.map((t) => ({ offset: t.markerOffset, raw: t.raw, checked: t.checked })),
    })
  }

  const backlinks: Record<string, { path: string; mentions: number }[]> = {}
  for (const path of paths) {
    const page = await getBacklinksWithContext(path, { cursor: null, limit: 1000 })
    const sources = new Map(page.contexts.map((c) => [c.sourcePath, c.sourceMentionCount]))
    if (sources.size > 0) {
      backlinks[path] = [...sources].map(([source, mentions]) => ({ path: source, mentions }))
    }
  }
  const counted = async (rows: Promise<{ tag: string; count: number }[]>) =>
    (await rows).map(({ tag, count }) => ({ tag, count }))
  const members: Record<string, string[]> = {}
  for (const { key } of await listTagTreeCounts()) {
    members[key] = (await listNotes({ tag: key })).map((note) => note.path).sort()
  }
  const search: Record<string, string[]> = {}
  for (const query of queries) {
    const hits = await searchWithFilters(parseSearchQuery(query), { limit: 1000 })
    search[query] = hits.map((hit) => hit.path)
  }
  const resolved: Record<string, string | null> = {}
  for (const target of targets) {
    // A link to a file goes to that file, then by name (findWikiTargetMatch).
    const reference = wikiNoteReference(target)
    const file =
      reference !== null && 'path' in reference
        ? database
            .prepare("SELECT path FROM notes WHERE path_key = ? AND kind != 'template'")
            .get(foldGraphPath(reference.path))?.['path']
        : undefined
    const named = await resolveWikiTarget(target)
    resolved[target] =
      (file as string | undefined) ?? (named.kind === 'resolved' ? named.ref : null)
  }
  const result = {
    daily: { folder: layout.dailyFolder, format: layout.dailyFormat },
    modified,
    list: (await listNotes()).map((note) => note.path).sort(),
    notes,
    backlinks,
    tags: await counted(listUsedTagCounts()),
    publicTags: await counted(listUsedTagCounts({ excludePrivate: true })),
    tagCounts: Object.fromEntries((await listTagTreeCounts()).map((row) => [row.key, row.count])),
    members,
    search,
    resolved,
  }
  database.close()
  return result
}

/** Notes before and after a tick, and the note the editor is left with. */
const ticks: [before: string, after: string][] = [
  ['- [ ] Water @repeat(weekly) [[2026-01-05]]\n', '- [x] Water @repeat(weekly) [[2026-01-05]]\n'],
  ['- [ ] Water @repeat(daily)\n', '- [x] Water @repeat(daily)\n'],
  [
    '+ [ ] Rent @repeat(monthly) [[2026-01-31]] 09:00\n\nMore text\n\n\n',
    '+ [x] Rent @repeat(monthly) [[2026-01-31]] 09:00\n\nMore text\n\n\n',
  ],
  ['# A\r\n\r\n- [ ] Pay @repeat(2w)\r\n', '# A\r\n\r\n- [x] Pay @repeat(2w)\r\n'],
  ['- [x] Water @repeat(weekly)\n', '- [ ] Water @repeat(weekly)\n'],
  ['- [ ] Once\n- [x] Water @repeat(weekly)\n', '- [x] Once\n- [x] Water @repeat(weekly)\n'],
  ['```\n- [ ] Water @repeat(weekly)\n```\n', '```\n- [x] Water @repeat(weekly)\n```\n'],
  [
    '- [ ] a @repeat(daily)\n- [ ] b @repeat(yearly) [[2024-02-29]]\n',
    '- [x] a @repeat(daily)\n- [x] b @repeat(yearly) [[2024-02-29]]\n',
  ],
  ['- [ ] Water @repeat(weekly)\n', '- [x] Waters @repeat(weekly)\n'],
  ['- [ ] Water @repeat(sometimes)\n', '- [x] Water @repeat(sometimes)\n'],
]

it('writes the fixture', async () => {
  const vaults = []
  for (const vault of [kore, obsidian, standard, crowd]) {
    vaults.push({ name: vault.name, files: vault.files, expected: await answers(vault) })
  }
  const today = '2026-01-10'
  const repeats = ticks.map(([before, after]) => ({
    before,
    after,
    expected: nextOccurrenceAppends(before, after, today).reduce(appendBlock, after),
  }))
  const folder = fileURLToPath(new URL('../KoreNativeTests/Fixtures/', import.meta.url))
  mkdirSync(folder, { recursive: true })
  writeFileSync(
    `${folder}vault-index.json`,
    `${JSON.stringify({ vaults, today, repeats }, null, 1)}\n`,
  )
})
