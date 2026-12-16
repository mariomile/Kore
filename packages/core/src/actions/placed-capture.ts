import { importRemoteImage } from '../graph/assets'
import { writeNote } from '../graph/commands'
import { createNoteWithSource, newNoteId, newNoteSource } from '../graph/create-note'
import { dailyPath, isNotePath, isSafeVisibleGraphPath, noteFileStem } from '../graph/paths'
import {
  appendBlock,
  appendBlockUnderBacklinkedHeading,
  insertBlockBeforeBacklinkedHeading,
  wikiLinkSafe,
} from '../markdown/edit'
import { formatEmbedBlock } from '../markdown/embed-block'
import { upsertFrontmatter } from '../markdown/frontmatter'
import { markdownLinkDestination } from '../markdown/link-destination'
import { linkKind } from '../markdown/link-kind'
import { ensureBacklinkTarget } from './backlink-target'
import { captureLocalDate } from './capture-identity'
import type { CaptureDestination, CaptureEnvelope, CaptureLook } from './capture-envelope'
import { displayTitle, localNoteSource, readNoteUnlessMissing } from './capture-note'
import { fetchLinkText, PAGE_TEXT_HEADING, TRANSCRIPT_HEADING, type LinkText } from './link-text'
import { xPostId } from './link-preview-providers'
import { youtubeVideoId } from './oembed'
import { resolveXPostEmbed } from './post-embed'
import type { XPost } from '@post-embed/types'

/**
 * Placed captures: a link the iOS share sheet shared with a chosen look and
 * destination. Unlike the capture-note flow (a note per capture, linked from
 * the daily), the link itself is written where the user asked, drawn the way
 * they asked — the same Markdown the editor's link-look menu writes, so the
 * result is indistinguishable from a link placed by hand.
 */

/** The category note a daily's shared links sit under (shared with capture notes). */
const LINKS_NOTE_TITLE = 'Links'

/** Cap on the words a `text` capture quotes; a long article is cut at a paragraph. */
const MAX_QUOTED_CHARS = 60_000

/** The look an envelope without one, or with one its link cannot draw, falls back to. */
function effectiveLook(url: string, look: CaptureLook): CaptureLook {
  if (look !== 'embed') {
    return look
  }
  const kind = linkKind(url)
  return kind === 'social' || kind === 'video' ? 'embed' : 'card'
}

/** `[Title](url)`, the title's own brackets escaped. */
export function markdownLink(url: string, title: string): string {
  return `[${title.replaceAll(/[[\]\\]/g, String.raw`\$&`)}](${url})`
}

/** `text` as a Markdown quote, one `> ` per line (blank lines kept inside it). */
function quoted(text: string): string {
  return text
    .trim()
    .split(/\r?\n/)
    .map((line) => (line.trim() === '' ? '>' : `> ${line}`))
    .join('\n')
}

function bounded(text: string): string {
  if (text.length <= MAX_QUOTED_CHARS) return text
  const cut = text.lastIndexOf('\n\n', MAX_QUOTED_CHARS)
  return `${text.slice(0, cut > 0 ? cut : MAX_QUOTED_CHARS)}\n\n…`
}

/** The `@handle` an `x.com/<handle>/status/<id>` link names (`null` for `/i/status/…`). */
function urlHandle(url: string): string | null {
  const handle = new URL(url).pathname.split('/')[1] ?? ''
  return handle === '' || handle === 'i' ? null : handle
}

/** The post's words with its links kept as Markdown links. */
function postWords(post: XPost): string {
  return post.body
    .map((segment) =>
      segment.type === 'link' && segment.url !== segment.text
        ? markdownLink(segment.url, segment.text)
        : segment.text,
    )
    .join('')
    .trim()
}

/** The file extension X serves a photo as: the URL's own, else its `format` parameter. */
function postImageExtension(url: string): string {
  const parsed = new URL(url)
  const named = /\.(jpe?g|png|webp|gif)$/i.exec(parsed.pathname)?.[1]
  return (named ?? parsed.searchParams.get('format') ?? 'jpg').toLowerCase()
}

/**
 * A post's picture kept in the vault's attachment folder as `name`, so the
 * card reads offline and after X drops the picture; `null` when it cannot be
 * fetched now.
 */
async function keptPostImage(
  url: string,
  name: string,
  generation: number,
): Promise<string | null> {
  try {
    return await importRemoteImage(url, name, generation)
  } catch {
    return null
  }
}

