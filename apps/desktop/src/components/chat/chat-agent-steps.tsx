import { useState, type ComponentType, type MouseEvent, type ReactElement } from 'react'
import {
  agentStepTree,
  type AgentStepKind,
  type AgentStepNode,
  type AssistantPart,
  type ChatTurn,
} from '@kore/core'
import { isModEvent } from '@meowdown/core'
import {
  Bot,
  Checklist,
  ChevronDown,
  ChevronRight,
  Note,
  Pencil,
  Plug,
  Search,
  Sparkles,
} from '@/components/icons'
import { Spinner } from '@/components/ui/spinner'
import { useNoteLinkNavigation } from '@/hooks/use-note-link-navigation'
import { routeForPath } from '@/routing/route'
import { ChatActivityFold, ChatErrorDetail } from './chat-activity-fold'

type StepPart = Extract<AssistantPart, { kind: 'step' }>
type StepNode = AgentStepNode<StepPart>

interface ChatAgentStepsProps {
  /** One run of consecutive steps, in stream order (subagent steps included). */
  steps: readonly StepPart[]
  turnStatus: ChatTurn['status']
}

function isRunning(part: StepPart): boolean {
  return part.outcome === null
}

/** The step shown in a collapsed header while the run works: the newest running one. */
function currentStep(steps: readonly StepPart[]): StepPart | null {
  for (let index = steps.length - 1; index >= 0; index -= 1) {
    const step = steps[index]
    if (step !== undefined && isRunning(step)) {
      return step
    }
  }
  return null
}

const STEP_ICONS: Record<AgentStepKind, ComponentType<{ className?: string }>> = {
  read: Note,
  write: Pencil,
  search: Search,
  plan: Checklist,
  subagent: Bot,
  mcp: Plug,
  other: Sparkles,
}

function StepIcon({ kind }: { kind: AgentStepKind }): ReactElement {
  const Icon = STEP_ICONS[kind]
  return <Icon aria-hidden className="size-3.5 shrink-0" />
}

function StepDetail({ part }: { part: StepPart }): ReactElement | null {
  const navigate = useNoteLinkNavigation()
  const path = part.step.notePath
  if (part.step.detail === null) {
    return null
  }
  if (path === null) {
    return <span className="min-w-0 truncate text-text-muted">{part.step.detail}</span>
  }
  return (
    <button
      type="button"
      title={path}
      onClick={(event: MouseEvent<HTMLButtonElement>) => {
        navigate({
          target: routeForPath(path),
          openInSplit: isModEvent(event),
        })
      }}
      className="min-w-0 truncate text-left text-text-muted underline-offset-2 hover:text-text hover:underline"
    >
      {path}
    </button>
  )
}

function StepOutcome({
  part,
  open,
  onToggle,
}: {
  part: StepPart
  open: boolean
  onToggle: () => void
}): ReactElement | null {
  if (part.outcome?.error != null) {
    // A failed step stays as quiet as the rest: the agent usually works
    // around it, so its error opens on a click instead of leading in red.
    const Chevron = open ? ChevronDown : ChevronRight
    return (
      <button
        type="button"
        aria-expanded={open}
        onClick={onToggle}
        className="inline-flex shrink-0 items-center gap-0.5 rounded-md text-text-muted hover:text-text"
      >
        · didn’t work
        <Chevron aria-hidden className="size-3.5" />
      </button>
    )
  }
  if (part.outcome?.summary != null) {
    return <span className="shrink-0 text-text-muted">· {part.outcome.summary}</span>
  }
  return null
}

/** A failed step's error, once its row is opened. */
function StepError({ part }: { part: StepPart }): ReactElement | null {
  const error = part.outcome?.error
  if (error == null) {
    return null
  }
  return <ChatErrorDetail error={error} className="ml-5" />
}

function StepRow({ part }: { part: StepPart }): ReactElement {
  const [open, setOpen] = useState(false)
  return (
    <li className="flex min-w-0 flex-col gap-1">
      <div className="kore-chat-activity flex min-w-0 items-center gap-1.5 text-xs text-text-muted">
        {isRunning(part) ? (
          <Spinner className="size-3.5 shrink-0" />
        ) : (
          <StepIcon kind={part.step.kind} />
        )}
        <span className="shrink-0 text-text">{part.step.label}</span>
        <StepDetail part={part} />
        <StepOutcome part={part} open={open} onToggle={() => setOpen(!open)} />
      </div>
      {open ? <StepError part={part} /> : null}
    </li>
  )
}

/** A subagent: its own card, with the steps it ran nested inside. */
function SubagentCard({ node }: { node: StepNode }): ReactElement {
  const part = node.item
  const [open, setOpen] = useState(false)
  return (
    <li className="flex min-w-0 flex-col gap-1.5 rounded-lg border border-border bg-surface px-2.5 py-2">
      <div className="kore-chat-activity flex min-w-0 items-center gap-1.5 text-xs">
        {isRunning(part) ? (
          <Spinner className="size-3.5 shrink-0" />
        ) : (
          <Bot aria-hidden className="size-3.5 shrink-0 text-text-muted" />
        )}
        <span className="shrink-0 font-medium text-text">{part.step.label}</span>
        {part.step.detail !== null ? (
          <span className="min-w-0 truncate text-text-muted">{part.step.detail}</span>
        ) : null}
        <StepOutcome part={part} open={open} onToggle={() => setOpen(!open)} />
      </div>
      {open ? <StepError part={part} /> : null}
      {node.children.length > 0 ? (
        <ul className="ml-1.5 flex min-w-0 flex-col gap-1 border-l border-border pl-2.5">
          {node.children.map((child) => (
            <StepNodeItem key={child.item.step.id} node={child} />
          ))}
        </ul>
      ) : null}
    </li>
  )
}

/** One step: a subagent's card, or a plain row. */
function StepNodeItem({ node }: { node: StepNode }): ReactElement {
  return node.item.step.kind === 'subagent' ? (
    <SubagentCard node={node} />
  ) : (
    <StepRow part={node.item} />
  )
}

/**
 * The tool activity a CLI engine ran in its own loop, as one collapsible
 * block: "Working" with the live step while the run is busy, "Worked · N
 * steps" once it settles. Open while the turn streams so the user watches
 * the agent work, folded once it is done; a click overrides either way.
 * Subagents render as cards holding their own steps.
 */
export function ChatAgentSteps({ steps, turnStatus }: ChatAgentStepsProps): ReactElement {
  const live = turnStatus === 'streaming' ? currentStep(steps) : null
  return (
    <ChatActivityFold
      count={steps.length}
      failed={steps.filter((part) => part.outcome?.error != null).length}
      working={live !== null}
      liveLabel={
        live === null
          ? null
          : `${live.step.label}${live.step.detail !== null ? ` ${live.step.detail}` : ''}`
      }
      turnStatus={turnStatus}
      label="Agent steps"
    >
      {agentStepTree(steps).map((node) => (
        <StepNodeItem key={node.item.step.id} node={node} />
      ))}
    </ChatActivityFold>
  )
}
