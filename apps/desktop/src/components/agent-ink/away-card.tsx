import { useMemo, useState, useSyncExternalStore, type ReactElement } from 'react'
import { format } from 'date-fns'
import { agentInkSummary, awayRuns, type InkedSitting } from '@kore/core'
import { UndoSittingDialog } from '@/components/activity/undo-sitting-dialog'
import { AgentAvatar } from '@/components/agent-presence/agent-avatar'
import { CheckCircle, Eye, Undo } from '@/components/icons'
import { Button } from '@/components/ui/button'
import {
  DropdownMenu,
  DropdownMenuContent,
  DropdownMenuItem,
  DropdownMenuTrigger,
} from '@/components/ui/dropdown-menu'
import { useAgentInk } from '@/hooks/use-agent-ink'
import { useMemoryKitFolder } from '@/hooks/use-memory-kit'
import { keepAgentRuns } from '@/lib/agent-ink-kept'
import { formatTimeOfDay } from '@/lib/dates'
import { ownerLastWrote } from '@/lib/owner-last-wrote'
import { useToday } from '@/lib/use-today'
import { useGraph } from '@/providers/graph-provider'
import { useSettings } from '@/providers/settings-provider'
import { useRouter } from '@/routing/router'

/**
 * Agent ink's digest over today's daily note: what agents did since you
 * last wrote in Kore, one sentence per agent, with the way to look
 * (Activity), to keep it all (the marks on its lines go too) or to undo one
 * agent's work. Shows nothing when no agent worked since.
 */
export function AwayCard({ className }: { className?: string }): ReactElement | null {
  const { sittings, ownerCommitMs } = useAgentInk()
  const lastWrote = useSyncExternalStore(ownerLastWrote.subscribe, ownerLastWrote.get)
  const kit = useMemoryKitFolder()
  const away = useMemo(
    () => awayRuns(sittings, lastWrote ?? ownerCommitMs, kit),
    [sittings, lastWrote, ownerCommitMs, kit],
  )
  return away.length === 0 ? null : <Card away={away} className={className} />
}

/** The away runs per agent, in the order agents last worked. */
function byAgent(away: readonly InkedSitting[]): [string, InkedSitting[]][] {
  const agents = new Map<string, InkedSitting[]>()
  for (const sitting of away) {
    agents.set(sitting.author.name, [...(agents.get(sitting.author.name) ?? []), sitting])
  }
  return [...agents]
}

function Card({
  away,
  className,
}: {
  away: readonly InkedSitting[]
  className?: string | undefined
}): ReactElement {
  const { navigate } = useRouter()
  const { graph } = useGraph()
  const { settings } = useSettings()
  const today = useToday()
  const [undoing, setUndoing] = useState<[string, InkedSitting[]] | null>(null)
  const agents = byAgent(away)
  const startMs = Math.min(...away.map((sitting) => sitting.startMs))
  const time = formatTimeOfDay(new Date(startMs), settings.timeFormat)
  const since = format(startMs, 'yyyy-MM-dd') === today ? time : `yesterday ${time}`

  return (
    <div className={className}>
      <section
        aria-label="While you were away"
        className="mb-5 flex flex-col gap-2 rounded-2xl bg-surface-sunken p-4"
      >
        <header className="flex items-center gap-2 text-xs text-text-muted">
          <span className="flex -space-x-1">
            {agents.map(([agent]) => (
              <AgentAvatar key={agent} agent={agent} size="xs" working={false} />
            ))}
          </span>
          While you were away · since {since}
        </header>
        <p className="text-sm text-text">{agentInkSummary(away).join(' ')}</p>
        <div className="flex flex-wrap gap-1.5 pt-1">
          <Button variant="outline" size="sm" onClick={() => navigate({ kind: 'activity' })}>
            <Eye aria-hidden />
            See changes
          </Button>
          <Button
            variant="outline"
            size="sm"
            onClick={() => keepAgentRuns(away.map((sitting) => sitting.id))}
          >
            <CheckCircle aria-hidden />
            Keep
          </Button>
          {graph === null ? null : agents.length === 1 ? (
            <Button variant="outline" size="sm" onClick={() => setUndoing(agents[0]!)}>
              <Undo aria-hidden />
              Undo
            </Button>
          ) : (
            <DropdownMenu>
              <DropdownMenuTrigger
                render={
                  <Button variant="outline" size="sm">
                    <Undo aria-hidden />
                    Undo
                  </Button>
                }
              />
              <DropdownMenuContent align="start" sideOffset={6} className="min-w-40">
                {agents.map((entry) => (
                  <DropdownMenuItem key={entry[0]} onClick={() => setUndoing(entry)}>
                    <AgentAvatar agent={entry[0]} size="xs" working={false} />
                    {entry[0]}
                  </DropdownMenuItem>
                ))}
              </DropdownMenuContent>
            </DropdownMenu>
          )}
        </div>
      </section>
      {undoing !== null && graph !== null ? (
        <UndoSittingDialog
          sittings={undoing[1]}
          authorName={undoing[0]}
          generation={graph.generation}
          onClose={() => setUndoing(null)}
        />
      ) : null}
    </div>
  )
}
