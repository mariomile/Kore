import { markdownToDoc } from '@meowdown/core'
import { describe, expect, it } from 'vitest'
import { passageRanges } from './agent-show-plugin'

const BODY = [
  '# Plan',
  '',
  'Ship **the beta** to [[Sarah Chen]] by Friday.',
  '',
  '- one',
  '- one more thing',
  '+ [ ] Send the summary',
  '',
  'A paragraph that wraps',
  'onto a second line.',
  '',
].join('\n')

function lit(passages: string[]): string[] {
  const doc = markdownToDoc(BODY)
  return passageRanges(doc, passages).map((range) => doc.textBetween(range.from, range.to, ' '))
}

describe('passageRanges', () => {
  it('finds a passage quoted as Markdown in the text the editor shows', () => {
    const [found] = lit(['Ship **the beta** to [[Sarah Chen]] by Friday.'])
    expect(found).toContain('Ship')
    expect(found).toContain('Friday.')
  })

  it('reads list and task markers as structure, not text', () => {
    expect(lit(['+ [ ] Send the summary'])).toEqual(['Send the summary'])
  })

  it('finds each line in order, so a short line lands on its own occurrence', () => {
    expect(lit(['- one more thing\n+ [ ] Send the summary'])).toEqual([
      'one more thing',
      'Send the summary',
    ])
  })

  it('follows a passage across a soft line break', () => {
    expect(lit(['A paragraph that wraps onto a second line.']).join(' ')).toContain('second line.')
  })

  it('lights nothing for text that is not there', () => {
    expect(lit(['Nowhere in this note'])).toEqual([])
  })
})
