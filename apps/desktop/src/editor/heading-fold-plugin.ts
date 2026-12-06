import type { Node as ProseMirrorNode } from '@prosekit/pm/model'
import {
  Plugin,
  PluginKey,
  TextSelection,
  type Command,
  type EditorState,
  type Transaction,
} from '@prosekit/pm/state'
import { Decoration, DecorationSet, type EditorView } from '@prosekit/pm/view'

/**
 * Fold a heading: its section (down to the next heading at its level or
 * above) hides behind a chevron at the end of the heading line. Decorations
 * only, like the block zoom, so the Markdown file never changes.
 *
 * A fold is remembered by the heading's **key** (level, text and how many
 * identical headings come before it), not its position: keys survive edits
 * elsewhere in the note, reloads and syncs, and persist per note as plain
 * strings. Renaming a folded heading unfolds it, which is the honest outcome.
 * Moving the caret into a folded section (arrow keys, find, a link to a
 * line) unfolds that section so the caret is never invisible.
 *
 * Cost follows what is on screen, not the note's length: only the heading
 * under the pointer or the caret and the folded ones get a chevron, and a
 * note with nothing folded is never scanned while typing.
 */

/** One heading's section in the document. */
export interface Section {
  /** Position before the heading node. */
  readonly pos: number
  /** Position just after the heading node: where the section body starts. */
  readonly bodyFrom: number
  /** Where the section ends: the next heading at its level or above, else the end. */
  readonly end: number
  readonly key: string
}

interface HeadingFoldState {
  readonly folded: ReadonlySet<string>
  /** The folded keys' sections, empty when nothing is folded. */
  readonly sections: readonly Section[]
  /** The heading under the pointer, by position. */
  readonly hovered: number | null
  readonly decorations: DecorationSet
}

type HeadingFoldMeta =
  | { readonly toggle: string }
  | { readonly replace: ReadonlySet<string> }
  | { readonly hover: number | null }

export const headingFoldKey = new PluginKey<HeadingFoldState>('kore-heading-fold')

const NO_FOLDS: ReadonlySet<string> = new Set()

function headingLevel(node: ProseMirrorNode | null | undefined): number | null {
  return node?.type.name === 'heading' ? Number(node.attrs['level']) : null
}

/**
 * Every foldable heading's section, in one pass over the top-level blocks.
 * The note's leading H1 is its title, not a section, and a heading with
 * nothing under it has nothing to fold.
 */
export function foldableSections(doc: ProseMirrorNode): Section[] {
  interface OpenSection extends Section {
    end: number
    readonly level: number
  }
  const sections: OpenSection[] = []
  const open: OpenSection[] = []
  const occurrences = new Map<string, number>()
  doc.forEach((child, offset) => {
    const level = headingLevel(child)
    if (level === null) {
      return
    }
    while ((open.at(-1)?.level ?? 0) >= level) {
      const closed = open.pop()
      if (closed !== undefined) {
        closed.end = offset
      }
    }
    const base = `${level}:${child.textContent.trim()}`
    const seen = occurrences.get(base) ?? 0
    occurrences.set(base, seen + 1)
    const section: OpenSection = {
      pos: offset,
      bodyFrom: offset + child.nodeSize,
      end: doc.content.size,
      key: seen === 0 ? base : `${base}#${seen}`,
      level,
    }
    sections.push(section)
    open.push(section)
  })
  return sections.filter(
    (section) => !(section.pos === 0 && section.level === 1) && section.end > section.bodyFrom,
  )
}

/** The foldable section of the heading at `pos`, if it is one. */
function sectionAt(doc: ProseMirrorNode, pos: number): Section | undefined {
  return headingLevel(doc.nodeAt(pos)) === null
    ? undefined
    : foldableSections(doc).find((section) => section.pos === pos)
}

/**
 * Whether the heading at `pos` has a section to fold, from its next sibling
 * alone (constant time, so a caret on a heading costs nothing per keystroke).
 */
function hasBody(doc: ProseMirrorNode, pos: number): boolean {
  const heading = doc.nodeAt(pos)
  const level = headingLevel(heading)
  if (heading === null || level === null || (pos === 0 && level === 1)) {
    return false
  }
  const next = doc.nodeAt(pos + heading.nodeSize)
  const nextLevel = headingLevel(next)
  return next !== null && (nextLevel === null || nextLevel > level)
}

