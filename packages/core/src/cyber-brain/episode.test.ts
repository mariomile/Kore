import { describe, expect, it } from 'vitest'
import { episodeSlug, formatEpisodeNote, parseLearnedFact } from './episode'
import { parseEpisodeNote } from './memory-notes'
import { parseMemoryEpisode } from './memory-view'

const PATH = 'System/memory/episodes/2026/12/2026-12-02-0910-pricing-review.md'

function note(overrides: Partial<Parameters<typeof formatEpisodeNote>[0]> = {}): string {
  return formatEpisodeNote({
    title: 'Pricing review',
    summary: 'Read the brief and outlined the case.',
    agent: 'claude',
    started: '2026-12-02T09:10:00Z',
    ended: '2026-12-02T09:40:00Z',
    facts: [],
    next: [],
    touched: new Set(),
    ...overrides,
  })
}

describe('formatEpisodeNote', () => {
  it('reads back as the same episode', () => {
    const source = note({
      facts: [
        { text: 'Alice owns pricing', home: 'CRM/People/Alice.md' },
        { text: 'Lead with latency', home: null },
      ],
      next: ['Send the deck'],
      touched: new Set(['Projects/Pricing.md']),
    })
    expect(parseMemoryEpisode(PATH, source)).toMatchObject({
      title: 'Pricing review',
      summary: 'Read the brief and outlined the case.',
      agent: 'claude',
      started: '2026-12-02T09:10:00Z',
      durationMin: 30,
      touched: ['Pricing'],
      learned: [
        { text: 'Alice owns pricing', note: 'Alice', queued: true },
        { text: 'Lead with latency', note: null, queued: true },
      ],
    })
  })

  it('keeps the Next list out of the summary when nothing was learned', () => {
    const episode = parseMemoryEpisode(PATH, note({ next: ['Send the deck'] }))
    expect(episode?.summary).toBe('Read the brief and outlined the case.')
  })
})

describe('a title that YAML would read as something else', () => {
  it('is written in quotes, and read back whole', () => {
    const source = note({ title: 'Atlas: "fix" sync' })
    expect(source).toContain(String.raw`description: "Atlas: \"fix\" sync. What claude did`)
    expect(parseEpisodeNote({ path: PATH, text: source })).toMatchObject({
      title: 'Atlas: "fix" sync',
      agent: 'claude',
    })
    expect(parseMemoryEpisode(PATH, source)?.agent).toBe('claude')
  })
})

describe('parseLearnedFact', () => {
  it('splits a fact from its note, and leaves `?` to dream', () => {
    expect(parseLearnedFact('Alice owns pricing -> CRM/People/Alice')).toEqual({
      text: 'Alice owns pricing',
      home: 'CRM/People/Alice.md',
    })
    expect(parseLearnedFact('Lead with latency -> ?')).toEqual({
      text: 'Lead with latency',
      home: null,
    })
    expect(parseLearnedFact('  ')).toBeNull()
  })
})

describe('episodeSlug', () => {
  it('drops accents and caps the length like the kit', () => {
    expect(episodeSlug('Città e Perché!')).toBe('citta-e-perche')
    expect(episodeSlug('***')).toBe('item')
    expect(episodeSlug('a'.repeat(60))).toHaveLength(48)
  })
})
