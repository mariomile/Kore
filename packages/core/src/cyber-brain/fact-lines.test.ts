import { describe, expect, it } from 'vitest'

import { factsInNote, factsOn } from './fact-lines'
import type { MemoryNote } from './memory-notes'
import { topicWords } from './topic'

const atlas: MemoryNote = {
  path: 'Projects/Atlas.md',
  text: [
    '# Atlas',
    '- Ana leads Atlas [source: call; since: 2026-01-10; was: Bo leads Atlas]',
    '- Bo led Atlas [source: call; since: 2025-01-01; until: 2026-01-10]',
    '- Atlas moves to May [since: 2026-02-01; source: call]',
    '- Atlas has ten users [source: [[2026-02-03-1200-call]]; since: 2026-02-03]',
    '- Atlas is on sale [source: [the page](https://example.com/a); since: 2026-02-04]',
  ].join('\n'),
}

function linesOn(topic: string, at: string, ...notes: MemoryNote[]): string[] {
  return factsOn(notes, topicWords(topic), at, 'System').map(({ fact }) => fact)
}

describe('factsInNote', () => {
  it('reads the well-formed lines that are true on the date, links in the source included', () => {
    expect(factsInNote(atlas, '2026-03-01')).toEqual([
      {
        path: 'Projects/Atlas.md',
        fact: 'Ana leads Atlas',
        source: 'call',
        since: '2026-01-10',
        was: 'Bo leads Atlas',
      },
      {
        path: 'Projects/Atlas.md',
        fact: 'Atlas has ten users',
        source: '[[2026-02-03-1200-call]]',
        since: '2026-02-03',
      },
      {
        path: 'Projects/Atlas.md',
        fact: 'Atlas is on sale',
        source: '[the page](https://example.com/a)',
        since: '2026-02-04',
      },
    ])
    expect(factsInNote(atlas, '2025-06-01').map(({ fact }) => fact)).toEqual(['Bo led Atlas'])
  })

  it('tells how many values a key has when they differ, and leaves lists alone', () => {
    const text = ['Price: 4 euro', 'Price: 5 euro', 'Name: Atlas', 'Use: a', 'Use: b']
      .concat(['Use: c', 'Use: d'])
      .map((fact) => `- ${fact} [source: chat]`)
      .join('\n')
    expect(factsInNote({ path: 'Atlas.md', text }, '2026-03-01').map(({ oneOf }) => oneOf)).toEqual(
      [2, 2, undefined, undefined, undefined, undefined, undefined],
    )
  })
})

describe('factsOn', () => {
  it('puts how things are before what happened, sure before unsure, then the newest', () => {
    const text = [
      '- 2026-02-20: Atlas crashed [source: log; since: 2026-02-20]',
      '- Atlas may close [source: chat; since: 2026-02-15; confidence: low]',
      '- Atlas is blue [source: chat; since: 2026-01-01]',
      '- Atlas is fast [source: chat; since: 2026-02-10]',
    ].join('\n')
    expect(linesOn('atlas', '2026-03-01', { path: 'A.md', text })).toEqual([
      'Atlas is fast',
      'Atlas is blue',
      'Atlas may close',
      '2026-02-20: Atlas crashed',
    ])
  })

  it('gives a fact two notes hold once, and finds one by its note or by what it replaced', () => {
    const copy = {
      path: 'People/Ana.md',
      text: '- Ana leads atlas. [source: Ana; since: 2026-01-01]',
    }
    expect(linesOn('ana', '2026-03-01', atlas, copy)).toEqual(['Ana leads Atlas'])
    expect(linesOn('bo', '2026-03-01', atlas)).toEqual(['Ana leads Atlas'])
    expect(linesOn('atlas users', '2026-03-01', atlas)).toContain('Atlas has ten users')
  })

  it('keeps what two notes say under one key, and leaves out the name of the system folder', () => {
    const status = (path: string): MemoryNote => ({ path, text: '- Status: paused [source: me]' })
    expect(linesOn('status', '2026-03-01', status('Acme.md'), status('Beta.md'))).toHaveLength(2)
    expect(linesOn('system', '2026-03-01', status('System/identity/USER.md'))).toEqual([])
    expect(linesOn('identity', '2026-03-01', status('System/identity/USER.md'))).toHaveLength(1)
  })

  it('reads a line full of brackets as fast as any other', () => {
    const text = [`- x [source: ${'[[a] '.repeat(4000)}] end`, `- x ${'[source: a '.repeat(4000)}`]
    const started = performance.now()
    expect(factsInNote({ path: 'A.md', text: text.join('\n') }, '2026-03-01')).toEqual([])
    expect(performance.now() - started).toBeLessThan(500)
  })
})