/** X serves a profile picture at 48px by default; this is the size a card draws sharp. */
function largeAvatar(url: string): string {
  return url.replace(/_normal(\.\w+)$/, '_200x200$1')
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
function postDay(iso: string): string | null {
  const time = Date.parse(iso)
  return Number.isNaN(time) ? null : POST_DATE.format(time)
}

/**
 * Who wrote the post and when, as the pieces of one Markdown line: the
 * profile picture (kept in the vault as `x-avatar-<handle>`, 40px wide where
 * a reader honours `|40`), the name, the handle linked to the profile, and
 * the day linked to the post itself, as X does.
 */
async function postByline(post: XPost, url: string, generation: number): Promise<string[]> {
  const { name, handle, avatar } = post.author
  const picture =
    avatar === undefined
      ? null
      : await keptPostImage(
          largeAvatar(avatar),
          `x-avatar-${handle}.${postImageExtension(avatar)}`,
          generation,
        )
  const displayName = name.trim().replaceAll(/[\\*_`[\]]/g, String.raw`\$&`)
  return [
    ...(picture === null ? [] : [`![|40](${markdownLinkDestination(picture)})`]),
    ...(displayName === '' ? [] : [`**${displayName}**`]),
    markdownLink(`https://x.com/${handle}`, `@${handle}`),
    markdownLink(url, postDay(post.createdAt) ?? 'Post on X'),
  ]
}

/** The note every shared X post links to, so its backlinks list the posts. */
const X_POSTS_NOTE_TITLE = 'X posts'

/**
 * An X post as a plain Markdown card any Markdown reader (Obsidian, an
 * agent, `cat`) shows as the post: a list item whose line says who wrote it
 * and when ({@link postByline}) and links the [[X posts]] note; under it,
 * quoted, what they wrote and the photos (a video by its poster), each kept
 * in the vault, then the user's own note. A list item, not a bare quote,
 * because a backlink's context is the whole item: the X posts note then
 * shows each post in full. Offline or for a post that is gone, the card is
 * the link alone, so the save never waits on X and never loses the link.
 */
async function postCard(envelope: CaptureEnvelope, generation: number): Promise<string> {
  let post: XPost | undefined
  try {
    post = await resolveXPostEmbed(envelope.url)
  } catch {
    post = undefined
  }
  const handle = urlHandle(envelope.url)
  const byline = post
    ? await postByline(post, envelope.url, generation)
    : [markdownLink(envelope.url, handle ? `@${handle}` : 'Post on X')]
  const postsNote = await ensureBacklinkTarget(X_POSTS_NOTE_TITLE, generation)
  const quote: string[] = []
  const words = envelope.selection?.trim() || (post ? postWords(post) : '')
  if (words) {
    quote.push(words)
  }
  const images = (post?.media ?? []).flatMap((media) => {
    const image = media.type === 'photo' ? media.url : media.poster
    return image && media.unavailable !== true ? [image] : []
  })
  const postId = xPostId(envelope.url)
  const kept = await Promise.all(
    images.map(
      async (image, index) =>
        (await keptPostImage(
          image,
          `x-${postId ?? 'post'}-${index + 1}.${postImageExtension(image)}`,
          generation,
        )) ?? image,
    ),
  )
  quote.push(...kept.map((image) => `![](${markdownLinkDestination(image)})`))
  const children = quote.length > 0 ? [quoted(quote.join('\n\n'))] : []
  const note = envelope.note?.trim()
  if (note) {
    children.push(note)
  }
  const head = `- ${[...byline, `[[${postsNote}]]`].join(' ')}`
  const body = children.join('\n\n').replaceAll(/^(?=.)/gm, '  ')
  // A blank line under the byline, as the editor writes the item back: the
  // first save then changes nothing.
  return body === '' ? head : `${head}\n\n${body}`
}

/**
 * The words a `text` capture of a page quotes: the text the user selected,
 * else what the page holds (an article, a video's transcript), else the
 * page's own description. Best-effort: a network failure falls back to what
 * the envelope carried, so the save itself never waits on a fetch.
 */
async function capturedWords(envelope: CaptureEnvelope): Promise<string | null> {
  const selection = envelope.selection?.trim()
  if (selection) {
    return selection
  }
  try {
    const text = await fetchLinkText(envelope.url)
    if (text !== null) {
      return bounded(text.markdown)
    }
  } catch {
    // Offline, blocked, or a page with nothing readable: keep what we have.
  }
  return envelope.metaDescription?.trim() || null
}

/** The link itself in one of its looks (`text` draws as the card; its words come apart). */
function linkInLook(envelope: CaptureEnvelope, look: Exclude<CaptureLook, 'text'>): string {
  switch (look) {
    case 'link':
      return markdownLink(envelope.url, displayTitle(envelope))
    case 'card':
      return envelope.url
    case 'compact':
    case 'large':
      return formatEmbedBlock({
        kind: 'url',
        url: envelope.url,
        linkKind: linkKind(envelope.url),
        layout: look,
      })
    case 'embed':
      return `![](${envelope.url})`
  }
}

/**
 * The Markdown block one placed capture writes: the link in its look, then
 * the user's own note (the share sheet's "add a thought") as a paragraph.
 */
export async function placedCaptureBlock(
  envelope: CaptureEnvelope,
  generation: number,
): Promise<string> {
  const look = effectiveLook(envelope.url, envelope.look ?? 'card')
  const parts: string[] = []
  if (look === 'text') {
    if (xPostId(envelope.url) !== null) {
      // The card carries the user's note inside its own list item.
      return await postCard(envelope, generation)
    }
    parts.push(envelope.url)
    const words = await capturedWords(envelope)
    if (words !== null) {
      parts.push(quoted(words))
    }
  } else {
    parts.push(linkInLook(envelope, look))
  }
  const note = envelope.note?.trim()
  if (note) {
    parts.push(note)
  }
  return parts.join('\n\n')
}

/** The site a source note names under `source:`: the service for the ones Kore knows, else the host. */
export function sourceSite(url: string): string {
  if (xPostId(url) !== null) return 'X'
  const parsed = new URL(url)
  if (youtubeVideoId(parsed) !== null) return 'YouTube'
  return parsed.hostname.replace(/^www\./, '')
}

/** A published date as the page states it, kept to its day when it is an ISO timestamp. */
function publishedDay(published: string | null): string | undefined {
  if (published === null) return undefined
  return /^\d{4}-\d{2}-\d{2}/.exec(published)?.[0] ?? published
}

/**
 * The address a source note keeps: a YouTube video as its plain watch link,
 * whatever page it was shared from (`m.youtube.com/…&ra=m`, `youtu.be`), so
 * every note of the same video names it the same way. Any other link as shared.
 */
function canonicalSourceUrl(url: string): string {
  const videoId = youtubeVideoId(new URL(url))
  return videoId === null ? url : `https://www.youtube.com/watch?v=${videoId}`
}

/** The text a source note keeps, or `null` offline, for a page with none, or for an X post. */
async function sourceText(url: string): Promise<LinkText | null> {
  try {
    return await fetchLinkText(url)
  } catch {
    return null
  }
}

/**
 * A shared link saved as its own note in a folder, one note per source, the
 * way a clipper files it for a later ingest: what it is in the properties
 * (`url`, `source`, `author`, `published`, `captured`), then the link in its
 * look, the user's thought, and the whole content under its own section: an
 * article's text under Page Text, a video's transcript under Transcript (the
 * sections a pasted link's card keeps too). An X post is its Markdown card.
 * Offline the note keeps the link alone; the save never waits on the page.
 */
export async function sourceNoteSource(
  envelope: CaptureEnvelope,
  title: string,
  generation: number,
): Promise<string> {
  const look = effectiveLook(envelope.url, envelope.look ?? 'card')
  const isPost = xPostId(envelope.url) !== null
  const text = isPost ? null : await sourceText(envelope.url)
  const url = canonicalSourceUrl(envelope.url)
  const parts: string[] = []
  if (isPost && look === 'text') {
    parts.push(await postCard(envelope, generation))
  } else {
    parts.push(linkInLook({ ...envelope, url }, look === 'text' ? 'card' : look))
    const selection = envelope.selection?.trim()
    if (selection) {
      parts.push(quoted(selection))
    }
    const note = envelope.note?.trim()
    if (note) {
      parts.push(note)
    }
  }
  if (text !== null) {
    const heading = text.kind === 'transcript' ? TRANSCRIPT_HEADING : PAGE_TEXT_HEADING
    parts.push(`## ${heading}`, text.markdown.trim())
  }
  const author = text?.author ?? (isPost ? `@${urlHandle(envelope.url) ?? ''}` : null)
  return upsertFrontmatter(`# ${title.trim()}\n\n${parts.join('\n\n')}\n`, {
    id: newNoteId(),
    url,
    source: sourceSite(envelope.url),
    author: author === '@' ? undefined : (author ?? undefined),
    published: publishedDay(text?.published ?? null),
    captured: captureLocalDate(new Date(envelope.capturedAt)),
  })
}

/** A graph-relative folder the drain may create a note in, or `null` for the vault's default. */
function safeFolder(folder: string): string | null {
  const trimmed = folder.trim().replaceAll(/^\/+|\/+$/g, '')
  if (trimmed === '') {
    return ''
  }
  return isSafeVisibleGraphPath(trimmed) ? trimmed : null
}

/** What one placed capture did. */
export interface PlacedCaptureOutcome {
  /** The note the link was written into. */
  readonly path: string
  /** The destination already held this link, so nothing was written. */
  readonly duplicate: boolean
}

/** Where a capture lands in today's daily note. */
export type DailySpot =
  /** At the end of the daily's Links section, which it creates when missing. */
  | 'links'
  /** In the daily's own body, above its Links section (photos, PDFs). */
  | 'body'

/** One block to write where the share sheet's "Where" choice says. */
export interface Placement {
  readonly destination: CaptureDestination | undefined
  /** When the share happened: decides which daily note is "today". */
  readonly capturedAt: string
  /** What a new note is named when its destination carries no title of its own. */
  readonly title: string
  readonly dailySpot: DailySpot
  /** Text whose presence means the destination already holds this capture (a URL). */
  readonly identity?: string
  /** The block itself, built only once the capture is known to be written. */
  readonly block: () => Promise<string>
  /**
   * The whole source of a new note, for a capture that is a note of its own
   * there (a shared link: {@link sourceNoteSource}); else a new note is its
   * title over {@link block}.
   */
  readonly newNote?: (title: string) => Promise<string>
}

function writeIntoDaily(
  source: string,
  block: string,
  spot: DailySpot,
  linksTitle: string,
): string {
  return spot === 'links'
    ? appendBlockUnderBacklinkedHeading(source, linksTitle, block, [LINKS_NOTE_TITLE])
    : insertBlockBeforeBacklinkedHeading(source, [linksTitle, LINKS_NOTE_TITLE], block)
}

/**
 * Write one block into its destination. Today's daily note gets it in its
 * {@link DailySpot}; an existing note at its end; a new note is created with
 * it (and today's daily links to the new note, in the same spot). A
 * destination note that no longer exists falls back to the daily note. A
 * destination that already holds the capture's identity is left untouched.
 */
export async function placeCapture(
  placement: Placement,
  generation: number,
): Promise<PlacedCaptureOutcome> {
  const destination = placement.destination ?? { kind: 'daily' }
  const daily = dailyPath(captureLocalDate(new Date(placement.capturedAt)))
  const holds = (source: string): boolean =>
    placement.identity !== undefined && source.includes(placement.identity)

  if (destination.kind === 'note' && isNotePath(destination.path)) {
    const source = await readNoteUnlessMissing(destination.path, generation)
    if (source !== null) {
      if (holds(source)) {
        return { path: destination.path, duplicate: true }
      }
      await writeNote(destination.path, appendBlock(source, await placement.block()), generation)
      return { path: destination.path, duplicate: false }
    }
  }

  // Only the Links spot needs the category note; a photo must not create it
  // as a side effect.
  const linksTitle =
    placement.dailySpot === 'links'
      ? await ensureBacklinkTarget(LINKS_NOTE_TITLE, generation)
      : LINKS_NOTE_TITLE
  const dailySource = await localNoteSource(daily, generation)

  if (destination.kind === 'new') {
    const title = wikiLinkSafe(destination.title) || placement.title
    const path = await createNoteWithSource(
      title,
      placement.newNote === undefined
        ? newNoteSource(title, await placement.block())
        : await placement.newNote(title),
      generation,
      safeFolder(destination.folder),
    )
    const reference = `[[${noteFileStem(path)}|${title}]]`
    await writeNote(
      daily,
      writeIntoDaily(dailySource, reference, placement.dailySpot, linksTitle),
      generation,
    )
    return { path, duplicate: false }
  }

  if (holds(dailySource)) {
    return { path: daily, duplicate: true }
  }
  await writeNote(
    daily,
    writeIntoDaily(dailySource, await placement.block(), placement.dailySpot, linksTitle),
    generation,
  )
  return { path: daily, duplicate: false }
}

/**
 * Write one shared link where the share sheet said: in the daily, under its
 * Links section, posts included; in a note; or as a note of its own in a
 * folder ({@link sourceNoteSource}).
 */
export async function drainPlacedCapture(
  envelope: CaptureEnvelope,
  generation: number,
): Promise<PlacedCaptureOutcome> {
  return await placeCapture(
    {
      destination: envelope.destination,
      capturedAt: envelope.capturedAt,
      title: displayTitle(envelope),
      dailySpot: 'links',
      identity: envelope.url,
      block: async () => await placedCaptureBlock(envelope, generation),
      newNote: async (title) => await sourceNoteSource(envelope, title, generation),
    },
    generation,
  )
}
