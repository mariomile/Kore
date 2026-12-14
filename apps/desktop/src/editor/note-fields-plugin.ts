import type { Node as ProseMirrorNode } from '@prosekit/pm/model'
import { Plugin, PluginKey } from '@prosekit/pm/state'
import { Decoration, DecorationSet, type EditorView } from '@prosekit/pm/view'
import type { NotePropertiesShown } from '@/components/notes/note-properties-shown'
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
 * unless it has nothing but "Add a tag" to offer (a fresh, untyped note).
 *
 * Leading and trailing `#tag`-only paragraphs (the membership line, which
 * Type shows as chips) collapse while the fields show.
 */
export interface NoteFieldsOptions {
  readonly mount: HTMLElement
  /**
   * What the fields show, read when the plugin starts; the host owns it and
   * calls {@link showNoteFields} after changing it.
   */
  readonly shown: { readonly current: NotePropertiesShown }
}

/** Where the fields go in a document, and which paragraphs collapse. */
export interface NoteFieldsPlacement {
  /** The widget's position: right after the title, or the top of the body. */
  readonly pos: number
  /** The membership paragraphs to collapse, as node ranges. */
  readonly membership: readonly { readonly from: number; readonly to: number }[]
}

/**
 * Where the fields sit in `doc`, or `null` when they are not drawn. Reads
 * only the blocks at the top and the last one, so it costs the same on any
 * note length: it runs on every edit.
 */
export function placeNoteFields(
  doc: ProseMirrorNode,
  { inlineTitle, shown }: { inlineTitle: boolean; shown: NotePropertiesShown },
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
    .sort((left, right) => left - right)
    .flatMap((from) => {
      const node = doc.nodeAt(from)
      return node !== null && isTagOnlyParagraph(node) ? [{ from, to: from + node.nodeSize }] : []
    })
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

interface NoteFieldsState {
  readonly shown: NotePropertiesShown
}

const noteFieldsKey = new PluginKey<NoteFieldsState>('kore-note-fields')

/** Tell the editor what the fields show now (they loaded, or turned bare). */
export function showNoteFields(view: EditorView, shown: NotePropertiesShown): void {
  if (noteFieldsKey.getState(view.state)?.shown === shown) return
  view.dispatch(view.state.tr.setMeta(noteFieldsKey, { shown }).setMeta('addToHistory', false))
}

function samePlacement(
  left: NoteFieldsPlacement | null,
  right: NoteFieldsPlacement | null,
): boolean {
  if (left === null || right === null) return left === right
  return (
    left.pos === right.pos &&
    left.membership.length === right.membership.length &&
    left.membership.every(
      (range, index) =>
        range.from === right.membership[index]?.from && range.to === right.membership[index]?.to,
    )
  )
}

function decorate(
  doc: ProseMirrorNode,
  mount: HTMLElement,
  placement: NoteFieldsPlacement | null,
): DecorationSet {
  if (placement === null) {
    return DecorationSet.empty
  }
  return DecorationSet.create(doc, [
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
    ...placement.membership.map(({ from, to }) =>
      Decoration.node(from, to, { class: 'kore-membership-line' }),
    ),
  ])
}

/** The plugin behind {@link NoteFieldsOptions}. */
export function createNoteFieldsPlugin({
  mount,
  shown,
}: NoteFieldsOptions): Plugin<NoteFieldsState> {
  // The view asks for decorations on every update, the caret's included:
  // the placement is worked out again only when the document, the drawn name
  // or what the fields show changed, and a placement that did not move keeps
  // the same set (its decorations all sit at the top level, so it still
  // fits), which the view then skips comparing.
  let built: {
    readonly doc: ProseMirrorNode
    readonly inlineTitle: boolean
    readonly state: NoteFieldsState
    readonly placement: NoteFieldsPlacement | null
    readonly decorations: DecorationSet
  } | null = null
  return new Plugin<NoteFieldsState>({
    key: noteFieldsKey,
    state: {
      init: () => ({ shown: shown.current }),
      apply: (tr, previous) =>
        (tr.getMeta(noteFieldsKey) as NoteFieldsState | undefined) ?? previous,
    },
    props: {
      decorations: (state) => {
        const fields = noteFieldsKey.getState(state)!
        const inlineTitle = inlineTitleShown(state)
        if (
          built?.doc !== state.doc ||
          built.inlineTitle !== inlineTitle ||
          built.state !== fields
        ) {
          const placement = placeNoteFields(state.doc, { inlineTitle, shown: fields.shown })
          const decorations =
            built !== null && samePlacement(built.placement, placement)
              ? built.decorations
              : decorate(state.doc, mount, placement)
          built = { doc: state.doc, inlineTitle, state: fields, placement, decorations }
        }
        return built.decorations
      },
    },
  })
}
