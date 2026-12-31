/** What `[[name]]` can reach, strongest first (Kore's `CLAIM_TIER`): the strongest claim has the link. */
export const RANK_TITLE = 1
export const RANK_ALIAS = 2
export const RANK_FILE_NAME = 3

/** Whether full-text search can find `text` at all: an emoji alone has no token. */
export function hasWords(text: string): boolean {
  return /[\p{L}\p{N}]/u.test(text)
}

/** `text` as an FTS5 phrase: its words in that order. FTS5 reads no further than a NUL. */
export function phraseOf(text: string): string {
  return `"${text.replaceAll('\0', ' ').replaceAll('"', '""')}"`
}

/** `target` up to the first character a link may escape or accent, as SQLite's `lower` has it, without spaces. */
export function linkStart(target: string): string {
  return /^[a-z0-9 /-]*/.exec(target.normalize('NFC').toLowerCase())?.[0].replaceAll(' ', '') ?? ''
}

/** Whether `source` spells a `[[target]]` link, whole: `[[Plan]]`, never `[[Planning]]`. */
export function spellsLink(source: string, target: string): boolean {
  const escaped = target.normalize('NFC').replaceAll(/[.*+?^${}()|[\]\\]/g, String.raw`\$&`)
  const link = new RegExp(String.raw`\[\[\s*/?${escaped}(?:\.md)?\s*[\]|#]`, 'iu')
  // Markdown may escape any punctuation: `[[my\_plan]]`, a table's `\|`.
  return link.test(source.normalize('NFC').replaceAll(/\\(?=[\p{P}\p{S}])/gu, ''))
}
