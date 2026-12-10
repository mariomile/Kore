import type { Node as ProseMirrorNode } from '@prosekit/pm/model'
import { Plugin, PluginKey } from '@prosekit/pm/state'
import { Decoration, DecorationSet, type EditorView } from '@prosekit/pm/view'
import { agentAvatarElement } from '@/components/agent-presence/agent-avatar'

/**
 * An agent's lines, live. Lines that just arrived write themselves in (the
 * `kore-agent-ink` motion: they resolve from a blur in the accent and settle
 * into the page's ink), and the agent's avatar rides at the end of its last
 * line: with a caret and a turning ring while it writes, then still, opening
 * onto Undo on hover or tap. No bars, no washes: once the ink dries, the
 * text is the user's page again and only the small avatar says who wrote it.
 * Nothing is written to the file.
 */
export interface AgentLiveMark {
  readonly agent: string
  /** Every body line the agent added here this sitting, as Markdown. */
  readonly lines: readonly string[]
  /** The lines that arrived just now, which play the ink motion once. */
  readonly freshLines: readonly string[]
  readonly writing: boolean
  readonly onUndo: (() => void) | null
}

const agentLiveKey = new PluginKey<readonly AgentLiveMark[]>('kore-agent-live')

/** A textblock shorter than this never matches, so stray words stay plain. */
const MIN_MATCH_LENGTH = 3

function matches(text: string, lines: readonly string[]): boolean {
  return text.length >= MIN_MATCH_LENGTH && lines.some((line) => line.includes(text))
}

/** A button in a settled mark's drawer. */
export interface AgentMarkAction {
  readonly label: string
  readonly run: () => void
}

/**
 * The agent's avatar at the end of its lines: with a caret while it writes,
 * then a quiet handle that opens a drawer (its name, `detail`, and the
 * actions) on hover, focus or tap. Shared by live writes and agent ink, so
 * an agent's lines carry one sign however they got there. With `why` (the
 * reason the agent gave), a last "Why" button swaps the name for it.
 */
export function agentMarkElement(options: {
  agent: string
  writing: boolean
  detail?: string
  why?: string
  actions: readonly AgentMarkAction[]
}): HTMLElement {
  const { agent, writing, detail, why, actions } = options
  const root = document.createElement('span')
  root.className = 'kore-agent-mark'
  root.dataset['writing'] = writing ? 'true' : 'false'
  root.contentEditable = 'false'
  if (writing) {
    const caret = document.createElement('span')
    caret.className = 'kore-agent-caret'
    caret.setAttribute('aria-hidden', 'true')
    root.append(caret)
  }
  const avatar = agentAvatarElement(agent, 'xs', writing)
  if (writing || (actions.length === 0 && why === undefined)) {
    root.title = writing ? `${agent} is writing` : `Written by ${agent}`
    root.append(avatar)
    return root
  }
  // Settled: the avatar is a quiet handle that opens onto who wrote this and
  // the actions. Focusable so a tap (iPhone) or Tab opens it like hover does.
  root.tabIndex = 0
  root.setAttribute('role', 'group')
  root.setAttribute('aria-label', `Written by ${agent}`)
  const drawer = document.createElement('span')
  drawer.className = 'kore-agent-mark-drawer'
  const inner = document.createElement('span')
  inner.className = 'kore-agent-mark-drawer-inner'
  const name = document.createElement('span')
  name.className = 'kore-agent-mark-name'
  const who = detail === undefined ? agent : `${agent} · ${detail}`
  name.textContent = who
  const buttons = actions.map(({ label, run }) => markButton(label, run))
  if (why !== undefined) {
    const whyButton = markButton('Why', () => {
      const open = whyButton.getAttribute('aria-pressed') !== 'true'
      whyButton.setAttribute('aria-pressed', String(open))
      name.textContent = open ? `“${why}”` : who
      name.title = open ? why : ''
      // Held open by focus while it is read: a longer drawer can wrap the
      // line and slide out from under the pointer.
      root.dataset['pointerFocus'] = ''
      root.focus()
    })
    whyButton.setAttribute('aria-pressed', 'false')
    buttons.push(whyButton)
  }
  inner.append(name, ...buttons)
  const targets: (EventTarget | null)[] = buttons
  drawer.append(inner)
  // The editor would take the tap as a caret move; the mark keeps it, so a
  // tap opens the drawer the way hover does (a second tap elsewhere closes it).
  root.addEventListener('mousedown', (event) => {
    if (!targets.includes(event.target)) {
      event.preventDefault()
      root.dataset['pointerFocus'] = ''
      root.focus()
    }
  })
  root.addEventListener('blur', () => delete root.dataset['pointerFocus'])
  root.append(avatar, drawer)
  return root
}

