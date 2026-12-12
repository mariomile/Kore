import { Decoration } from '@prosekit/pm/view'
import { agentAvatarElement } from '@/components/agent-presence/agent-avatar'

/**
 * The one sign an agent's lines carry, however they got there: a live write
 * (`agent-live-plugin.ts`) or agent ink from the backup history
 * (`line-authors-plugin.ts`). Its avatar sits after the last block of the
 * lines, and once settled opens onto who wrote them and what can be done.
 */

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

/**
 * The decoration that puts an agent's mark after position `end` (the end of
 * the last block it wrote): outside the selection, and keeping its own
 * clicks away from the editor.
 */
export function agentMarkWidget(end: number, render: () => HTMLElement, key: string): Decoration {
  return Decoration.widget(end, render, {
    side: 1,
    ignoreSelection: true,
    stopEvent: () => true,
    key,
  })
}
