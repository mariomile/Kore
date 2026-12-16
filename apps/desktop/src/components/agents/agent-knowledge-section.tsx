import type { ReactElement, ReactNode } from 'react'
import { Book, ChevronRight, User, type Icon } from '@/components/icons'
import { AGENT_USER_MEMORY_PATH, ensureUserMemoryNote, errorMessage } from '@kore/core'
import { toast } from '@/components/ui/toast'
import { useGraph } from '@/providers/graph-provider'
import { useRouter } from '@/routing/router'
import { SettingsSection } from '@/components/settings/section'

/**
 * Open the About you profile (`agents/user.md`), seeding it first; shared by
 * the Mac section and the iPhone's Connect Agents page.
 */
export function useOpenAboutYou(): () => void {
  const { graph } = useGraph()
  const { navigate } = useRouter()
  const generation = graph?.generation ?? null
  return () => {
    if (generation === null) {
      return
    }
    ensureUserMemoryNote(generation).then(
      () => navigate({ kind: 'note', path: AGENT_USER_MEMORY_PATH }),
      (cause: unknown) => toast.add({ type: 'error', title: errorMessage(cause) }),
    )
  }
}

/**
 * Settings → Connect Agents → What they know about you: the two places every AI
 * reads before it answers. About you is the profile they keep about the user
 * (`agents/user.md`, seeded on first open); Memory is the facts, open loops
 * and sessions they save on their own. Both open as ordinary Kore screens.
 */
export function AgentKnowledgeSection(): ReactElement {
  const { navigate } = useRouter()
  const openAboutYou = useOpenAboutYou()

  return (
    <SettingsSection id="agent-knowledge">
      <ul className="flex flex-col p-1.5">
        <KnowledgeRow
          icon={User}
          title="About you"
          detail="Who you are and how you work. Your AIs keep it current."
          onOpen={openAboutYou}
        />
        <KnowledgeRow
          icon={Book}
          title="Memory"
          detail="Facts, open loops and sessions your AIs save on their own."
          onOpen={() => navigate({ kind: 'memory' })}
        />
      </ul>
    </SettingsSection>
  )
}

function KnowledgeRow({
  icon: RowIcon,
  title,
  detail,
  onOpen,
}: {
  icon: Icon
  title: string
  detail: ReactNode
  onOpen: () => void
}): ReactElement {
  return (
    <li>
      <button
        type="button"
        onClick={onOpen}
        className="flex min-h-14 w-full items-center gap-3 rounded-xl px-2.5 py-2 text-left transition-colors hover:bg-surface-hover"
      >
        <span className="flex size-8 shrink-0 items-center justify-center rounded-lg bg-surface text-text-secondary">
          <RowIcon aria-hidden className="size-4" />
        </span>
        <span className="flex min-w-0 flex-1 flex-col">
          <span className="truncate text-sm font-medium text-text">{title}</span>
          <span className="truncate text-xs text-text-muted">{detail}</span>
        </span>
        <ChevronRight aria-hidden className="size-4 shrink-0 text-text-muted" />
      </button>
    </li>
  )
}
