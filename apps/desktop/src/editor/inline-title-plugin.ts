import type { Node as ProseMirrorNode } from '@prosekit/pm/model'
import { Plugin, PluginKey, type EditorState, type Transaction } from '@prosekit/pm/state'
import { ReplaceStep } from '@prosekit/pm/transform'
import { Decoration, DecorationSet, type EditorView } from '@prosekit/pm/view'
import { displayNoteTitle, foldKey } from '@kore/core'

/**
 * The note's name drawn as its title when the Markdown has no `#` title line:
 * a note whose name lives only in its file name or its frontmatter `title:`
 * (most Obsidian, Readwise and Granola notes) would otherwise open with no
 * title at all, under a folder breadcrumb that points at nothing. Given the
 * note's name, it is also drawn above a title line that says something else: in an Obsidian vault a CV named `CV
 * Adatum.md` that opens with `# Mario Miletta`. The plugin only
 * places `mount` (an `<h1>` the host owns and fills) as a widget at the top
 * of the document; the Markdown is never touched, so opening a note never
 * writes to it.
 */
export interface InlineTitleOptions {
  readonly mount: HTMLElement
  /**
   * The note's name to compare the title line with, or `null` to never draw
   * it above one (a vault that does not name files after titles). The host
   * owns it and calls {@link refreshInlineTitle} after changing it.
   */
  readonly name: { readonly current: string | null }
}

interface InlineTitleState {
  readonly decorations: DecorationSet
  /** Draw the name above the note's own title line too. */
  readonly aboveTitleLine: boolean
}

const inlineTitleKey = new PluginKey<InlineTitleState>('kore-inline-title')

/** A paragraph of whitespace only: a blank line, not content. */
export function isBlankParagraph(node: ProseMirrorNode): boolean {
  if (node.type.name !== 'paragraph') {
    return false
  }
  let blank = true
  node.forEach((child) => {
    if (!child.isText || (child.text ?? '').trim() !== '') {
      blank = false
    }
  })
  return blank
}

/**
 * The position at the end of the document's `#` title line (an H1, behind
 * blank paragraphs only), or `null` when it has none. The same rule as
 * `findNoteTitle` reads off the DOM (a blank line after the frontmatter
 * parses as an empty paragraph). Stops at the first non-blank block, so it
 * costs the same on any note length: it runs on every edit.
 */
export function titleLineEnd(doc: ProseMirrorNode): number | null {
  let offset = 0
  for (let index = 0; index < doc.childCount; index += 1) {
    const child = doc.child(index)
    if (child.type.name === 'heading' && child.attrs['level'] === 1) {
      return offset + 1 + child.content.size
    }
    if (!isBlankParagraph(child)) {
      return null
    }
    offset += child.nodeSize
  }
  return null
}

/** Does the document open with a `#` title line? See {@link titleLineEnd}. */
export function hasTitleLine(doc: ProseMirrorNode): boolean {
  return titleLineEnd(doc) !== null
}

/** The text of the document's `#` title line, or `null` when it has none. */
export function titleLineText(doc: ProseMirrorNode): string | null {
  const end = titleLineEnd(doc)
  return end === null ? null : doc.resolve(end).parent.textContent
}

function isShown(doc: ProseMirrorNode, aboveTitleLine: boolean): boolean {
  return aboveTitleLine || !hasTitleLine(doc)
}

function decorate(
  doc: ProseMirrorNode,
  mount: HTMLElement,
  aboveTitleLine: boolean,
): DecorationSet {
  if (!isShown(doc, aboveTitleLine)) {
    return DecorationSet.empty
  }
  return DecorationSet.create(doc, [
    Decoration.widget(0, () => mount, {
      // The same key keeps the same element across edits, so typing in the
      // body never rebuilds the title.
      key: 'kore-inline-title',
      side: -1,
      ignoreSelection: true,
      // The host handles the title's own clicks (caret to the body start).
      stopEvent: () => true,
    }),
  ])
}

/**
 * Does the title line say something else than `name`? Decided when the note
 * loads, its content is swapped in whole, or its name changes, never per
 * keystroke: typing a new title would otherwise flash the old name above it
 * until the rename settles.
 */
function titleLineDiffers(doc: ProseMirrorNode, name: string | null): boolean {
  const line = titleLineText(doc)
  return (
    name !== null &&
    line !== null &&
    foldKey(displayNoteTitle(line)) !== foldKey(displayNoteTitle(name))
  )
}

/** A whole-document swap (a load or adopted external content), not an edit. */
function replacesWholeDoc(tr: Transaction): boolean {
  return tr.steps.some(
    (step) => step instanceof ReplaceStep && step.from === 0 && step.to === tr.before.content.size,
  )
}

/** Whether the note's name is drawn as its title at the top. */
export function inlineTitleShown(state: EditorState): boolean {
  const decorations = inlineTitleKey.getState(state)?.decorations
  return decorations !== undefined && decorations !== DecorationSet.empty
}

/** Judge the title line afresh against the host's current name. */
export function refreshInlineTitle(view: EditorView): void {
  view.dispatch(view.state.tr.setMeta(inlineTitleKey, true).setMeta('addToHistory', false))
}

/** The plugin behind {@link InlineTitleOptions}. */
export function createInlineTitlePlugin({
  mount,
  name,
}: InlineTitleOptions): Plugin<InlineTitleState> {
  const settle = (doc: ProseMirrorNode): InlineTitleState => {
    const aboveTitleLine = titleLineDiffers(doc, name.current)
    return { decorations: decorate(doc, mount, aboveTitleLine), aboveTitleLine }
  }
  return new Plugin<InlineTitleState>({
    key: inlineTitleKey,
    state: {
      init: (_config, state) => settle(state.doc),
      apply: (tr, previous) => {
        if (tr.getMeta(inlineTitleKey) === true || replacesWholeDoc(tr)) {
          return settle(tr.doc)
        }
        if (!tr.docChanged) {
          return previous
        }
        // Typing in the body keeps the title where it is: map the set
        // instead of building a new one.
        const shown = previous.decorations !== DecorationSet.empty
        const decorations =
          shown === isShown(tr.doc, previous.aboveTitleLine)
            ? previous.decorations.map(tr.mapping, tr.doc)
            : decorate(tr.doc, mount, previous.aboveTitleLine)
        return { decorations, aboveTitleLine: previous.aboveTitleLine }
      },
    },
    props: {
      decorations: (state) => inlineTitleKey.getState(state)?.decorations,
    },
  })
}