/** A drawer button that keeps the editor's selection. */
function markButton(label: string, run: () => void): HTMLButtonElement {
  const button = document.createElement('button')
  button.type = 'button'
  button.className = 'kore-agent-mark-action'
  button.textContent = label
  button.addEventListener('mousedown', (event) => event.preventDefault())
  button.addEventListener('click', (event) => {
    event.preventDefault()
    run()
  })
  return button
}

function markDom(mark: AgentLiveMark): HTMLElement {
  return agentMarkElement({
    agent: mark.agent,
    writing: mark.writing,
    actions: mark.onUndo === null ? [] : [{ label: 'Undo', run: mark.onUndo }],
  })
}

export function agentLiveDecorations(
  doc: ProseMirrorNode,
  marks: readonly AgentLiveMark[],
): DecorationSet {
  const decorations: Decoration[] = []
  for (const mark of marks) {
    let last: { pos: number; size: number } | null = null
    doc.descendants((node, pos) => {
      if (!node.isTextblock) {
        return true
      }
      const text = node.textContent.trim()
      if (matches(text, mark.lines)) {
        if (matches(text, mark.freshLines)) {
          decorations.push(Decoration.node(pos, pos + node.nodeSize, { class: 'kore-agent-ink' }))
        }
        last = { pos, size: node.nodeSize }
      }
      return false
    })
    if (last !== null) {
      const { pos, size } = last as { pos: number; size: number }
      decorations.push(
        Decoration.widget(pos + size - 1, () => markDom(mark), {
          side: 1,
          ignoreSelection: true,
          stopEvent: () => true,
          key: `agent-mark-${mark.agent}-${mark.writing ? 'writing' : 'settled'}`,
        }),
      )
    }
  }
  return DecorationSet.create(doc, decorations)
}

export function createAgentLivePlugin(): Plugin<readonly AgentLiveMark[]> {
  let cache: {
    doc: ProseMirrorNode
    marks: readonly AgentLiveMark[]
    set: DecorationSet
  } | null = null
  return new Plugin<readonly AgentLiveMark[]>({
    key: agentLiveKey,
    state: {
      init: () => [],
      apply: (tr, previous) => {
        const next: unknown = tr.getMeta(agentLiveKey)
        return next === undefined ? previous : (next as readonly AgentLiveMark[])
      },
    },
    props: {
      // Matched against the current text, so a write that lands after its
      // marks (the editor reloads the file) is found without another round
      // trip; cached per document and marks, free when no agent wrote here.
      decorations: (state) => {
        const marks = agentLiveKey.getState(state) ?? []
        if (marks.length === 0) {
          return DecorationSet.empty
        }
        if (cache?.doc !== state.doc || cache.marks !== marks) {
          cache = { doc: state.doc, marks, set: agentLiveDecorations(state.doc, marks) }
        }
        return cache.set
      },
    },
  })
}

export function setAgentLiveMarks(view: EditorView, marks: readonly AgentLiveMark[]): void {
  if (view.isDestroyed || agentLiveKey.getState(view.state) === undefined) {
    return
  }
  view.dispatch(view.state.tr.setMeta(agentLiveKey, marks).setMeta('addToHistory', false))
}