/** The top-level heading holding the caret, by position. */
function caretHeading(state: EditorState): number | null {
  const { $head } = state.selection
  return $head.depth >= 1 && headingLevel($head.node(1)) !== null ? $head.before(1) : null
}

function foldedSections(doc: ProseMirrorNode, folded: ReadonlySet<string>): Section[] {
  return folded.size === 0 ? [] : foldableSections(doc).filter((section) => folded.has(section.key))
}

function setMeta(state: EditorState, meta: HeadingFoldMeta): Transaction {
  return state.tr.setMeta(headingFoldKey, meta)
}

/**
 * Fold or unfold `section`. Folding with the caret inside the body parks it
 * at the end of the heading, so it never sits in hidden text.
 */
function toggleFold(state: EditorState, section: Section): Transaction {
  const tr = setMeta(state, { toggle: section.key })
  const head = state.selection.head
  if (!foldedHeadings(state).has(section.key) && head > section.bodyFrom && head < section.end) {
    tr.setSelection(TextSelection.create(state.doc, section.bodyFrom - 1))
  }
  return tr
}

function chevron(view: EditorView, pos: number, folded: boolean): HTMLElement {
  const button = document.createElement('button')
  button.type = 'button'
  button.className = 'kore-fold-toggle'
  button.contentEditable = 'false'
  button.setAttribute('aria-expanded', String(!folded))
  button.setAttribute('aria-label', folded ? 'Unfold section' : 'Fold section')
  // Keep the caret where it is: folding is a view change, not an edit.
  button.addEventListener('mousedown', (event) => {
    event.preventDefault()
  })
  const toggle = (event: Event): void => {
    event.preventDefault()
    const section = sectionAt(view.state.doc, pos)
    if (section !== undefined) {
      view.dispatch(toggleFold(view.state, section))
    }
  }
  button.addEventListener('click', toggle)
  // On a touch screen a tap inside the editor would also place the caret and
  // raise the keyboard; cancelling the touch keeps it a pure toggle (and
  // suppresses the click that would follow).
  button.addEventListener('touchend', toggle)
  return button
}

function buildDecorations(
  state: EditorState,
  sections: readonly Section[],
  hovered: number | null,
): DecorationSet {
  const { doc } = state
  const decorations: Decoration[] = []
  const chevronAt = (pos: number, folded: boolean): void => {
    const heading = doc.nodeAt(pos)
    if (heading === null) {
      return
    }
    const end = pos + heading.nodeSize
    decorations.push(
      Decoration.node(pos, end, {
        class: folded ? 'kore-fold-heading kore-folded' : 'kore-fold-heading',
      }),
      Decoration.widget(end - 1, (view) => chevron(view, pos, folded), {
        side: 1,
        ignoreSelection: true,
        key: `fold:${pos}:${folded ? 1 : 0}`,
      }),
    )
  }
  const foldedAt = new Set(sections.map((section) => section.pos))
  for (const pos of foldedAt) {
    chevronAt(pos, true)
  }
  for (const pos of new Set([hovered, caretHeading(state)])) {
    if (pos !== null && !foldedAt.has(pos) && hasBody(doc, pos)) {
      chevronAt(pos, false)
    }
  }
  if (sections.length > 0) {
    doc.forEach((child, offset) => {
      if (sections.some((section) => offset >= section.bodyFrom && offset < section.end)) {
        decorations.push(
          Decoration.node(offset, offset + child.nodeSize, { class: 'kore-fold-hidden' }),
        )
      }
    })
  }
  return decorations.length === 0 ? DecorationSet.empty : DecorationSet.create(doc, decorations)
}

/** The fold keys in force. */
export function foldedHeadings(state: EditorState): ReadonlySet<string> {
  return headingFoldKey.getState(state)?.folded ?? NO_FOLDS
}

/**
 * Fold or unfold the section around the caret: the heading it is on, else
 * the innermost section it is in.
 */
export const toggleFoldAtCaret: Command = (state, dispatch) => {
  const head = state.selection.head
  const section = foldableSections(state.doc).findLast(
    (candidate) => head > candidate.pos && head < candidate.end,
  )
  if (section === undefined) {
    return false
  }
  dispatch?.(toggleFold(state, section))
  return true
}

