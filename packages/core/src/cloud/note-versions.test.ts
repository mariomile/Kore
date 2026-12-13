import { describe, expect, it } from 'vitest'
import type { CloudKeptVersion, KoreCloudDevice } from './client'
import {
  restoredNotePath,
  countLineChanges,
  noteVersionTimeline,
  versionDiffMarkdown,
  versionWriter,
  versionWriterLabel,
} from './note-versions'

const phone: KoreCloudDevice = {
  id: 'p1',
  name: 'Mario’s iPhone',
  kind: 'iphone',
  createdAt: '2026-12-01T10:00:00Z',
  lastSeenAt: '2026-12-13T10:00:00Z',
}
const mac = { role: 'owner', deviceId: null } as const

function kept(id: number, source: string, extra: Partial<CloudKeptVersion> = {}): CloudKeptVersion {
  return {
    id,
    path: 'n.md',
    version: id,
    author: null,
    device: 'owner:kore',
    writtenAt: `2026-12-13T1${id}:00:00Z`,
    replacedAt: `2026-12-13T1${id}:30:00Z`,
    replacedBy: null,
    deleted: false,
    source,
    ...extra,
  }
}

describe('versionWriter', () => {
  it('names agents, this Mac, a paired phone and texts from before devices were recorded', () => {
    expect(versionWriterLabel(versionWriter('Claude', null, [phone], mac))).toBe('Claude')
    expect(versionWriterLabel(versionWriter(null, 'owner:kore', [phone], mac))).toBe('This Mac')
    expect(versionWriterLabel(versionWriter(null, 'device:p1', [phone], mac))).toBe('iPhone')
    expect(
      versionWriterLabel(
        versionWriter(null, 'device:p1', [phone], { role: 'device', deviceId: 'p1' }),
      ),
    ).toBe('This iPhone')
    expect(versionWriterLabel(versionWriter(null, null, [phone], mac))).toBe('Kore Cloud')
  })

  it('uses a device’s own name when two devices share a kind', () => {
    const other = { ...phone, id: 'p2', name: 'Work iPhone' }
    expect(versionWriterLabel(versionWriter(null, 'device:p2', [phone, other], mac))).toBe(
      'Work iPhone',
    )
  })
})

describe('noteVersionTimeline', () => {
  it('puts the current text first and counts each version’s lines against the one before', () => {
    const timeline = noteVersionTimeline({
      history: {
        live: {
          version: 3,
          author: null,
          device: 'device:p1',
          why: null,
          writtenAt: '2026-12-13T14:32:00Z',
        },
        versions: [kept(2, '# N\n\na\nb\n'), kept(1, '# N\n\na\n')],
      },
      current: '# N\n\na\nc\nd\n',
      devices: [phone],
      self: mac,
      now: '2026-12-13T15:00:00Z',
    })
    expect(
      timeline.map((entry) => [entry.id, versionWriterLabel(entry.writer), entry.change]),
    ).toEqual([
      [null, 'iPhone', { added: 2, removed: 1 }],
      [2, 'This Mac', { added: 1, removed: 0 }],
      [1, 'This Mac', 'created'],
    ])
  })

  it('leaves out a resave that changed nothing, and a text from an old Worker without its source', () => {
    const timeline = noteVersionTimeline({
      history: {
        live: null,
        versions: [
          kept(3, 'same\n'),
          kept(2, 'same\n'),
          (({ source: _, ...rest }) => rest)(kept(1, '')),
        ],
      },
      current: 'same\n',
      devices: [],
      self: mac,
      now: '2026-12-13T15:00:00Z',
    })
    expect(timeline.map((entry) => entry.id)).toEqual([null])
    expect(timeline[0]?.writtenAt).toBe('2026-12-13T15:00:00Z')
  })
})

describe('versionDiffMarkdown', () => {
  it('marks a changed word inline and keeps the line’s block syntax outside the marks', () => {
    expect(versionDiffMarkdown('- Growth €149 a month\n', '- Growth €129 a month\n')).toBe(
      '- Growth ~~€149~~ ==€129== a month\n',
    )
  })

  it('marks added lines and strikes removed ones', () => {
    expect(versionDiffMarkdown('# T\n\nold one\nkeep\n', '# T\n\nkeep\nnew line\n')).toBe(
      '# T\n\n~~old one~~\nkeep\n==new line==\n',
    )
  })

  it('strikes a rewritten line whole and marks its replacement', () => {
    expect(versionDiffMarkdown('## Plans\n', '## Totally different words\n')).toBe(
      '## ~~Plans~~\n## ==Totally different words==\n',
    )
  })

  it('keeps the note’s own highlights and strikes from reading as changes', () => {
    expect(versionDiffMarkdown('a ==b==\n', 'a ==b== c\n')).toBe('a \\=\\=b\\=\\= ==c==\n')
  })

  it('leaves code blocks as they are', () => {
    expect(versionDiffMarkdown('```\nx\n```\n', '```\ny\n```\n')).toBe('```\ny\n```\n')
  })

  it('shows a first text as it is', () => {
    expect(versionDiffMarkdown(null, '# T\n')).toBe('# T\n')
  })
})

describe('countLineChanges', () => {
  it('counts added and removed lines', () => {
    expect(countLineChanges('a\nb\n', 'a\nc\nd\n')).toEqual({ added: 2, removed: 1 })
  })
})

describe('restoredNotePath', () => {
  it('brings a note back at its own path, then beside it', () => {
    expect(restoredNotePath('Projects/Plan.md', 0)).toBe('Projects/Plan.md')
    expect(restoredNotePath('Projects/Plan.md', 1)).toBe('Projects/Plan (restored).md')
    expect(restoredNotePath('Plan.md', 2)).toBe('Plan (restored 2).md')
  })
})
