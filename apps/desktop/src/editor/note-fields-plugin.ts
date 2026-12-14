import type { Node as ProseMirrorNode } from '@prosekit/pm/model'
import { Plugin, PluginKey, type EditorState } from '@prosekit/pm/state'
import { Decoration, DecorationSet, type EditorView } from '@prosekit/pm/view'
import { inlineTitleShown, isBlankParagraph, titleLineEnd } from './inline-title-plugin'

/**
 * A typed note's fields drawn between its title and its body, inside the
 * editor's own flow: the plugin places `mount` (an element the host owns and
 * renders the fields into) as a widget right under the title, so the browser
 * lays the note out once with the fields in it. Nothing is measured, and the
 * Markdown is never touched.
 *
 * The title is the note's name when `inline-title-plugin` draws it, otherwise
 * its `#` title line. A note with neither shows its fields above the body,
 * unless it has nothing but "Add a type" to offer (a fresh, untyped note).
 *
 * Leading and trailing `#tag`-only paragraphs (the membership line, which
 * Type shows as chips) collapse while the fields show.
 */
export interface NoteFieldsOptions {
  readonly mount: HTMLElement
}

/**
 * What the host's fields show, read off `mount`: nothing (a template, a
 * phone's plain note), only "Add a type", or the Type and property rows.
 */
export type NoteFieldsShown = 'none' | 'bare' | 'fields'

export function noteFieldsShown(mount: HTMLElement): NoteFieldsShown {
  const properties = mount.querySelector(':scope > [aria-label="Properties"]')
  if (properties === null) {
    return 'none'
  }
  return properties.hasAttribute('data-bare-properties') ? 'bare' : 'fields'
}

/** Where the fields go in a document, and which paragraphs collapse. */
export interface NoteFieldsPlacement {
  /** The widget's position: right after the title, or the top of the body. */
  readonly pos: number
  /** Start positions of the membership paragraphs to collapse. */
  readonly membership: readonly number[]
}

/**
 * Where the fields sit in `doc`, or `null` when they are not drawn. Reads
 * only the blocks at the top and the last one, so it costs the same on any
 * note length: it runs on every edit.
 */
export function placeNoteFields(
  doc: ProseMirrorNode,
  { inlineTitle, shown }: { inlineTitle: boolean; shown: NoteFieldsShown },
): NoteFieldsPlacement | null {
  if (shown === 'none') {
    return null
  }
  let pos: number
  let lead: number
  if (inlineTitle) {
    // Under the drawn name, which sits before everything at the top.
    pos = 0
    lead = 0
  } else {
    const titleEnd = titleLineEnd(doc)
    if (titleEnd !== null) {
      pos = titleEnd + 1
      lead = pos
    } else {
      // A title-less note with nothing to show keeps no fields: "Add a
      // type" is offered beside a title, never above an arbitrary line.
      if (shown === 'bare') {
        return null
      }
      pos = 0
      lead = firstContentStart(doc)
    }
  }

  const candidates = new Set<number>()
  if (lead < doc.content.size) {
    candidates.add(lead)
  }
  if (doc.lastChild !== null) {
    candidates.add(doc.content.size - doc.lastChild.nodeSize)
  }
  const membership = [...candidates]
    .filter((start) => {
      const node = doc.nodeAt(start)
      return node !== null && isTagOnlyParagraph(node)
    })
    .sort((left, right) => left - right)
  return { pos, membership }
}

/** Start of the first block that says something (past blank paragraphs). */
function firstContentStart(doc: ProseMirrorNode): number {
  let offset = 0
  for (let index = 0; index < doc.childCount; index += 1) {
    const child = doc.child(index)
    if (!isBlankParagraph(child)) {
      return offset
    }
    offset += child.nodeSize
  }
  return offset
}

/**
 * True when `node` is a paragraph of only `#tag` marks and whitespace: the
 * membership line Type already shows as chips. "See also #tag later" is a
 * sentence, not a membership line.
 */
export function isTagOnlyParagraph(node: ProseMirrorNode): boolean {
  if (node.type.name !== 'paragraph') {
    return false
  }
  let tagged = false
  let onlyTags = true
  node.forEach((child) => {
    if (!child.isText) {
      onlyTags = false
      return
    }
    if (child.marks.some((mark) => mark.type.name === 'mdTag')) {
      tagged = true
    } else if ((child.text ?? '').trim() !== '') {
      onlyTags = false
    }
  })
  return tagged && onlyTags
}

const noteFieldsKey = new PluginKey<null>('kore-note-fields')

/** Draw the fields afresh: what they show changed (see {@link noteFieldsShown}). */
export function refreshNoteFields(view: EditorView): void {
  view.dispatch(view.state.tr.setMeta(noteFieldsKey, true).setMeta('addToHistory', false))
}

function decorate(
  doc: ProseMirrorNode,
  mount: HTMLElement,
  placement: NoteFieldsPlacement | null,
): DecorationSet {
  if (placement === null) {
    return DecorationSet.empty
  }
  const decorations = [
    Decoration.widget(placement.pos, () => mount, {
      // The same key keeps the same element across edits, so typing in the
      // body never rebuilds the fields (or closes a picker open in them).
      key: 'kore-note-fields',
      // At the top, after the drawn name (a widget at the same spot, side
      // -1); under a title line, before whatever is typed at the body start.
      side: placement.pos === 0 ? 1 : -1,
      ignoreSelection: true,
      // The fields handle their own clicks, keys and drops.
      stopEvent: () => true,
    }),
  ]
  for (const start of placement.membership) {
    const node = doc.nodeAt(start)
    if (node !== null) {
      decorations.push(
        Decoration.node(start, start + node.nodeSize, { class: 'kore-membership-line' }),
      )
    }
  }
  return DecorationSet.create(doc, decorations)
}

/** The plugin behind {@link NoteFieldsOptions}. */
export function createNoteFieldsPlugin({ mount }: NoteFieldsOptions): Plugin<null> {
  // The view asks for decorations on every update, the caret's included:
  // they are built again only when the document, the drawn name or what the
  // fields show changed.
  let built: {
    doc: ProseMirrorNode
    inlineTitle: boolean
    shown: NoteFieldsShown
    decorations: DecorationSet
  } | null = null
  const decorations = (state: EditorState): DecorationSet => {
    const inlineTitle = inlineTitleShown(state)
    const shown = noteFieldsShown(mount)
    if (
      built === null ||
      built.doc !== state.doc ||
      built.inlineTitle !== inlineTitle ||
      built.shown !== shown
    ) {
      const placement = placeNoteFields(state.doc, { inlineTitle, shown })
      built = {
        doc: state.doc,
        inlineTitle,
        shown,
        decorations: decorate(state.doc, mount, placement),
      }
    }
    return built.decorations
  }
  return new Plugin<null>({
    key: noteFieldsKey,
    props: { decorations },
  })
}
