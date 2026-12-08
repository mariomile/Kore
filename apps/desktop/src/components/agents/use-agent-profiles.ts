import { useCallback, useEffect } from 'react'
import { useQuery, useQueryClient } from '@tanstack/react-query'
import {
  AGENTS_DIR,
  listAgentProfiles,
  resolveAgentProfile,
  type AgentProfile,
  type FileChange,
} from '@kore/core'
import { useFileChanges } from '@/lib/use-file-changes'
import { useGraph } from '@/providers/graph-provider'
import { useSettings } from '@/providers/settings-provider'

const PROFILES_QUERY = 'agent-profiles'

/** Whether a change batch touches an agent's files (a soul edited, a folder moved). */
function touchesAgents(changes: readonly FileChange[]): boolean {
  return changes.some((change) => change.path.startsWith(`${AGENTS_DIR}/`))
}

/**
 * The vault's agent profiles (`agents/<slug>/`), shared by the Personalities
 * list, the chat's active-agent chip and the Automations "runs as" picker.
 * Kept live: any write under `agents/` (the user editing a soul, an agent
 * renaming itself) refetches, so a new name shows everywhere at once.
 */
export function useAgentProfiles(): {
  profiles: AgentProfile[]
  pending: boolean
  refresh: () => void
} {
  const { graph } = useGraph()
  const queryClient = useQueryClient()
  const queryKey = [PROFILES_QUERY, graph?.root]
  const query = useQuery({ queryKey, queryFn: listAgentProfiles })
  const refresh = useCallback(() => {
    void queryClient.invalidateQueries({ queryKey: [PROFILES_QUERY] })
  }, [queryClient])
  useFileChanges(
    useCallback(
      (changes: FileChange[]) => {
        if (touchesAgents(changes)) {
          refresh()
        }
      },
      [refresh],
    ),
  )
  return { profiles: query.data ?? [], pending: query.isPending, refresh }
}

/**
 * The active agent as the user sees it: its profile (display name from the
 * soul's H1), or null for the plain assistant. When the stored slug points
 * at a folder that moved (the agent renamed itself), the setting follows the
 * profile it became, so the chip, the list and the chat agree again.
 */
export function useActiveAgentProfile(): {
  slug: string | null
  profile: AgentProfile | null
} {
  const { settings, updateSettings } = useSettings()
  const { profiles, pending } = useAgentProfiles()
  const slug = settings.activeAgentProfile
  const profile = resolveAgentProfile(profiles, slug)
  const healedSlug = profile?.slug ?? null
  useEffect(() => {
    if (!pending && slug !== null && healedSlug !== null && healedSlug !== slug) {
      updateSettings({ activeAgentProfile: healedSlug })
    }
  }, [pending, slug, healedSlug, updateSettings])
  return { slug, profile }
}
