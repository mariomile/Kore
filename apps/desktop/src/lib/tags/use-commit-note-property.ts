import { useCallback } from 'react'
import { errorMessage, subscribeIndexApplied } from '@kore/core'
import { toast } from '@/components/ui/toast'
import { commitNoteFrontmatter } from '@/lib/note-frontmatter'
import { invalidateIndexQueries } from '@/lib/query-client'
import { showWrittenProperties } from '@/lib/tags/show-written-properties'
import { useGraph } from '@/providers/graph-provider'

/**
 * Refresh the index-backed queries as soon as the *next* applied batch lands
 * — the write's own re-index. The streaming path throttles invalidations
 * (3s window), which is right for sync bursts but leaves a just-edited cell
 * stale mid-editing-burst; a direct user action deserves the immediate
 * refresh, and post-apply is the first moment a refetch can see the new row.
 * The subscription self-cleans after one batch (or a 5s safety timeout, for
 * a write the indexer coalesced into nothing).
 */
export function invalidateOnNextIndexApply(): void {
  const cleanup = (): void => {
    clearTimeout(timeout)
    unsubscribe()
  }
  const unsubscribe = subscribeIndexApplied(() => {
    cleanup()
    invalidateIndexQueries()
  })
  const timeout = setTimeout(cleanup, 5_000)
}

/**
 * Persist property values into a note's frontmatter (TDR 0005) in one patch,
 * so a multi-key write (a positional board drop: lane value + rank) lands
 * atomically, and shows in every cached view before the write lands
 * ({@link showWrittenProperties}). Routes through the session-or-disk patch channel; the
 * reserved-key guard lives in `frontmatterPatchToYaml`, so no caller can
 * clobber app metadata. Rejects with the failure, for a caller that shows it
 * (the chat's change card); {@link useCommitNoteProperties} toasts instead.
 */
export function useWriteNoteProperties(): (
  path: string,
  values: Record<string, unknown>,
) => Promise<void> {
  const { graph } = useGraph()
  const generation = graph?.generation ?? null
  const root = graph?.root ?? null
  return useCallback(
    async (path: string, values: Record<string, unknown>) => {
      if (generation === null || root === null) {
        throw new Error('No vault is open.')
      }
      // Every view shows the new value now; the re-index confirms it, and a
      // failed write refetches the indexed truth back.
      await showWrittenProperties(root, path, values)
      try {
        await commitNoteFrontmatter(path, { properties: values }, generation)
      } catch (error) {
        invalidateIndexQueries()
        throw error
      }
      invalidateOnNextIndexApply()
    },
    [generation, root],
  )
}

/**
 * {@link useWriteNoteProperties} fire-and-forget: the shared commit for
 * Collection cells, the board, and the note properties panel. The watcher's
 * re-index refreshes every reader; a failed write toasts.
 */
export function useCommitNoteProperties(): (path: string, values: Record<string, unknown>) => void {
  const { graph } = useGraph()
  const writeProperties = useWriteNoteProperties()
  const open = graph !== null
  return useCallback(
    (path: string, values: Record<string, unknown>) => {
      if (!open) {
        return
      }
      writeProperties(path, values).catch((error: unknown) => {
        toast.add({
          type: 'error',
          title: "Couldn't save the property",
          description: errorMessage(error),
        })
      })
    },
    [open, writeProperties],
  )
}

/** {@link useCommitNoteProperties} for the common one-key case. */
export function useCommitNoteProperty(): (path: string, key: string, value: unknown) => void {
  const commitProperties = useCommitNoteProperties()
  return useCallback(
    (path: string, key: string, value: unknown) => commitProperties(path, { [key]: value }),
    [commitProperties],
  )
}
