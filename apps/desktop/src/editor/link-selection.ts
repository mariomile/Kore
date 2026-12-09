import { getLinkUnitAt } from '@meowdown/core'
import { foldKey, wikiLinkSafe } from '@kore/core'
import type { EditorState } from '@prosekit/pm/state'
import { TextSelection } from '@prosekit/pm/state'
import type { EditorView } from '@prosekit/pm/view'

/**
 * Link the selected text (Craft's "select, then Link"): the range a link
 * would wrap, the Markdown a picked note or URL turns it into, and who opens
 * the picker for an editor. The picker UI is `link-picker.tsx`; the Mac
 * bubble, ⌘K and the iPhone toolbar's link button all open it through here.
 */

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
  const block = $from.parent
  if (!block.isTextblock || block.type.spec.code === true) {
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
