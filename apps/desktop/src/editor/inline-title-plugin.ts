import type { Node as ProseMirrorNode } from '@prosekit/pm/model'
import { Plugin, PluginKey } from '@prosekit/pm/state'
import { Decoration, DecorationSet } from '@prosekit/pm/view'

/**
 * The note's name drawn as its title when the Markdown has no `#` title line:
 * a note whose name lives only in its file name or its frontmatter `title:`
 * (most Obsidian, Readwise and Granola notes) would otherwise open with no
 * title at all, under a folder breadcrumb that points at nothing. The plugin
 * only places `mount` (an `<h1>` the host owns and fills) as a widget at the
 * top of the document; the Markdown is never touched, so opening a note never
 * writes to it.
 */
export interface InlineTitleOptions {
  readonly mount: HTMLElement
}

const inlineTitleKey = new PluginKey<DecorationSet>('kore-inline-title')

function isBlankParagraph(node: ProseMirrorNode): boolean {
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

function decorate(doc: ProseMirrorNode, mount: HTMLElement): DecorationSet {
  if (hasTitleLine(doc)) {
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

/** The plugin behind {@link InlineTitleOptions}. */
export function createInlineTitlePlugin({ mount }: InlineTitleOptions): Plugin<DecorationSet> {
  return new Plugin<DecorationSet>({
    key: inlineTitleKey,
    state: {
      init: (_config, state) => decorate(state.doc, mount),
      apply: (tr, previous) => {
        if (!tr.docChanged) {
          return previous
        }
        // Typing in the body keeps the title where it is: map the set
        // instead of building a new one.
        const shown = previous !== DecorationSet.empty
        return shown !== hasTitleLine(tr.doc)
          ? previous.map(tr.mapping, tr.doc)
          : decorate(tr.doc, mount)
      },
    },
    props: {
      decorations: (state) => inlineTitleKey.getState(state),
    },
  })
}
