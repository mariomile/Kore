import { getLinkUnitAt } from '@meowdown/core'
import { foldKey, wikiLinkSafe } from '@kore/core'
import type { Node as ProseMirrorNode } from '@prosekit/pm/model'
import type { EditorState } from '@prosekit/pm/state'
import { TextSelection } from '@prosekit/pm/state'
import type { EditorView } from '@prosekit/pm/view'
import { isTouchEditorSurface } from '@/lib/platform-surface'

/**
 * Link the selected text (Craft's "select, then Link"): the range a link
 * would wrap, the Markdown a picked note or URL turns it into, and who opens
 * the picker for an editor. The picker UI is `link-picker.tsx`; the Mac
 * bubble, ⌘K and the iPhone toolbar's link button all open it through here.
 */

/** A block whose text can carry a link: prose, not code. */
function isLinkableText(block: ProseMirrorNode): boolean {
  return block.isTextblock && block.type.spec.code !== true
}

/** The selected run of text a link would wrap. */
export interface SelectionLinkRange {
  readonly from: number
  readonly to: number
  /** The selected text, as the link's visible label. */
  readonly text: string
}

/**
 * The range a new link wraps: a non-empty text selection inside one non-code
 * textblock, trimmed of surrounding whitespace (meowdown's `insertLink`
 * rule). Null for anything else, and for a selection inside an existing link
 * (⌘K there edits that link, meowdown's job).
 */
export function selectionLinkRange(state: EditorState): SelectionLinkRange | null {
  const { selection } = state
  const { $from, $to, empty } = selection
  if (empty || !(selection instanceof TextSelection) || !$from.sameParent($to)) {
    return null
  }
  if (!isLinkableText($from.parent)) {
    return null
  }
  if (getLinkUnitAt(state, selection.from) !== undefined) {
    return null
  }
  const raw = state.doc.textBetween(selection.from, selection.to)
  const leading = raw.length - raw.trimStart().length
  const text = raw.trim()
  if (text === '') {
    return null
  }
  const from = selection.from + leading
  return { from, to: from + text.length, text }
}

/**
 * The wikilink that puts `text` on a picked note: `[[target|text]]`, or just
 * `[[target]]` when the text already reads as the note's name. `insertText`
 * is the suggestion's verified address, whose own display part (if any) the
 * selected text replaces. Characters a wikilink cannot hold are dropped from
 * the label, never from the target.
 */
export function wikiLinkForSelection(insertText: string, text: string): string {
  const target = insertText.split('|', 1)[0] ?? insertText
  const label = wikiLinkSafe(text.replaceAll('\\', ' ')).trim()
  const display = insertText.includes('|') ? insertText.slice(target.length + 1) : target
  if (label === '' || foldKey(label) === foldKey(display) || foldKey(label) === foldKey(target)) {
    return `[[${insertText}]]`
  }
  return `[[${target}|${label}]]`
}

/**
 * The web address a picker query names, or null when it reads as a search:
 * one word with a scheme (`https:`, `mailto:`), a `www.` prefix or a dotted
 * domain. Spaces always mean a search.
 */
