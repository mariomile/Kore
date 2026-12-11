import { describe, expect, it } from 'vitest'
import { latestDecision } from './latest-decision'

describe('latestDecision', () => {
  it('reads the last list item under the Decisions heading', () => {
    const note = [
      '---',
      'type: project',
      '---',
      '# Kore Cloud',
      '## Decisions',
      '- Not end-to-end encrypted.',
      '  - nested detail',
      '- **GitHub** becomes backup only, see [[Sync|the sync note]]. ^abc123',
      '## Later',
      '- not a decision',
    ].join('\n')
    expect(latestDecision(note)).toBe('GitHub becomes backup only, see the sync note.')
  })

  it('falls back to the last paragraph and takes the last decision heading', () => {
    const note = [
      '## Decisioni',
      'old',
      '## Key decisions',
      'First paragraph.',
      '',
      'Agencies first,',
      'SMBs through them.',
      '### Sub heading inside',
      'still in the section',
    ].join('\n')
    expect(latestDecision(note)).toBe('still in the section')
  })

  it('has none without a decision heading or with an empty section', () => {
    expect(latestDecision('# Title\n- an item')).toBeNull()
    expect(latestDecision('## Decisions\n## Next\ntext')).toBeNull()
    expect(latestDecision('```\n## Decisions\n- fenced\n```')).toBeNull()
  })
})
