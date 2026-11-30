import type { Node as ProseMirrorNode } from '@prosekit/pm/model'
import { Plugin, PluginKey } from '@prosekit/pm/state'
import { Decoration, DecorationSet, type EditorView } from '@prosekit/pm/view'
import { agentAvatarElement } from '@/components/agent-presence/agent-avatar'

/**
 * What an agent is showing the user in this note (`kore mcp`'s `open_note`):
 * each passage it named is lit the way a highlighter pen would, sweeping in
 * once in the accent's soft tone, with the agent's avatar where the last
 * passage ends. The first passage is scrolled to the middle of the view.
 * It is a pointer, not content: nothing is written to the file, and the
 * user's first keystroke here (or Esc) puts it away.
 */
export interface AgentShowMark {
  /** Changes per request, so showing the same passage again replays it. */
  readonly id: number
  readonly agent: string
  /** Exact Markdown passages from the note. */
  readonly passages: readonly string[]
  readonly onDismiss: () => void
}

interface Range {
  readonly from: number
  readonly to: number
}

const agentShowKey = new PluginKey('kore-agent-show')

/** A passage line this short would light stray words, so it is skipped. */
const MIN_LINE_LENGTH = 2

/** Markdown a line starts with that the editor draws as structure, not text. */
const LINE_PREFIX = /^\s*(?:#{1,6}\s+|>\s*|(?:[-*+]|\d+[.)])\s+(?:\[[ x]\]\s+)?)*/i

/** Inline syntax the editor may or may not show: left out on both sides. */
const SYNTAX = new Set(['*', '_', '=', '~', '`', '[', ']'])

/** A passage's lines as the editor's text would read them. */
function passageLines(passage: string): string[] {
  return passage
    .split('\n')
    .map((line) =>
      line
        .replace(LINE_PREFIX, '')
        // A Markdown link reads as its label; a wiki alias as its alias.
        .replaceAll(/\[([^\]]*)\]\([^)]*\)/g, '$1')
        .replaceAll(/\[\[[^\]|]*\|([^\]]*)\]\]/g, '$1'),
    )
    .map((line) => normalize(line).text)
    .filter((line) => line.length >= MIN_LINE_LENGTH)
}

/**
 * `text` without inline syntax, whitespace runs folded to one space, and
 * where each kept character came from (`at[i]` is the source index of
 * `text[i]`).
 */
function normalize(text: string): { text: string; at: number[] } {
  let out = ''
  const at: number[] = []
  let space = false
  for (let index = 0; index < text.length; index += 1) {
    const char = text[index]!
    if (SYNTAX.has(char)) {
      continue
    }
    if (/\s/.test(char)) {
      space = out.length > 0
      continue
    }
    if (space) {
      out += ' '
      at.push(index)
      space = false
    }
    out += char
    at.push(index)
  }
  return { text: out, at }
}

/** A textblock's text and the document position of each character. */
function blockText(node: ProseMirrorNode, pos: number): { text: string; positions: number[] } {
  let text = ''
  const positions: number[] = []
  node.descendants((child, offset) => {
    const start = pos + 1 + offset
    if (child.isText) {
      for (let index = 0; index < child.text!.length; index += 1) {
        positions.push(start + index)
      }
      text += child.text
    } else if (child.isInline && child.isLeaf) {
      // A line break (or an inline atom) reads as a space between words.
      positions.push(start)
      text += ' '
    }
    return true
  })
  return { text, positions }
}

/**
 * Where the passages sit in the document. Lines are found in order, each
 * after the one before, so a short line matches the passage's own
 * occurrence rather than an earlier look-alike.
 */
export function passageRanges(doc: ProseMirrorNode, passages: readonly string[]): Range[] {
  const blocks: { text: string; at: number[]; positions: number[] }[] = []
  doc.descendants((node, pos) => {
    if (!node.isTextblock) {
      return true
    }
    const { text, positions } = blockText(node, pos)
    const normalized = normalize(text)
    blocks.push({ text: normalized.text, at: normalized.at, positions })
    return false
  })
  const ranges: Range[] = []
  for (const passage of passages) {
    let block = 0
    let from = 0
    for (const line of passageLines(passage)) {
      for (let index = block; index < blocks.length; index += 1) {
        const candidate = blocks[index]!
        const found = candidate.text.indexOf(line, index === block ? from : 0)
        if (found === -1) {
          continue
        }
        const end = found + line.length - 1
        ranges.push({
          from: candidate.positions[candidate.at[found]!]!,
          to: candidate.positions[candidate.at[end]!]! + 1,
        })
        block = index
        from = end + 1
        break
      }
    }
  }
  return ranges.sort((a, b) => a.from - b.from)
}

