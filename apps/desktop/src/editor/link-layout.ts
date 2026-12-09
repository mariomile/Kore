import { isBlockLook, linkLookMarkdown, parseEmbedFenceBody, type LinkLook } from '@kore/core'
import type { Mark, Node as ProseMirrorNode } from '@prosekit/pm/model'
import { TextSelection, type Transaction } from '@prosekit/pm/state'
import type { EditorView } from '@prosekit/pm/view'
import { paragraphCardUrl } from './link-card-plugin'
import { requestLinkLayout } from './link-card-dom'
import { LINK_PACK_LOOKS, linkLabelPart, linkPackKey, linkPackOf } from './link-pack'
import { isWebUrl } from './open-external-link'

/**
 * Switching how a link draws, as Markdown edits (the four looks and their
 * shapes are `@kore/core`'s `link-look`). A link is found from the element
 * the reader pressed, wherever it is drawn: a Mention pill or a plain link in
 * a line, a card in front of its URL, a Preview embed, or an embed fence.
 */

/** Where a link's Markdown sits. */
export type LinkSource =
  /** An ` ```embed ` fence; `pos` is before its opening token. */
  | { readonly kind: 'fence'; readonly pos: number }
  /** Characters inside one textblock: a link, a bare URL line, an image embed. */
  | { readonly kind: 'text'; readonly from: number; readonly to: number }

/** One link the reader pressed, and how it draws now. */
export interface LinkSite {
  readonly url: string
  /** The link's own words or its page's title, when known: a Mention's name. */
  readonly title: string | null
  readonly look: LinkLook
  readonly source: LinkSource
  /** False in a heading or a table cell, where a card or preview has no room. */
  readonly canBlock: boolean
}

const IMAGE_MARK = 'mdImage'

/**
 * The stretch of `parent` (starting at document position `start`) around
 * `offset` carrying a mark equal to the one `pick` chooses there, as
 * document positions; null when no child there carries one.
 */
function markRangeAt(
  parent: ProseMirrorNode,
  start: number,
  offset: number,
  pick: (marks: readonly Mark[]) => Mark | undefined,
): { from: number; to: number; mark: Mark } | null {
  const children: { node: ProseMirrorNode; offset: number }[] = []
  parent.forEach((node, childOffset) => {
    children.push({ node, offset: childOffset })
  })
  const index = children.findIndex(
    (child) => offset >= child.offset && offset < child.offset + child.node.nodeSize,
  )
  const hit = children[index]
  const mark = hit === undefined ? undefined : pick(hit.node.marks)
  if (hit === undefined || mark === undefined) {
    return null
  }
  let first = index
  let last = index
  while (first > 0 && children[first - 1]?.node.marks.some((other) => other.eq(mark)) === true) {
    first -= 1
  }
  while (
    last < children.length - 1 &&
    children[last + 1]?.node.marks.some((other) => other.eq(mark)) === true
  ) {
    last += 1
  }
  const head = children[first]
  const tail = children[last]
  if (head === undefined || tail === undefined) {
    return null
  }
  return { from: start + head.offset, to: start + tail.offset + tail.node.nodeSize, mark }
}

/** Whether a textblock may become a card or a preview line. */
function holdsBlocks(block: ProseMirrorNode): boolean {
  return block.type.name === 'paragraph'
}

/** The document position of `node`, or null when it is not in the document. */
function domPos(view: EditorView, node: Node): number | null {
  try {
    return view.posAtDOM(node, 0)
  } catch {
    return null
  }
}

function textblockAt(view: EditorView, pos: number) {
  const $pos = view.state.doc.resolve(pos)
  return $pos.parent.isTextblock ? $pos : null
}

/**
 * A link drawn in a line: a plain link, or a Mention pill (a widget at the
 * start of its link, whose characters are hidden behind it).
 */
function inlineSite(view: EditorView, element: Element): LinkSite | null {
  const pos = domPos(view, element)
  return pos === null ? null : inlineSiteAt(view, pos)
}

