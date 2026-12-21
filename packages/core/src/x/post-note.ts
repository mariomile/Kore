import { ulid } from 'ulidx'
import {
  defaultNoteShape,
  shapeNoteBody,
  shapeNoteProperties,
  shapeTypeColumns,
  type NoteShape,
  type NoteShapeSpec,
} from '../connectors/note-shape'
import { upsertFrontmatter } from '../markdown/frontmatter'
import { TAG_DEFINITION_MARKER, tagDefinitionPath } from '../tags/tag-type'

/**
 * The X type: one note per X post in `Input/X`, typed `#X`, so the folder is
 * the type's table. The bookmark sync (Kore Cloud) and the share sheet write
 * the same note, built here, and the type page that gives the table its
 * columns (Mario, 2026-12-20/21). Names are Italian, as he approved them.
 */

/** The type's tag, written on every post note. */
export const X_TYPE_TAG = 'X'

/** The folder every X post note lives in, and the type's own folder. */
export const X_POSTS_FOLDER = 'Input/X'

/** The section under the card that is the user's own. */
export const X_OWN_NOTES_HEADING = 'Le mie note'

/**
 * What an X note offers to shape: the type's columns as properties, the card
 * and the user's own section as the body. The defaults are the notes the
 * share sheet and the bookmark sync wrote before there was a choice.
 */
export const X_NOTE_SHAPE: NoteShapeSpec = {
  idKey: 'id',
  properties: [
    { key: 'url', label: 'URL' },
    { key: 'author', label: 'Author' },
    { key: 'handle', label: 'Handle' },
    { key: 'published', label: 'Published' },
    { key: 'raccolta', label: 'Folder on X' },
    { key: 'source', label: 'Saved from' },
    { key: 'captured', label: 'Saved on' },
  ],
  sections: [
    { id: 'card', label: 'Post', on: true },
    { id: 'own_notes', label: 'My notes', on: true },
  ],
}

/** How a note looks beyond its content: the user's connector settings. */
export interface XPostNoteLook {
  /** The tags it carries, the type first. */
  readonly tags: readonly string[]
  readonly shape: NoteShape
}

const DEFAULT_LOOK: XPostNoteLook = { tags: [X_TYPE_TAG], shape: defaultNoteShape(X_NOTE_SHAPE) }

/** How a post reached the vault: a bookmark on X, or the share sheet. */
export type XPostOrigin = 'bookmark' | 'share'

/** At most this many characters of the post's words go in a title. */
const TITLE_WORDS_CHARS = 48

