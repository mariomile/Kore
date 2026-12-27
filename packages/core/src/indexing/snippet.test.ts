import { describe, expect, it } from 'vitest'
import { previewSnippet } from './snippet'

/** True when `text` contains a UTF-16 surrogate without its pair. */
function hasLoneSurrogate(text: string): boolean {
  for (let index = 0; index < text.length; index++) {
    const code = text.charCodeAt(index)
    if (code >= 0xd800 && code <= 0xdbff) {
      const next = text.charCodeAt(index + 1)
      if (!(next >= 0xdc00 && next <= 0xdfff)) {
        return true
      }
      index++
    } else if (code >= 0xdc00 && code <= 0xdfff) {
      return true
    }
  }
  return false
}

describe('previewSnippet', () => {
  it('returns short text whole', () => {
    expect(previewSnippet('Ship the alpha in June. More.')).toBe('Ship the alpha in June. More.')
  })

  it('never strips words that happen to repeat the title', () => {
    // The preview text carries no headings, so nothing here is the title: a
    // note called "Kore" that opens "Kore is a vault…" keeps its first word.
    expect(previewSnippet('Kore is a vault for agents.')).toBe('Kore is a vault for agents.')
  })

  it('collapses raw multi-line input the same way the indexer does', () => {
    expect(previewSnippet('first\n\n   \n\tbody at last')).toBe('first body at last')
  })

  it('truncates long text with an ellipsis', () => {
    const long = 'x'.repeat(200)
    const snippet = previewSnippet(long, 50)
    expect(snippet).toBe(`${'x'.repeat(50)}…`)
  })

  it('never splits an astral character at the truncation boundary', () => {
    // 𝐒 (U+1D5D2) is a surrogate pair; a raw slice(0, 50) would cut it in half
    // and leave a lone high surrogate the Rust index writer's serde_json
    // rejects ("unexpected end of hex escape"), dropping the note from the index.
    const text = `${'x'.repeat(49)}𝐒𝐏𝐈𝐍 the rest is dropped`
    const snippet = previewSnippet(text, 50)
    expect(hasLoneSurrogate(snippet)).toBe(false)
    expect(snippet).toBe(`${'x'.repeat(49)}…`)
  })

  it('keeps a whole astral character that fits within the limit', () => {
    const text = `${'x'.repeat(48)}𝐒 spilling well past the cap to force a cut`
    const snippet = previewSnippet(text, 50)
    expect(hasLoneSurrogate(snippet)).toBe(false)
    expect(snippet).toBe(`${'x'.repeat(48)}𝐒…`)
  })

  it('returns empty for empty or blank text', () => {
    expect(previewSnippet('')).toBe('')
    expect(previewSnippet(' \n\t')).toBe('')
  })
})