/** The link whose characters include the one at `pos`. */
function inlineSiteAt(view: EditorView, pos: number): LinkSite | null {
  const $pos = textblockAt(view, pos)
  if ($pos === null) {
    return null
  }
  const pack = markRangeAt($pos.parent, $pos.start(), $pos.parentOffset, linkPackOf)
  const key = pack === null ? null : linkPackKey(pack.mark)
  if (pack === null || key === null) {
    return null
  }
  let href: string | null = null
  let words = ''
  view.state.doc.nodesBetween(pack.from, pack.to, (child) => {
    const part = child.isText ? linkLabelPart(child) : null
    if (part !== null) {
      href = part.href
      words += part.words
    }
  })
  if (href === null) {
    return null
  }
  words = words.trim()
  // A link that reads as its own address draws as a plain link.
  const packLook = LINK_PACK_LOOKS[key]
  const look: LinkLook = packLook === 'mention' && words === href ? 'plain' : packLook
  return {
    url: href,
    title: look === 'mention' ? words : null,
    look,
    source: { kind: 'text', from: pack.from, to: pack.to },
    canBlock: holdsBlocks($pos.parent),
  }
}

/** An X post or YouTube video drawn by Meowdown from `![](url)`. */
function previewSite(view: EditorView, embed: Element): LinkSite | null {
  const content = embed.closest('.md-image-view')?.querySelector('.md-image-view-content')
  if (!(content instanceof HTMLElement)) {
    return null
  }
  const pos = domPos(view, content)
  const $pos = pos === null ? null : textblockAt(view, pos)
  if ($pos === null) {
    return null
  }
  const image = markRangeAt($pos.parent, $pos.start(), $pos.parentOffset, (marks) =>
    marks.find((mark) => mark.type.name === IMAGE_MARK),
  )
  const src: unknown = image?.mark.attrs.src
  if (image === null || typeof src !== 'string' || !isWebUrl(src)) {
    return null
  }
  return {
    url: src,
    title: null,
    look: 'preview',
    source: { kind: 'text', from: image.from, to: image.to },
    canBlock: holdsBlocks($pos.parent),
  }
}

/** An ` ```embed ` fence drawn as a card (or, with `layout: large`, a preview). */
function fenceSite(view: EditorView, custom: Element): LinkSite | null {
  const pre = custom.parentElement?.firstElementChild
  if (!(pre instanceof HTMLElement) || pre.localName !== 'pre') {
    return null
  }
  const pos = domPos(view, pre)
  const $inside = pos === null ? null : view.state.doc.resolve(pos)
  if ($inside === null || $inside.parent.type.name !== 'codeBlock') {
    return null
  }
  const block = parseEmbedFenceBody($inside.parent.textContent)
  if (block === null || block.kind !== 'url') {
    return null
  }
  const card = custom.querySelector<HTMLElement>('.kore-link-card')
  return {
    url: block.url,
    title: card?.dataset.title ?? null,
    look: block.layout === 'large' ? 'preview' : 'card',
    source: { kind: 'fence', pos: $inside.before() },
    canBlock: true,
  }
}

/** A card drawn in front of a bare URL line. */
function cardSite(view: EditorView, card: HTMLElement): LinkSite | null {
  const pos = domPos(view, card)
  const node = pos === null ? null : view.state.doc.nodeAt(pos)
  const url = node === null ? null : paragraphCardUrl(node)
  if (pos === null || node === null || url === null) {
    return null
  }
  return {
    url,
    title: card.dataset.title ?? null,
    look: 'card',
    source: { kind: 'text', from: pos + 1, to: pos + 1 + node.content.size },
    canBlock: true,
  }
}

/** Every element a link is drawn as: a fence card, a card, a preview, a pill, a link. */
const LINK_ELEMENTS =
  '[data-meowdown-code-block-custom], .kore-link-card, [data-post-embed], .kore-mention, a.md-link'

/**
 * The element a link is drawn as at `target` (what a menu for it anchors
 * on), or null. Only where something is drawn: whether it is a web link at
 * all is {@link linkSiteAt}'s answer.
 */
export function linkElementAt(target: Element): Element | null {
  return target.closest(LINK_ELEMENTS)
}