function avatarDom(agent: string): HTMLElement {
  const root = document.createElement('span')
  root.className = 'kore-agent-mark'
  root.dataset['writing'] = 'false'
  root.contentEditable = 'false'
  root.title = `${agent} showed you this`
  root.append(agentAvatarElement(agent, 'xs', false))
  return root
}

function showDecorations(doc: ProseMirrorNode, mark: AgentShowMark): DecorationSet {
  const ranges = passageRanges(doc, mark.passages)
  const last = ranges.at(-1)
  if (last === undefined) {
    return DecorationSet.empty
  }
  return DecorationSet.create(doc, [
    ...ranges.map((range) =>
      Decoration.inline(range.from, range.to, { class: 'kore-agent-highlight' }),
    ),
    Decoration.widget(last.to, () => avatarDom(mark.agent), {
      side: 1,
      ignoreSelection: true,
      key: `agent-show-${mark.id}`,
    }),
  ])
}

/** Bring the first passage to the middle of whatever scrolls the note. */
function scrollToFirst(view: EditorView, mark: AgentShowMark): boolean {
  const first = passageRanges(view.state.doc, mark.passages)[0]
  if (first === undefined) {
    return false
  }
  const { node } = view.domAtPos(first.from)
  const element = node instanceof HTMLElement ? node : node.parentElement
  const reduced = window.matchMedia('(prefers-reduced-motion: reduce)').matches
  element?.scrollIntoView({ block: 'center', behavior: reduced ? 'auto' : 'smooth' })
  return true
}

/** One editor's show plugin and the handle that sets what it shows. */
export interface AgentShowController {
  readonly plugin: Plugin
  set(view: EditorView, mark: AgentShowMark | null): void
}

/**
 * The mark lives here, not in plugin state: the editor swaps its whole state
 * when the note's text loads, which would drop a mark set a moment before
 * (an agent's note opens and is lit in the same breath).
 */
export function createAgentShowController(): AgentShowController {
  let current: AgentShowMark | null = null
  let cache: { doc: ProseMirrorNode; mark: AgentShowMark; set: DecorationSet } | null = null
  let scrolledFor: number | null = null
  const dismiss = (): void => current?.onDismiss()

  const plugin = new Plugin({
    key: agentShowKey,
    view: () => ({
      // Once the passage is in the document (it may load after the mark),
      // scroll to it, after this frame's layout so the note has its height.
      update: (view) => {
        const mark = current
        if (mark === null || scrolledFor === mark.id) {
          return
        }
        if (passageRanges(view.state.doc, mark.passages).length > 0) {
          scrolledFor = mark.id
          requestAnimationFrame(() => {
            if (!view.isDestroyed) {
              scrollToFirst(view, mark)
            }
          })
        }
      },
    }),
    props: {
      // Free when nothing is shown; cached per document and request.
      decorations: (state) => {
        const mark = current
        if (mark === null) {
          return DecorationSet.empty
        }
        if (cache?.doc !== state.doc || cache.mark !== mark) {
          cache = { doc: state.doc, mark, set: showDecorations(state.doc, mark) }
        }
        return cache.set
      },
      // The user's own input is the "got it": typing, pasting, or Esc. A
      // reload of the file (the agent writing again) is not.
      handleDOMEvents: {
        beforeinput: () => {
          dismiss()
          return false
        },
      },
      handleKeyDown: (_view, event) => {
        if (event.key === 'Escape' && current !== null) {
          dismiss()
          return true
        }
        return false
      },
    },
  })

  return {
    plugin,
    set(view, mark) {
      current = mark
      if (!view.isDestroyed) {
        // An empty transaction redraws the decorations.
        view.dispatch(view.state.tr.setMeta(agentShowKey, true).setMeta('addToHistory', false))
      }
    },
  }
}
