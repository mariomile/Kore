import type { Mark, Node as ProseMirrorNode } from '@prosekit/pm/model'
import { isWebUrl } from './open-external-link'

/**
 * Reading a link out of Meowdown's inline marks. Meowdown keeps the Markdown
 * as text and marks it: every character of one link shares an `mdPack` mark
 * (its key says the link's shape), the label's characters carry
 * `mdLinkText` with the href, and syntax characters (`[`, `](url)`, `<`)
 * carry `mdMark`.
 */

/** The pack keys of a web link, by the look it draws as (see `link-look`). */
export const LINK_PACK_LOOKS = {
  'link-inline': 'mention',
  'link-reference': 'mention',
  'link-angle': 'plain',
  'link-bare': 'plain',
} as const

export type LinkPackKey = keyof typeof LINK_PACK_LOOKS

/** CommonMark: a backslash before any ASCII punctuation escapes it. */
const MARKDOWN_ESCAPE = /\\([!"#$%&'()*+,\-./:;<=>?@[\\\]^_`{|}~])/g

function isLinkPackKey(key: unknown): key is LinkPackKey {
  return typeof key === 'string' && Object.hasOwn(LINK_PACK_LOOKS, key)
}

/** The link pack mark a character carries, or undefined. */
export function linkPackOf(marks: readonly Mark[]): Mark | undefined {
  return marks.find((mark) => mark.type.name === 'mdPack' && isLinkPackKey(mark.attrs.key))
}

/** The pack's key (its shape). */
export function linkPackKey(pack: Mark): LinkPackKey | null {
  const key: unknown = pack.attrs.key
  return isLinkPackKey(key) ? key : null
}

/**
 * The web address and the label words one character run of a link adds:
 * the href of a label run (`null` for any other run or a non-web link), and
 * its text unless it is syntax.
 */
export function linkLabelPart(child: ProseMirrorNode): { href: string; words: string } | null {
  const label = child.marks.find((mark) => mark.type.name === 'mdLinkText')
  const href: unknown = label?.attrs.href
  if (typeof href !== 'string' || !isWebUrl(href)) {
    return null
  }
  const syntax = child.marks.some((mark) => mark.type.name === 'mdMark')
  // A backslash escape (`\[`) reads as the character it escapes.
  const words = syntax ? '' : (child.text ?? '').replaceAll(MARKDOWN_ESCAPE, '$1')
  return { href, words }
}
