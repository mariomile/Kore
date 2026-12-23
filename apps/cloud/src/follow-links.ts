import { wikiNoteReference } from '@kore/core/graph/note-reference'
import { foldGraphPath } from '@kore/core/graph/paths'
import { foldKey } from '@kore/core/markdown/keys'
import { respellWikiLinks } from '@kore/core/markdown/retitle'
import { type NameClaim, RANK_FILE_NAME } from './link-names'
import type { NoteStore, StoredNote } from './store'

/** How the links to a note follow it to another path. */
export interface LinkMove {
  /** The old path without `.md`, as links spell it, and what they say next. */
  path: { from: string; to: string }
  /** Null when links by the file's name stay right, or never meant this note. */
  name: NameChange | null
}

/** How links by the file's name follow a move that changes it. */
interface NameChange {
  from: string
  to: string
  /** The words of a `[[from|from]]` link. */
  display: string
  /** Another note `[[from]]` may mean as well, so those links stay as they are. */
  sharedWith: string | null
}

const withoutExtension = (path: string): string => path.replace(/\.md$/, '')
const stemOf = (path: string): string => withoutExtension(path).replace(/^.*\//, '')

/** `path` as an exact link: plain, else with its `.md` (`Dr. Who.md`), else from the root (`/Plan`). */
function pathSpelling(path: string): string | null {
  const plain = withoutExtension(path)
  return (
    [plain, path, `/${plain}`, `/${path}`].find((spelled) => {
      const reference = wikiNoteReference(spelled)
      const isPath = reference?.kind === 'path' || reference?.kind === 'pathOrKey'
      return isPath && reference.path === path && !/[[\]|\r\n]/.test(spelled)
    }) ?? null
  )
}

/** Whether `[[name]]` reads back as that name, whole. */
function isLinkName(name: string): boolean {
  const reference = wikiNoteReference(name)
  return reference?.kind === 'key' && reference.key === foldKey(name) && !/[[\]|\r\n]/.test(name)
}

/**
 * Decide how the links to `note` follow it to `to`, by who has the old name
 * and the new one. Null when no link could spell `to`.
 */
export async function planLinkMove(
  store: NoteStore,
  note: StoredNote,
  to: string,
): Promise<LinkMove | null> {
  const exact = pathSpelling(to)
  if (exact === null) {
    return null
  }
  const from = stemOf(note.path)
  const next = stemOf(to)
  const keepsName = foldKey(from) === foldKey(next)
  const isAnother = ({ path }: NameClaim): boolean => path !== note.path
  // Only a new name, and a path at the vault's top, need to know who has it.
  const isNameFree =
    (!keepsName || !to.includes('/')) &&
    isLinkName(next) &&
    !(await store.claims(next)).some(isAnother)
  const path = {
    from: withoutExtension(note.path),
    to: isNameFree && !to.includes('/') ? next : exact,
  }
  if (keepsName) {
    return { path, name: null }
  }
  const claims = await store.claims(from)
  const strongest = Math.min(...claims.map(({ rank }) => rank))
  const meant = claims.filter(({ rank }) => rank === strongest)
  // A `plan.md` titled `Plan`, or with that alias, keeps its links by it.
  const staysNamed =
    note.title !== from && claims.some((claim) => !isAnother(claim) && claim.rank < RANK_FILE_NAME)
  if (staysNamed || meant.every(isAnother)) {
    return { path, name: null }
  }
  return {
    path,
    name: {
      from,
      to: isNameFree ? next : exact,
      display: next,
      sharedWith: meant.find(isAnother)?.path ?? null,
    },
  }
}

export interface FollowedLinks {
  source: string
  /** Why links in it still lead nowhere, or may; null when all followed. */
  left: string | null
}

/** `source` with its links to the moved note following it. */
export function followLinks(source: string, { path, name }: LinkMove): FollowedLinks {
  const fromPathKey = foldGraphPath(`${path.from}.md`)
  let left: string | null = null
  const text = respellWikiLinks(source, (link) => {
    const reference = wikiNoteReference(link.target)
    const isPath = reference?.kind === 'path' || reference?.kind === 'pathOrKey'
    const isByPath = isPath && foldGraphPath(reference.path) === fromPathKey
    const isByName = reference?.kind === 'key' && reference.key === foldKey(name?.from ?? '')
    if (!isByPath && !isByName) {
      return null
    }
    if (isByName && name !== null && name.sharedWith !== null) {
      left = `[[${name.from}]] may mean "${name.sharedWith}", so it was left as it is`
      return null
    }
    const to = isByName && name !== null ? name.to : path.to
    if (link.relation !== undefined && endsQuotes(source, link.from, to)) {
      left = `"${to}" holds the quote its property is written in, so [[${link.target}]] was left as it is`
      return null
    }
    const mirrors = isByName && name !== null && link.alias === name.from
    return mirrors ? { to, display: name.display } : { to }
  })
  return { source: text, left }
}

/**
 * Whether `to` may close the YAML quotes the link at `at` is written in: it
 * holds a quote the line has before the link too.
 */
function endsQuotes(source: string, at: number, to: string): boolean {
  const line = source.slice(source.lastIndexOf('\n', at) + 1, at)
  return ['"', "'"].some((quote) => to.includes(quote) && line.includes(quote))
}