/** The link drawn at `target`, or null when it is not on one. */
export function linkSiteAt(view: EditorView, target: Element): LinkSite | null {
  const custom = target.closest('[data-meowdown-code-block-custom]')
  if (custom !== null) {
    return fenceSite(view, custom)
  }
  const card = target.closest('.kore-link-card')
  if (card instanceof HTMLElement) {
    return cardSite(view, card)
  }
  const embed = target.closest('[data-post-embed]')
  if (embed !== null) {
    return previewSite(view, embed)
  }
  const inline = target.closest('.kore-mention, a.md-link')
  return inline === null ? null : inlineSite(view, inline)
}

/**
 * Open the "Show link as" menu for the link drawn at `target` (a hold on
 * iPhone); false when `target` is not on one.
 */
export function requestLinkLayoutAt(view: EditorView, target: Element): boolean {
  const link = linkElementAt(target)
  if (link === null || linkSiteAt(view, link) === null) {
    return false
  }
  requestLinkLayout(link)
  return true
}

/**
 * Split the textblock around `from`–`to` so the link is the only thing on
 * its line (the words before and after it keep lines of their own), and
 * return where the link sits afterwards.
 */
function isolate(tr: Transaction, from: number, to: number): { from: number; to: number } {
  const $to = tr.doc.resolve(to)
  const tail = $to.parent.textBetween($to.parentOffset, $to.parent.content.size)
  if (tail.trim() !== '') {
    tr.delete(to, to + (tail.length - tail.trimStart().length))
    tr.split(to)
  }
  const $from = tr.doc.resolve(from)
  const head = $from.parent.textBetween(0, $from.parentOffset)
  if (head.trim() === '') {
    return { from, to }
  }
  const spaces = head.length - head.trimEnd().length
  tr.delete(from - spaces, from)
  tr.split(from - spaces)
  // Two tokens (the close of the first line, the open of the next) now sit
  // before the link.
  return { from: from - spaces + 2, to: to - spaces + 2 }
}

type InsertMarkdown = (markdown: string) => void

/**
 * Redraw `site` as `look`. `title` names a Mention. `insertMarkdown` is the
 * editor's own command (it parses Markdown into nodes), used for the one
 * shape a line cannot hold: a fence. Returns false when the link moved away
 * meanwhile, or when it cannot take a block look where it sits.
 */
export function applyLinkLook(
  view: EditorView,
  insertMarkdown: InsertMarkdown,
  site: LinkSite,
  look: LinkLook,
  title: string | null,
): boolean {
  if (isBlockLook(look) && !site.canBlock) {
    return false
  }
  const { state } = view
  const { schema } = state
  const paragraph = schema.nodes.paragraph
  if (paragraph === undefined) {
    return false
  }
  const tr = state.tr
  let from: number
  let to: number
  if (site.source.kind === 'fence') {
    const fence = state.doc.nodeAt(site.source.pos)
    if (fence === null || fence.type.name !== 'codeBlock') {
      return false
    }
    // The fence becomes its bare URL line first; every look starts from a line.
    tr.replaceWith(
      site.source.pos,
      site.source.pos + fence.nodeSize,
      paragraph.create(null, schema.text(site.url)),
    )
    from = site.source.pos + 1
    to = from + site.url.length
  } else {
    ;({ from, to } = site.source)
    if (to > state.doc.content.size || !state.doc.textBetween(from, to).includes(site.url)) {
      return false
    }
  }
  const markdown = linkLookMarkdown(site.url, title, look)
  if (!isBlockLook(look)) {
    view.dispatch(tr.insertText(markdown, from, to))
    return true
  }
  ;({ from, to } = isolate(tr, from, to))
  const $line = tr.doc.resolve(from)
  if (!markdown.includes('\n')) {
    view.dispatch(tr.insertText(markdown, $line.start(), $line.end()))
    return true
  }
  // Swap the line for an empty paragraph with the caret in it, then let the
  // editor parse the fence there: selecting the line itself would insert the
  // fence inside it.
  const before = $line.before()
  tr.replaceWith(before, $line.after(), paragraph.create())
  tr.setSelection(TextSelection.create(tr.doc, before + 1))
  view.dispatch(tr)
  insertMarkdown(markdown)
  return true
}
