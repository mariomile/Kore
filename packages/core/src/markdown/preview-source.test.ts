import { describe, expect, it } from 'vitest'
import { clipToPreviewSource } from './preview-source'

describe('clipToPreviewSource', () => {
  it('keeps a body within the budget whole', () => {
    expect(clipToPreviewSource('short note', 100)).toBe('short note')
  })

  it('cuts at the first blank line past the budget', () => {
    const body = `${'a'.repeat(120)}\n\n${'b'.repeat(400)}\n\n${'c'.repeat(400)}`
    expect(clipToPreviewSource(body, 100)).toBe('a'.repeat(120))
  })

  it('falls back to the last block before the budget when the next runs long', () => {
    const body = `${'a'.repeat(80)}\n\n${'word '.repeat(200)}`
    expect(clipToPreviewSource(body, 100)).toBe('a'.repeat(80))
  })

  it('never splits a word inside one long paragraph', () => {
    const clipped = clipToPreviewSource('word '.repeat(200), 100)
    expect(clipped.endsWith('word')).toBe(true)
  })

  it('closes a code fence the cut leaves open', () => {
    const body = `intro\n\n\`\`\`ts\n${'const a = 1\n'.repeat(20)}\n\n${'const b = 2\n'.repeat(60)}\`\`\`\n`
    const clipped = clipToPreviewSource(body, 100)
    expect(clipped.endsWith('\n```')).toBe(true)
    expect(clipped.match(/```/g)).toHaveLength(2)
  })
})
