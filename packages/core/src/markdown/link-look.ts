import { matchEmbed } from '@meowdown/markdown'
import { formatEmbedBlock } from './embed-block'
import { linkKind } from './link-kind'

/**
 * One link, four looks. The look is the shape of the Markdown, never a flag
 * stored beside it, so Obsidian, Kore Native and any other reader see the
 * same thing and nothing is lost on a round trip (the shared spec is
 * `apps/ios-native/bench/spec/signature-2026-12-09/links-storage.md`):
 *
 * - **Mention**: `[Title](url)`, a titled link in a sentence, drawn as a pill
 *   with the site's mark.
 * - **Card**: the bare URL alone on its line.
 * - **Preview**: the real thing. `![](url)` for an X post or a YouTube video
 *   (the shape Obsidian embeds too, with Meowdown's snapshot comment after it
 *   for offline), an ` ```embed ` fence with `layout: large` for any other
 *   page: `![](url)` on an article is a broken image everywhere else.
 * - **Plain**: `<url>`, the address itself, never a card or a pill.
 */
export type LinkLook = 'mention' | 'card' | 'preview' | 'plain'

/** The looks in the order the "Show link as" menu lists them. */
export const LINK_LOOKS: readonly LinkLook[] = ['mention', 'card', 'preview', 'plain']

/** Whether a look is a block of its own (a card, a preview) rather than words in a line. */
export function isBlockLook(look: LinkLook): boolean {
  return look === 'card' || look === 'preview'
}

/** Whether `url` previews as `![](url)`: an X post or a YouTube video. */
export function isPostEmbedUrl(url: string): boolean {
  return matchEmbed(url) !== undefined
}

/** `stripe.com` for `https://www.stripe.com/pricing`; the raw string when unparsable. */
function hostName(url: string): string {
  try {
    return new URL(url).hostname.replace(/^www\./, '')
  } catch {
    return url
  }
}

/**
 * `[Title](url)`, the title's brackets escaped. A link with no known title is
 * named after its host, so a Mention never reads as a bare address.
 */
export function mentionMarkdown(url: string, title: string | null): string {
  const trimmed = title?.trim() ?? ''
  const name = trimmed === '' || trimmed === url ? hostName(url) : trimmed
  return `[${name.replaceAll(/[[\]\\]/g, String.raw`\$&`)}](${url})`
}

/** The Markdown that draws `url` as `look`; `title` names a Mention. */
export function linkLookMarkdown(url: string, title: string | null, look: LinkLook): string {
  switch (look) {
    case 'mention':
      return mentionMarkdown(url, title)
    case 'plain':
      return `<${url}>`
    case 'card':
      return url
    case 'preview':
      return isPostEmbedUrl(url)
        ? `![](${url})`
        : formatEmbedBlock({ kind: 'url', url, linkKind: linkKind(url), layout: 'large' })
  }
}

/** `7:05`, `1:02:03`. */
export function clockLabel(seconds: number): string {
  const whole = Math.max(0, Math.floor(seconds))
  const hours = Math.floor(whole / 3600)
  const minutes = Math.floor((whole % 3600) / 60)
  const rest = String(whole % 60).padStart(2, '0')
  return hours > 0 ? `${hours}:${String(minutes).padStart(2, '0')}:${rest}` : `${minutes}:${rest}`
}

/**
 * The line "Save moment" writes under a YouTube video: a list item linking
 * the exact second, `- [7:05](https://youtu.be/ID?t=425) `, ready for the
 * words after it. A timestamped link opens at that second in any app, and
 * the short form stays the same whichever URL the video was pasted as.
 */
export function youtubeMomentMarkdown(videoId: string, seconds: number): string {
  const at = Math.max(0, Math.floor(seconds))
  return `- [${clockLabel(at)}](https://youtu.be/${videoId}?t=${at}) `
}

/** A moment saved under a YouTube video by "Save moment". */
export interface YouTubeMoment {
  readonly videoId: string
  readonly seconds: number
  /** The words written after the time, trimmed; empty when none yet. */
  readonly words: string
}

const MOMENT_LINE = /^\s*(?:[-*+] )?\[[\d:]+\]\(https:\/\/youtu\.be\/([\w-]+)\?t=(\d+)\)[ \t]*(.*)$/

/**
 * The moment a line holds, read back from the shape
 * {@link youtubeMomentMarkdown} writes (with or without its list marker), or
 * null for any other line. Kore Native reads the same shape.
 */
export function youtubeMomentOf(line: string): YouTubeMoment | null {
  const match = MOMENT_LINE.exec(line)
  if (match === null) {
    return null
  }
  const [, videoId = '', seconds = '0', words = ''] = match
  return { videoId, seconds: Number(seconds), words: words.trim() }
}
