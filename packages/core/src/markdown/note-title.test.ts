import { describe, expect, it } from 'vitest'
import {
  displayNoteTitle,
  openingHeading,
  stripLeadingHeading,
  stripLeadingTagLine,
  stripTrailingTagLine,
  wikiLinkTargetForTitle,
} from './note-title'

describe('displayNoteTitle', () => {
  it('flattens wiki links to their alias and markdown links to their text', () => {
    expect(displayNoteTitle('Meeting with [[Ada Lovelace|Ada]] about [Notes](https://x.com)')).toBe(
      'Meeting with Ada about Notes',
    )
  })

  it('uses the target when a wiki link has no alias', () => {
    expect(displayNoteTitle('Meeting with [[Ada Lovelace]]')).toBe('Meeting with Ada Lovelace')
  })

  it('shows a title without links exactly as written, bare URLs and marks included', () => {
    for (const title of [
      'Project Atlas',
      'Read https://x.com/a?b=1',
      '**Bold** `code` _x_ \\*',
      '',
    ]) {
      expect(displayNoteTitle(title)).toBe(title)
    }
  })

  it('flattens an autolink to its address', () => {
    expect(displayNoteTitle('See <https://x.com>')).toBe('See https://x.com')
  })
})

describe('wikiLinkTargetForTitle', () => {
  it('returns a trivial title byte-for-byte', () => {
    expect(wikiLinkTargetForTitle('Project Atlas')).toBe('Project Atlas')
  })

  it('flattens an aliased embedded link to its alias', () => {
    expect(wikiLinkTargetForTitle('Meeting with [[Ada Lovelace|Ada]]')).toBe('Meeting with Ada')
  })

  it('flattens an unaliased embedded link to its target', () => {
    expect(wikiLinkTargetForTitle('Meeting with [[Ada Lovelace]]')).toBe(
      'Meeting with Ada Lovelace',
    )
  })

  it('keeps a title with no complete embedded link byte-for-byte', () => {
    expect(wikiLinkTargetForTitle('Project  Atlas')).toBe('Project  Atlas')
    expect(wikiLinkTargetForTitle('[] |')).toBe('[] |')
    expect(wikiLinkTargetForTitle('[[never closed')).toBe('[[never closed')
  })

  it('flattens links in every markdown context, unlike the display form', () => {
    // The derived form must never retain `[[`, so the scan is deliberately
    // context-free: links inside code spans flatten too.
    expect(wikiLinkTargetForTitle('Code `[[Ada Lovelace|Ada]]`')).toBe('Code `Ada`')
  })

  it('falls back to the raw title when the derived form collapses to nothing', () => {
    expect(wikiLinkTargetForTitle('[[ [ ]]')).toBe('[[ [ ]]')
  })

  it('keeps a whitespace-only target literal (not a link)', () => {
    expect(wikiLinkTargetForTitle('A [[ ]] B')).toBe('A [[ ]] B')
  })

  it('display and target renderings may legitimately differ for one title', () => {
    const title = 'Code `[[Ada Lovelace|Ada]]`'
    expect(displayNoteTitle(title)).toBe('Code `[[Ada Lovelace|Ada]]`')
    expect(wikiLinkTargetForTitle(title)).toBe('Code `Ada`')
  })
})

describe('stripLeadingHeading', () => {
  it('drops only an opening H1 line, blank lines before it allowed', () => {
    expect(stripLeadingHeading('# Title\n\nBody line\n')).toBe('\nBody line\n')
    expect(stripLeadingHeading('\n\n# Title\nBody\n')).toBe('Body\n')
    expect(stripLeadingHeading('#\tTabbed title\nBody\n')).toBe('Body\n')
  })

  it('leaves deeper, later, or malformed headings as content', () => {
    expect(stripLeadingHeading('## Section\nBody\n')).toBe('## Section\nBody\n')
    expect(stripLeadingHeading('Intro\n# Not the title\n')).toBe('Intro\n# Not the title\n')
    expect(stripLeadingHeading('#NoSpace is a tag-like line\n')).toBe(
      '#NoSpace is a tag-like line\n',
    )
  })
})

describe('openingHeading', () => {
  it('reads the H1 that stripLeadingHeading drops, and nothing else', () => {
    expect(openingHeading('\n#\tTabbed title ##\nBody\n')).toBe('Tabbed title')
    expect(openingHeading('# C#\r\nBody')).toBe('C#')
    for (const body of ['## Section', 'Intro\n# Later', '#tag', '    # code\n']) {
      expect(openingHeading(body)).toBeNull()
      expect(stripLeadingHeading(body)).toBe(body)
    }
  })
})

describe('stripLeadingTagLine', () => {
  it('drops a leading line of tags the card already shows', () => {
    expect(stripLeadingTagLine('#meeting\n\nHalf an hour on the roof', ['meeting'])).toBe(
      '\nHalf an hour on the roof',
    )
    expect(stripLeadingTagLine('\n#Meeting #job\nBody', ['meeting', 'job'])).toBe('Body')
  })

  it('keeps a line with other words or a tag the card does not show', () => {
    expect(stripLeadingTagLine('#meeting with Carolina\nBody', ['meeting'])).toBe(
      '#meeting with Carolina\nBody',
    )
    expect(stripLeadingTagLine('#meeting #job\nBody', ['meeting'])).toBe('#meeting #job\nBody')
    expect(stripLeadingTagLine('# Heading\nBody', ['meeting'])).toBe('# Heading\nBody')
    expect(stripLeadingTagLine('', ['meeting'])).toBe('')
  })
})

describe('stripTrailingTagLine', () => {
  it('drops a closing line of tags the card already shows', () => {
    expect(stripTrailingTagLine('Systems over goals.\n#book\n', ['book'])).toBe(
      'Systems over goals.',
    )
    expect(stripTrailingTagLine('Body\n\n#Book #idea', ['book', 'idea'])).toBe('Body\n')
  })

  it('keeps a closing line with other words or unshown tags', () => {
    expect(stripTrailingTagLine('Body\nread #book later', ['book'])).toBe('Body\nread #book later')
    expect(stripTrailingTagLine('Body\n#book #idea', ['book'])).toBe('Body\n#book #idea')
    expect(stripTrailingTagLine('', ['book'])).toBe('')
  })

  it('stays linear on a long single paragraph', () => {
    const paragraph = 'word '.repeat(100_000)
    const started = performance.now()
    expect(stripTrailingTagLine(paragraph, ['book'])).toBe(paragraph)
    expect(performance.now() - started).toBeLessThan(200)
  })
})
