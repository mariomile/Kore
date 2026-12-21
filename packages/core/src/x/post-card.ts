import { markdownLinkDestination } from '../markdown/link-destination'

/**
 * An X post as Kore's one Markdown card, the format the share sheet, the
 * bookmark sync and Kore Native all write and read: a list item whose line
 * says who wrote it and when and links the [[X posts]] note, then, quoted,
 * what they wrote and the pictures, then the user's own words. Pure: every
 * picture is already where the card should point (a vault path, or the
 * remote URL when it could not be kept).
 */
export interface XPostCardInput {
  /** The post's own link, the day in the byline points at it. */
  url: string
  /**
   * Who wrote it and when; null when the post could not be read (offline,
   * deleted), and the byline is then the link alone.
   */
  author: XCardAuthor | null
  /** What the post says, as Markdown. */
  words: string
  /** Photos, and the poster of each video, in order. */
  images: readonly string[]
  /** The post the author quoted, drawn inside the quote under the words. */
  quoted?: XQuotedPost | null
  /** The post has a video: a link to watch it follows the pictures. */
  video?: boolean
  /** The user's own words, inside the item under the quote. */
  note?: string | null
}

export interface XCardAuthor {
  name: string
  handle: string
  /** ISO time the post was written; unreadable gives "Post on X". */
  createdAt: string
  /** The profile picture to draw 40px wide, or null for none. */
  avatar: string | null
}

export interface XQuotedPost {
  url: string
  name: string
  handle: string
  words: string
}

/** The note every X card links, so its backlinks list every post. */
export const X_POSTS_NOTE_TITLE = 'X posts'

/** `[Title](url)`, the title's own brackets escaped. */
export function markdownLink(url: string, title: string): string {
  return `[${title.replaceAll(/[[\]\\]/g, String.raw`\$&`)}](${url})`
}

/** `text` as a Markdown quote, one `> ` per line (blank lines kept inside it). */
export function quoted(text: string): string {
  return text
    .trim()
    .split(/\r?\n/)
    .map((line) => (line.trim() === '' ? '>' : `> ${line}`))
    .join('\n')
}

/**
 * Pinned to UTC: the day is written into the note, so the same post must read
 * the same whichever device, and whichever time zone, saved it.
 */
const POST_DATE = new Intl.DateTimeFormat('en-GB', {
  day: 'numeric',
  month: 'short',
  year: 'numeric',
  timeZone: 'UTC',
})

/** `21 Nov 2026` (the UTC day), or null for a post with no readable date. */
export function xPostDay(iso: string): string | null {
  const time = Date.parse(iso)
  return Number.isNaN(time) ? null : POST_DATE.format(time)
}

/** X serves a profile picture at 48px by default; this is the size a card draws sharp. */
export function largeXAvatar(url: string): string {
  return url.replace(/_normal(\.\w+)$/, '_200x200$1')
}

/** The file extension X serves a picture as: the URL's own, else its `format` parameter. */
export function xImageExtension(url: string): string {
  const parsed = new URL(url)
  const named = /\.(jpe?g|png|webp|gif)$/i.exec(parsed.pathname)?.[1]
  return (named ?? parsed.searchParams.get('format') ?? 'jpg').toLowerCase()
}

/** The vault file name a post's profile picture is kept under. */
export function xAvatarFileName(handle: string, url: string): string {
  return `x-avatar-${handle}.${xImageExtension(url)}`
}

/** The vault file name the `index`-th (from 1) picture of post `id` is kept under. */
export function xImageFileName(id: string, index: number, url: string): string {
  return `x-${id}-${index}.${xImageExtension(url)}`
}

function escapedName(name: string): string {
  return name.trim().replaceAll(/[\\*_`[\]]/g, String.raw`\$&`)
}

/** The `@handle` an `x.com/<handle>/status/<id>` link names (`null` for `/i/status/…`). */
export function xUrlHandle(url: string): string | null {
  const handle = new URL(url).pathname.split('/')[1] ?? ''
  return handle === '' || handle === 'i' ? null : handle
}

/** The card's first line: picture, name, handle, day, and the posts note. */
function byline(post: XPostCardInput, postsNote: string): string {
  const author = post.author
  if (author === null) {
    const handle = xUrlHandle(post.url)
    return `${markdownLink(post.url, handle ? `@${handle}` : 'Post on X')} [[${postsNote}]]`
  }
  const name = escapedName(author.name)
  return [
    ...(author.avatar === null ? [] : [`![|40](${markdownLinkDestination(author.avatar)})`]),
    ...(name === '' ? [] : [`**${name}**`]),
    markdownLink(`https://x.com/${author.handle}`, `@${author.handle}`),
    markdownLink(post.url, xPostDay(author.createdAt) ?? 'Post on X'),
    `[[${postsNote}]]`,
  ].join(' ')
}

function quotedPostBlock(post: XQuotedPost): string {
  const name = escapedName(post.name)
  const head = [
    ...(name === '' ? [] : [`**${name}**`]),
    markdownLink(post.url, `@${post.handle}`),
  ].join(' ')
  return post.words.trim() === '' ? head : `${head}\n${post.words.trim()}`
}

/** The whole card, ready to place in a note as a block. */
export function xPostCard(post: XPostCardInput, postsNote = X_POSTS_NOTE_TITLE): string {
  const quote: string[] = []
  if (post.words.trim() !== '') {
    quote.push(post.words.trim())
  }
  quote.push(...post.images.map((image) => `![](${markdownLinkDestination(image)})`))
  if (post.video === true) {
    quote.push(markdownLink(post.url, '▶ Watch the video on X'))
  }
  if (post.quoted) {
    quote.push(quotedPostBlock(post.quoted))
  }
  const children = quote.length > 0 ? [quoted(quote.join('\n\n'))] : []
  const note = post.note?.trim()
  if (note) {
    children.push(note)
  }
  const head = `- ${byline(post, postsNote)}`
  const body = children.join('\n\n').replaceAll(/^(?=.)/gm, '  ')
  // A blank line under the byline, as the editor writes the item back: the
  // first save then changes nothing.
  return body === '' ? head : `${head}\n\n${body}`
}