/** Characters a file name or a wiki link cannot hold, dropped from a title. */
const UNSAFE_TITLE_CHARS = /[\\/:*?"<>|#^[\]]/g

/** The post's first words, plain: links and markup out, cut at a word. */
export function firstWords(words: string): string {
  const plain = words
    .replaceAll(/!\[[^\]]*\]\([^)]*\)/g, ' ')
    .replaceAll(/\[([^\]]*)\]\([^)]*\)/g, '$1')
    .replaceAll(/https?:\/\/\S+/g, ' ')
    .replaceAll(/[*_`~>]/g, '')
    .replaceAll(UNSAFE_TITLE_CHARS, ' ')
    .replaceAll(/\s+/g, ' ')
    .trim()
  if (plain.length <= TITLE_WORDS_CHARS) {
    return plain.replace(/[\s.,;!?…-]+$/, '')
  }
  const cut = plain.slice(0, TITLE_WORDS_CHARS + 1)
  const space = cut.lastIndexOf(' ')
  return (space > 12 ? cut.slice(0, space) : cut.slice(0, TITLE_WORDS_CHARS)).replace(
    /[\s.,;!?…-]+$/,
    '',
  )
}

/**
 * A post note's title: who wrote it and its first words ("Andrej Karpathy,
 * There's a new kind of coding"), or who and the day for a post with no
 * words. Two posts that would share a title tell themselves apart with
 * {@link datedXPostTitle}.
 */
export function xPostTitle(
  name: string,
  handle: string,
  words: string,
  day: string | null,
): string {
  const who =
    name.replaceAll(UNSAFE_TITLE_CHARS, ' ').replaceAll(/\s+/g, ' ').trim() || `@${handle}`
  const what = firstWords(words)
  if (what !== '') {
    return `${who}, ${what}`
  }
  return day === null ? who : `${who}, ${day}`
}

/** The title with the post's day, for the second post that would share one. */
export function datedXPostTitle(title: string, day: string): string {
  return `${title} (${day})`
}

/**
 * The titles to try for a post, in order: the title, then with the post's
 * day, then with its id, which no other post shares, so a free one is
 * always found.
 */
export function xPostTitles(title: string, day: string | null, id: string): string[] {
  return [title, ...(day === null ? [] : [datedXPostTitle(title, day)]), `${title} (${id})`]
}

/** What a post note says about its post, beside the card. */
export interface XPostNoteInput {
  title: string
  /** The card ({@link import('./post-card').xPostCard}). */
  card: string
  url: string
  name: string
  handle: string
  /** `YYYY-MM-DD` the post was written, or null. */
  published: string | null
  /** The bookmark folder the post sits in on X, or null. */
  collection: string | null
  origin: XPostOrigin
  /** `YYYY-MM-DD` it reached the vault, in the user's time zone. */
  captured: string
}

/**
 * The note's source: the properties the X type shows as columns, the H1, the
 * card, and an empty section for the user's own notes, as `look` shapes them.
 */
export function xPostNoteSource(input: XPostNoteInput, look: XPostNoteLook = DEFAULT_LOOK): string {
  const sections = shapeNoteBody(look.shape, {
    card: input.card,
    own_notes: `## ${X_OWN_NOTES_HEADING}`,
  })
  const body = `# ${input.title}\n${sections === '' ? '' : `\n${sections}\n`}`
  return upsertFrontmatter(body, {
    id: ulid().toLowerCase(),
    tags: [...look.tags],
    ...shapeNoteProperties(X_NOTE_SHAPE, look.shape, {
      url: input.url,
      author: input.name.trim() || `@${input.handle}`,
      handle: `@${input.handle}`,
      published: input.published ?? undefined,
      raccolta: input.collection ?? undefined,
      source: input.origin,
      captured: input.captured,
    }),
  })
}

/** Where the X type's page lives. */
export const X_TYPE_PATH = tagDefinitionPath(X_TYPE_TAG)

/**
 * The X type's page: its columns, its folder and a table newest first. Written
 * once, when it is missing; the user's own edits to it are never replaced.
 */
export function xTypePageSource(
  type: string = X_TYPE_TAG,
  folder: string = X_POSTS_FOLDER,
  shape: NoteShape = DEFAULT_LOOK.shape,
): string {
  const frontmatter = upsertFrontmatter('', {
    ...TAG_DEFINITION_MARKER,
    properties: shapeTypeColumns(shape, [
      { name: 'Autore', key: 'author', type: 'text' },
      { name: 'Handle', key: 'handle', type: 'text' },
      { name: 'Pubblicato', key: 'published', type: 'date' },
      { name: 'Raccolta', key: 'raccolta', type: 'select' },
      { name: 'Link', key: 'url', type: 'url' },
      { name: 'Origine', key: 'source', type: 'select', options: ['bookmark', 'share'] },
      { name: 'Salvato', key: 'captured', type: 'date' },
    ]),
    views: [
      {
        id: '6f0e2b9c-4d1a-4c8e-9b7f-1a2d3c4e5f60',
        name: 'Tabella',
        view: 'table',
        sorts: shapeTypeColumns(shape, [{ key: 'captured', direction: 'desc' }]),
      },
    ],
    ...(folder === '' ? {} : { folder }),
  })
  return `${frontmatter}# ${type}\n\nUna nota per ogni post di X: i tuoi bookmark (Kore Cloud li porta qui ogni 15 minuti) e i post che condividi a Kore. La card è il post; i tuoi pensieri vanno sotto Le mie note.\n`
}

/** The daily section a saved post's line goes under, as the share sheet places links. */
export const X_DAILY_SECTION = 'Links'

/** The line today's daily gets for a post saved that day: the note, not a copy. */
export function xDailyLine(title: string): string {
  return `- 𝕏 [[${title}]]`
}