export function urlFromQuery(query: string): string | null {
  const value = query.trim()
  if (value === '' || /\s/u.test(value)) {
    return null
  }
  const schemed = /^[a-z][a-z0-9+.-]*:\S+$/iu.test(value) && !/^[a-z]:\\/iu.test(value)
  const domain = /^(?:www\.)?[\p{L}\p{N}-]+(?:\.[\p{L}\p{N}-]+)*\.\p{L}{2,}(?:[/:?#]\S*)?$/u.test(
    value,
  )
  if (schemed) {
    return value
  }
  return domain ? `https://${value}` : null
}

/** Replace `range` with a wikilink to the picked note, caret after it. */
export function linkRangeToNote(
  view: EditorView,
  range: SelectionLinkRange,
  insertText: string,
): void {
  const markdown = wikiLinkForSelection(insertText, range.text)
  const tr = view.state.tr.insertText(markdown, range.from, range.to)
  tr.setSelection(TextSelection.create(tr.doc, range.from + markdown.length))
  view.dispatch(tr.scrollIntoView())
}

/** Opens the Link picker on the current selection; false when there is nothing to link. */
export type LinkPickerOpener = () => boolean

const openers = new WeakMap<EditorView, LinkPickerOpener>()

export function registerLinkPickerOpener(view: EditorView, opener: LinkPickerOpener): void {
  openers.set(view, opener)
}

export function unregisterLinkPickerOpener(view: EditorView): void {
  openers.delete(view)
}

/** Whether this editor runs a Link picker. */
export function hasLinkPicker(view: EditorView): boolean {
  return openers.has(view)
}

/** Open the Link picker for `view`'s selection; false when it can't. */
export function openLinkPicker(view: EditorView): boolean {
  return openers.get(view)?.() ?? false
}

/** ⌘⇧L links the word at the caret (a force click does it on Mac): no selecting first. */
export const LINK_WORD_BINDING = 'Mod-Shift-l'

// One character per inline leaf (an image, a hard break), so offsets into the
// block's text are offsets into the document from the block's start.
const LEAF = '￼'
const words = new Intl.Segmenter(undefined, { granularity: 'word' })

/** The words of the textblock around `pos`, as document ranges; null outside text. */
function wordsAround(state: EditorState, pos: number): { from: number; to: number }[] | null {
  const $pos = state.doc.resolve(pos)
  const block = $pos.parent
  if (!isLinkableText(block)) {
    return null
  }
  const start = $pos.start()
  const text = block.textBetween(0, block.content.size, undefined, LEAF)
  return [...words.segment(text)]
    .filter((segment) => segment.isWordLike === true)
    .map((segment) => ({
      from: start + segment.index,
      to: start + segment.index + segment.segment.length,
    }))
}

/** The word `pos` sits in or right after, or null when there is none. */
export function wordRangeAt(state: EditorState, pos: number): { from: number; to: number } | null {
  return wordsAround(state, pos)?.find((word) => word.from <= pos && pos <= word.to) ?? null
}

/** Where the word after `to` ends, in the same block; null at the block's last word. */
export function nextWordEnd(state: EditorState, to: number): number | null {
  return wordsAround(state, to)?.find((word) => word.from >= to)?.to ?? null
}

/**
 * Open the Link picker on the word at `pos` (the caret by default). A
 * selection that holds `pos` is linked as it is, so selecting a phrase and
 * then force clicking it links the phrase.
 */
export function openLinkPickerOnWord(
  view: EditorView,
  pos: number = view.state.selection.head,
): boolean {
  const { selection } = view.state
  if (selection.empty || pos < selection.from || pos > selection.to) {
    const word = wordRangeAt(view.state, pos)
    if (word === null) {
      return false
    }
    const { tr } = view.state
    view.dispatch(tr.setSelection(TextSelection.create(tr.doc, word.from, word.to)))
  }
  return openLinkPicker(view)
}

/** Opens a peek of the note a `[[link]]` names, anchored on the link. */
export type LinkPeekHandler = (target: string, anchor: HTMLElement) => void

/** The `[[link]]` drawn at `element` (its target and label), or null. */
function wikiLinkAt(
  view: EditorView,
  element: EventTarget | null,
): { target: string; anchor: HTMLElement } | null {
  const link = element instanceof Element ? element.closest<HTMLElement>('.md-wikilink-view') : null
  const content = link?.querySelector('.md-wikilink-view-content')
  if (link === null || link === undefined || content === null || content === undefined) {
    return null
  }
  const mark = view.state.doc
    .nodeAt(view.posAtDOM(content, 0))
    ?.marks.find((candidate) => candidate.type.name === 'mdWikilink')
  const target: unknown = mark?.attrs['target']
  if (typeof target !== 'string') {
    return null
  }
  return { target, anchor: link.querySelector<HTMLElement>('.md-wikilink-view-preview') ?? link }
}

/**
 * Mac force click (a firm press on the trackpad), where elsewhere in macOS it
 * would open Look Up: on a word it opens the Link picker on that word (⌘⇧L
 * from the keyboard), on a `[[link]]` it peeks the note (⌥-click is the
 * stand-in for a trackpad without Force Touch). WebKit only, which is the
 * Mac app's engine. Returns the cleanup.
 */
export function trackForceClick(
  view: EditorView,
  peek: () => LinkPeekHandler | undefined,
): () => void {
  if (isTouchEditorSurface()) {
    return () => {}
  }
  // Claiming the press here is what keeps Look Up from opening over the note.
  const claim = (event: Event): void => event.preventDefault()
  const press = (event: Event): void => {
    if (!(event instanceof MouseEvent)) {
      return
    }
    const link = wikiLinkAt(view, event.target)
    const onPeek = peek()
    if (link !== null && onPeek !== undefined) {
      event.preventDefault()
      onPeek(link.target, link.anchor)
      return
    }
    const hit = view.posAtCoords({ left: event.clientX, top: event.clientY })
    if (hit !== null && openLinkPickerOnWord(view, hit.pos)) {
      event.preventDefault()
    }
  }
  // ⌥ on a link: the editor never sees the press (so it doesn't follow the
  // link), and the click peeks instead.
  const altLink = (event: MouseEvent): { target: string; anchor: HTMLElement } | null =>
    event.altKey && event.button === 0 && peek() !== undefined
      ? wikiLinkAt(view, event.target)
      : null
  const altDown = (event: MouseEvent): void => {
    if (altLink(event) !== null) {
      event.preventDefault()
      event.stopPropagation()
    }
  }
  const altClick = (event: MouseEvent): void => {
    const link = altLink(event)
    if (link !== null) {
      event.preventDefault()
      event.stopPropagation()
      peek()?.(link.target, link.anchor)
    }
  }
  view.dom.addEventListener('webkitmouseforcewillbegin', claim)
  view.dom.addEventListener('webkitmouseforcedown', press)
  view.dom.addEventListener('mousedown', altDown, { capture: true })
  view.dom.addEventListener('click', altClick, { capture: true })
  return () => {
    view.dom.removeEventListener('webkitmouseforcewillbegin', claim)
    view.dom.removeEventListener('webkitmouseforcedown', press)
    view.dom.removeEventListener('mousedown', altDown, { capture: true })
    view.dom.removeEventListener('click', altClick, { capture: true })
  }
}