/** The top-level heading under a pointer event's target, by position. */
function headingUnder(view: EditorView, target: EventTarget | null): number | null {
  const heading = target instanceof Element ? target.closest('h1, h2, h3, h4, h5, h6') : null
  if (heading === null || !view.dom.contains(heading)) {
    return null
  }
  const $inside = view.state.doc.resolve(view.posAtDOM(heading, 0))
  return $inside.depth >= 1 ? $inside.before(1) : null
}

function hover(view: EditorView, pos: number | null): void {
  if (pos !== (headingFoldKey.getState(view.state)?.hovered ?? null)) {
    view.dispatch(setMeta(view.state, { hover: pos }))
  }
}

export interface HeadingFoldOptions {
  /** Folds to start with (the note's remembered ones). */
  readonly initial: ReadonlySet<string>
  /** Called after the folds change, to remember them. */
  readonly onChange: (folded: ReadonlySet<string>) => void
}

export function createHeadingFoldPlugin({ initial, onChange }: HeadingFoldOptions): Plugin {
  let lastPointer = { x: NaN, y: NaN }
  return new Plugin<HeadingFoldState>({
    key: headingFoldKey,
    state: {
      init: (_config, state) => {
        const sections = foldedSections(state.doc, initial)
        return {
          folded: initial,
          sections,
          hovered: null,
          decorations: buildDecorations(state, sections, null),
        }
      },
      apply: (tr, value, oldState, newState) => {
        const meta = tr.getMeta(headingFoldKey) as HeadingFoldMeta | undefined
        let { folded, hovered } = value
        if (meta !== undefined && 'toggle' in meta) {
          const next = new Set(folded)
          if (!next.delete(meta.toggle)) {
            next.add(meta.toggle)
          }
          folded = next
        } else if (meta !== undefined && 'replace' in meta) {
          folded = meta.replace
        } else if (meta !== undefined) {
          hovered = meta.hover
        }
        if (tr.docChanged && hovered !== null) {
          const mapped = tr.mapping.mapResult(hovered)
          hovered = mapped.deleted ? null : mapped.pos
        }
        let sections =
          tr.docChanged || folded !== value.folded
            ? foldedSections(newState.doc, folded)
            : value.sections
        // A folded heading that was renamed or emptied is no longer folded:
        // forget its key so it is not remembered for a heading that is gone.
        if (sections.length < folded.size && tr.docChanged) {
          folded = new Set(sections.map((section) => section.key))
        }
        // A toggle's own caret parking must not undo the fold it parks for.
        if (sections.length > 0 && meta === undefined && (tr.selectionSet || tr.docChanged)) {
          const head = newState.selection.head
          const covering = sections.filter(
            (section) => head > section.bodyFrom && head < section.end,
          )
          if (covering.length > 0) {
            const next = new Set(folded)
            for (const section of covering) {
              next.delete(section.key)
            }
            folded = next
            sections = foldedSections(newState.doc, folded)
          }
        }
        const unchanged =
          !tr.docChanged &&
          folded === value.folded &&
          hovered === value.hovered &&
          caretHeading(newState) === caretHeading(oldState)
        if (unchanged) {
          return value
        }
        return {
          folded,
          sections,
          hovered,
          decorations: buildDecorations(newState, sections, hovered),
        }
      },
    },
    props: {
      decorations: (state) => headingFoldKey.getState(state)?.decorations ?? null,
      handleDOMEvents: {
        // `mousemove`, not `mouseover`: wheel scrolling under a resting
        // pointer fires `mouseover` for every block passing beneath it, and a
        // transaction per heading crossed makes scrolling drop frames. Only a
        // pointer that actually moved can mean the hovered heading changed.
        mousemove: (view, event) => {
          if (event.clientX !== lastPointer.x || event.clientY !== lastPointer.y) {
            lastPointer = { x: event.clientX, y: event.clientY }
            hover(view, headingUnder(view, event.target))
          }
          return false
        },
        mouseleave: (view) => {
          hover(view, null)
          return false
        },
      },
    },
    view: () => ({
      update: (view, previous) => {
        const before = headingFoldKey.getState(previous)?.folded
        const after = headingFoldKey.getState(view.state)?.folded
        if (after !== undefined && before !== after) {
          onChange(after)
        }
      },
    }),
  })
}
