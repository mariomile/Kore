import { wikiNoteReference } from '../graph/note-reference'
import { foldGraphPath } from '../graph/paths'
import { parseNote } from './extract'
import { foldKey } from './keys'
import type { WikiLink } from './model'

const MARKDOWN_EXTENSION_RE = /\.md$/i

/**
 * The source-level half of a retitle (Plan 07b): given one note that links to a
 * renamed subject, rewrite the links that addressed it. Pure and position-based
 * like the rest of `edit.ts` — deciding *which* targets belong to the subject
 * needs the index, and lives in `indexing/rename.ts`.
 */

export interface Splice {
  from: number
  to: number
  text: string
}

/** Apply non-overlapping splices, right-to-left so earlier offsets stay valid. */
export function applySplices(source: string, splices: readonly Splice[]): string {
  let result = source
  for (const splice of [...splices].sort((a, b) => b.from - a.from)) {
    result = result.slice(0, splice.from) + splice.text + result.slice(splice.to)
  }
  return result
}

/**
 * The folded note name a wiki target addresses, `#heading`/`#^block` fragment
 * and `.md` extension shed: `Plan#Goals`, `plan.md` and `Plan` are one key.
 * The same reduction the index stores as a link's `targetKey`
 * ({@link wikiNoteReference}), so a retitle matches exactly the links the
 * index reported. A target with no name reading folds as written.
 */
export function wikiTargetNameKey(target: string): string {
  const reference = wikiNoteReference(target)
  return reference?.kind === 'key' || reference?.kind === 'pathOrKey'
    ? reference.key
    : foldKey(target)
}

/**
 * What a repointed target keeps of its old spelling: an explicit `.md`
 * extension (once, where `to` spells its own) and the `#fragment`, byte for
 * byte, so `[[Old.md#Goals]]` becomes `[[New.md#Goals]]` the way Obsidian
 * rewrites it. So does the backslash of a table cell's `\|`.
 */
function repointedTarget(targetRaw: string, to: string): string {
  const hash = targetRaw.indexOf('#')
  const bar = targetRaw.endsWith('\\') ? '\\' : ''
  const name = (hash === -1 ? targetRaw : targetRaw.slice(0, hash)).replace(/\\$/, '').trimEnd()
  const extension = MARKDOWN_EXTENSION_RE.test(name) && !to.endsWith('.md') ? name.slice(-3) : ''
  return `${to}${extension}${hash === -1 ? bar : targetRaw.slice(hash)}`
}

/** What one link says next; a half left out keeps its own bytes. */
export interface WikiLinkRespelling {
  /** The note it names, without `#fragment`. */
  to?: string
  display?: string
}

/**
 * Rewrite the wiki links of one source that `respell` answers for. Which ones,
 * and that the new target can be written, is the caller's to decide.
 * Byte-preserving: a link that says the same after is not re-serialized.
 */
export function respellWikiLinks(
  source: string,
  respell: (link: WikiLink) => WikiLinkRespelling | null,
): string {
  const splices: Splice[] = []
  for (const link of parseNote({ path: '', source }).wikiLinks) {
    const next = respell(link)
    if (next === null) {
      continue
    }
    // The parser's own span math (`readWikiLink`): `[[` + inner + `]]`.
    const inner = source.slice(link.from + 2, link.to - 2)
    const pipe = inner.indexOf('|')
    const targetRaw = pipe === -1 ? inner : inner.slice(0, pipe)
    const target = next.to === undefined ? targetRaw : repointedTarget(targetRaw, next.to)
    // A bare `[[target]]` has no display, so it never gains one.
    const nextInner = pipe === -1 ? target : `${target}|${next.display ?? inner.slice(pipe + 1)}`
    if (nextInner !== inner) {
      splices.push({ from: link.from, to: link.to, text: `[[${nextInner}]]` })
    }
  }
  return applySplices(source, splices)
}

/** Which links one source's retitle touches, and how. The caller decides each. */
export interface WikiLinkRetitleOptions {
  /**
   * Repoint every link whose folded target equals `fromKey`, or `null` to leave
   * every target where it is (the old title belongs to another note now, or the
   * new one is not an address the subject has been proven to own).
   */
  repoint: { fromKey: string; to: string } | null
  /**
   * Replace a pipe display that still *exactly* mirrors `from`, or `null` to
   * leave every display alone. Exactness is the whole policy: a label the user
   * wrote (`[[stable-address|Mum]]`) is not derived text. Proving `to` is
   * writable belongs to the caller (`isWikiLinkSafeText`).
   */
  display: { from: string; to: string } | null
  /**
   * Folded target keys already proven to address the subject. Only these links
   * sync their display, so a stable target another note has since claimed keeps
   * its label.
   */
  subjectTargetKeys: ReadonlySet<string>
}

/**
 * Rewrite one source's wiki links for a subject's retitle: repoint the links
 * that addressed it by its old title, and refresh the pipe displays that still
 * mirror that title. Byte-preserving: a link whose target and display both
 * survive is not re-serialized, and the surviving half of a rewritten link
 * keeps its original bytes, escapes and padding included.
 */
export function retitleWikiLinks(source: string, options: WikiLinkRetitleOptions): string {
  const { repoint, display, subjectTargetKeys } = options
  // `[[…]]` has no escaping, so a target can't contain the bracket/pipe/newline
  // characters that delimit the syntax — writing one would corrupt the link.
  if (repoint !== null && /[[\]|\r\n]/.test(repoint.to)) {
    throw new Error(`invalid wiki-link target (cannot contain [ ] | or a newline): ${repoint.to}`)
  }
  return respellWikiLinks(source, (link) => {
    const targetKey = wikiTargetNameKey(link.target)
    const isRepointed = repoint !== null && targetKey === repoint.fromKey
    const mirrors =
      display !== null && subjectTargetKeys.has(targetKey) && link.alias === display.from
    return {
      ...(isRepointed ? { to: repoint.to } : {}),
      ...(mirrors ? { display: display.to } : {}),
    }
  })
}

/** How one source's path links move with a renamed file. */
export interface PathWikiLinkRepointOptions {
  /** Folded vault path the moved file answered to (`foldGraphPath`). */
  fromPathKey: string
  /** The new target text, the destination path without `.md`. */
  to: string
}

/**
 * Repoint every wiki link that names the moved file by vault path
 * (`[[notes/plan-2]]`), keeping pipe displays, an explicit `.md` and
 * `#fragments` byte-for-byte.
 * Which link addresses the file is decided with the same reduction the index
 * projection uses ({@link wikiNoteReference}), so a same-stem link in another
 * folder is never touched. Markdown hrefs stay as written: Kore never
 * emits them, and rewriting other tools' files is not this pipeline's job.
 */
export function repointPathWikiLinks(source: string, options: PathWikiLinkRepointOptions): string {
  const { fromPathKey, to } = options
  // The written target must survive the round trip through the same
  // reduction every reader applies: a `#` would re-open fragment syntax, a
  // backslash or loose slash segment would turn the path into a *name*, and
  // enumerating bad characters can never prove the opposite direction.
  const reduced = wikiNoteReference(to)
  if ((reduced?.kind !== 'path' && reduced?.kind !== 'pathOrKey') || reduced.path !== `${to}.md`) {
    throw new Error(`invalid wiki-link path target: ${to}`)
  }
  return respellWikiLinks(source, ({ target }) => {
    const reference = wikiNoteReference(target)
    const isPath = reference?.kind === 'path' || reference?.kind === 'pathOrKey'
    return isPath && foldGraphPath(reference.path) === fromPathKey ? { to } : null
  })
}
