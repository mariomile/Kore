/**
 * Which vault files draw inline in a note: a video or audio file that the
 * app's webview (WebKit on Mac and iPhone) can play itself, and a PDF, which
 * shows its first page. Anything else, an `.mkv` say, stays a file pill that
 * opens in the system's own app.
 */
export type VaultMediaKind = 'video' | 'audio' | 'pdf'

const VIDEO = /\.(?:mp4|m4v|mov|webm)$/i
const AUDIO = /\.(?:mp3|m4a|aac|wav|flac)$/i
const PDF = /\.pdf$/i

/** What a vault file draws inline as, or null when it stays a pill. */
export function vaultMediaKind(path: string): VaultMediaKind | null {
  const file = (path.split(/[?#]/)[0] ?? path).trim()
  if (/^[a-z][a-z0-9+.-]*:/i.test(file)) {
    // Only the vault's own files: a remote URL is a link, and links never
    // load anything until asked.
    return null
  }
  if (VIDEO.test(file)) {
    return 'video'
  }
  if (AUDIO.test(file)) {
    return 'audio'
  }
  return PDF.test(file) ? 'pdf' : null
}
