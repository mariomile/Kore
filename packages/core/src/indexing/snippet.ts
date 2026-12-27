const PREVIEW_MAX_LENGTH = 120

/**
 * `text.slice(0, maxLength)` that never ends on a lone UTF-16 high surrogate.
 * A raw code-unit slice can cut an astral character — an emoji, or the
 * mathematical-alphanumeric letters people paste from Twitter — in half,
 * leaving a dangling high surrogate. That half-character survives `JSON.stringify`
 * as a lone `\udXXX`, which the Rust index writer's serde_json rejects with
 * "unexpected end of hex escape", and the whole note is dropped from the rebuilt
 * index. Trimming the orphaned surrogate keeps the slice a single code unit
 * shorter and always well-formed.
 */
function sliceWithoutSplittingSurrogate(text: string, maxLength: number): string {
  const end = Math.min(maxLength, text.length)
  const lastCode = text.charCodeAt(end - 1)
  const isLoneHighSurrogate = lastCode >= 0xd800 && lastCode <= 0xdbff
  return text.slice(0, isLoneHighSurrogate ? end - 1 : end)
}

/**
 * A list-row preview of a note from its preview text (`ParsedNote.previewText`:
 * prose only, no headings or other structure, so the note's own title never
 * leads it). Whitespace is collapsed first, so the function is total over both
 * the stored text and any fresher multi-line source; long text is cut at
 * `maxLength` with an ellipsis.
 */
export function previewSnippet(text: string, maxLength = PREVIEW_MAX_LENGTH): string {
  const collapsed = text.replaceAll(/\s+/g, ' ').trim()
  return collapsed.length <= maxLength
    ? collapsed
    : `${sliceWithoutSplittingSurrogate(collapsed, maxLength).trimEnd()}…`
}
