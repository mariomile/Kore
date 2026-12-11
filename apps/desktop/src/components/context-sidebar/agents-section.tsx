import { useMemo, type ReactElement } from 'react'
import { agentTouches, noteFileStem, type AgentTouch } from '@kore/core'
import { AgentAvatar } from '@/components/agent-presence/agent-avatar'
import { useRecentActivity } from '@/hooks/use-recent-activity'
import { formatRecencyLabel } from '@/lib/dates'
import { useSettings } from '@/providers/settings-provider'
import { SidebarSection } from './sidebar-section'

/** How far back the section looks: a week of work, like the mock's "this week". */
const WEEK_MS = 7 * 24 * 60 * 60 * 1000
/** Rows shown; older runs are one click away in History. */
const MAX_ROWS = 3

type AgentsScope = { kind: 'note'; path: string } | { kind: 'folder'; path: string }

/**
 * "Agents": which agents worked on this page this week, when, and the reason
 * they gave (`Kore-Why`), each with its real logo. On a note, one row per run;
 * on a folder, one row per agent with how many of its notes it touched. Read
 * from the backup's commit log (the same read as agent ink), so it needs no
 * store of its own. Hidden when no agent touched the page this week.
 */
export function AgentsSection({ scope }: { scope: AgentsScope }): ReactElement | null {
  const { commits, readAtMs } = useRecentActivity()
  const { settings } = useSettings()
  const touches = useMemo(() => {
    const prefix = `${scope.path}/`
    const matches =
      scope.kind === 'note'
        ? (path: string) => path === scope.path
        : (path: string) => path.startsWith(prefix)
    return agentTouches(commits, matches, readAtMs - WEEK_MS)
  }, [commits, readAtMs, scope.kind, scope.path])

  const rows = scope.kind === 'note' ? noteRows(touches) : folderRows(touches)
  if (rows.length === 0) {
    return null
  }
  return (
    <SidebarSection
      storageKey="agents"
      title={scope.kind === 'note' ? 'Agents' : 'Agents in this folder'}
    >
      <ul className="flex flex-col gap-1">
        {rows.slice(0, MAX_ROWS).map((row) => (
          <li key={row.key} className="flex items-start gap-2.5 px-2 py-1">
            <AgentAvatar agent={row.agent} size="sm" working={false} className="mt-0.5" />
            <span className="flex min-w-0 flex-1 flex-col">
              <span className="text-[13px] leading-snug text-text-secondary">
                <span className="font-medium text-text">{row.agent}</span> {row.action}
              </span>
              <span className="text-2xs text-text-muted">
                {formatRecencyLabel(row.endMs, settings)}
                {row.detail === null ? null : ` · ${row.detail}`}
              </span>
              {row.why === null ? null : (
                <span className="mt-0.5 text-xs leading-snug text-text-secondary">
                  Why: {row.why}
                </span>
              )}
            </span>
          </li>
        ))}
      </ul>
    </SidebarSection>
  )
}

interface AgentRow {
  key: string
  agent: string
  action: string
  endMs: number
  detail: string | null
  why: string | null
}

function noteRows(touches: readonly AgentTouch[]): AgentRow[] {
  return touches.map((touch) => ({
    key: `${touch.agent} ${touch.endMs}`,
    agent: touch.agent,
    action: touch.notes.some((note) => note.kind === 'added') ? 'created this note' : 'edited it',
    endMs: touch.endMs,
    detail: null,
    why: touch.why,
  }))
}

/** One row per agent: the notes it touched under the folder, newest run first. */
function folderRows(touches: readonly AgentTouch[]): AgentRow[] {
  const byAgent = new Map<string, { endMs: number; paths: Set<string>; why: string | null }>()
  for (const touch of touches) {
    const entry = byAgent.get(touch.agent) ?? {
      endMs: touch.endMs,
      paths: new Set<string>(),
      why: touch.why,
    }
    for (const note of touch.notes) entry.paths.add(note.path)
    byAgent.set(touch.agent, entry)
  }
  return [...byAgent].map(([agent, { endMs, paths, why }]) => ({
    key: agent,
    agent,
    action: `worked on ${paths.size} ${paths.size === 1 ? 'note' : 'notes'}`,
    endMs,
    detail: [...paths]
      .slice(0, 2)
      .map((path) => noteFileStem(path))
      .join(', '),
    why,
  }))
}
