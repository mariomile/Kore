import { useState, type ReactElement } from 'react'
import { format } from 'date-fns'
import { agentInkSummary, type InkedSitting } from '@kore/core'
import { UndoSittingDialog } from '@/components/activity/undo-sitting-dialog'
import { AgentAvatar } from '@/components/agent-presence/agent-avatar'
import { CheckCircle, Eye, Undo } from '@/components/icons'
import { Button } from '@/components/ui/button'
import { useAgentInk } from '@/hooks/use-agent-ink'
import { keepAgentRuns } from '@/lib/agent-ink-kept'
import { formatTimeOfDay } from '@/lib/dates'
import { useToday } from '@/lib/use-today'
import { useGraph } from '@/providers/graph-provider'
import { useSettings } from '@/providers/settings-provider'
import { useRouter } from '@/routing/router'

/**
 * Agent ink's digest over today's daily note: what agents did since you
 * last worked, one sentence per agent, with the way to look (Activity), to
 * keep it all (the marks on its lines go too) or, for a single run, to undo
 * it. Shows nothing when no agent worked since.
 */
export function AwayCard({ className }: { className?: string }): ReactElement | null {
  const { away } = useAgentInk()
  return away.length === 0 ? null : <Card away={away} className={className} />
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
  const [undoing, setUndoing] = useState(false)
  const agents = [...new Set(away.map((sitting) => sitting.author.name))]
  const startMs = Math.min(...away.map((sitting) => sitting.startMs))
  const time = formatTimeOfDay(new Date(startMs), settings.timeFormat)
  const since = format(startMs, 'yyyy-MM-dd') === today ? time : `yesterday ${time}`
  const single = away.length === 1 ? away[0]! : null

  return (
    <div className={className}>
      <section
        aria-label="While you were away"
        className="mb-5 flex flex-col gap-2 rounded-2xl bg-surface-sunken p-4"
      >
        <header className="flex items-center gap-2 text-xs text-text-muted">
          <span className="flex -space-x-1">
            {agents.map((agent) => (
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
          {single !== null && graph !== null ? (
            <Button variant="outline" size="sm" onClick={() => setUndoing(true)}>
              <Undo aria-hidden />
              Undo
            </Button>
          ) : null}
        </div>
      </section>
      {undoing && single !== null && graph !== null ? (
        <UndoSittingDialog
          sitting={single}
          authorName={single.author.name}
          generation={graph.generation}
          onClose={() => setUndoing(false)}
        />
      ) : null}
    </div>
  )
}
