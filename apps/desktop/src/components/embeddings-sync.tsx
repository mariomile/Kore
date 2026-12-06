import { useEffect, useRef, useState } from 'react'
import { embedNote, embedRelease, embedRemove, isNotePath, subscribeIndexApplied } from '@kore/core'
import { useDocumentVisible } from '@/hooks/use-document-visible'
import { isMobileSurface } from '@/lib/platform-surface'
import { backfillEmbeddingsVisibly, consumeLegacySemanticOptIn } from '@/lib/semantic'
import { ensureEmbeddingsWhenUnmetered } from '@/lib/semantic-download'
import {
  clearSemanticExclusions,
  loadSemanticExclusions,
  useSemanticExclusions,
} from '@/lib/semantic-exclusions'
import { useEmbedStatus } from '@/lib/use-embed-status'
import { whenUserQuiet } from '@/lib/user-activity'
import { isMainWindow } from '@/lib/windows/window-role'
import { useGraph } from '@/providers/graph-provider'
import { useSettings } from '@/providers/settings-provider'

/**
 * Quiet period after the last applied change before live follow-up embeds.
 * Every autosave lands here about a second after a typing pause; embedding on
 * each one put a burst of model inference right on top of the next keystrokes.
 * Waiting for a real pause costs nothing (semantic results for a note being
 * written can trail by a few seconds) and coalesces a writing session into
 * one embed per note.
 */
export const FOLLOW_QUIET_MS = 5_000

/**
 * How long the keyboard and the scroll must rest before embedding runs. The
 * backfill visits every note at each launch and a model change re-embeds the
 * whole vault: minutes of reading, parsing and inference that nobody is
 * waiting for, so they give way to whatever the user is doing in the window.
 */
const USER_QUIET_MS = 2_000

function yieldToUser(): Promise<void> {
  return whenUserQuiet(USER_QUIET_MS)
}

/**
 * Keeps embeddings in sync with the graph (Plan 09). Renders nothing; mounted
 * once per workspace. Three jobs:
 *
 * - load the model whenever `semanticSearchEnabled` is on and the runtime is
 *   untouched — at launch for users who opted in earlier (the cache makes
 *   that instant) and the moment the setting flips on (the one place the
 *   first download starts);
 * - run one incremental backfill per graph-open once `ready` **and** the
 *   index session has finished reconciling — starting earlier hash-skips
 *   against an empty projection and leaves semantic search empty;
 * - follow the index: changed notes re-embed, deleted notes drop vectors.
 *   Work is serialized on one queue so passes can't interleave, and live
 *   follow-ups coalesce by path so a burst of watcher batches cannot grow
 *   an unbounded `.then` chain.
 *
 * It also owns the vault's excluded folders (`lib/semantic-exclusions`): read
 * on every vault open, and waited for before any embedding work. Changing the
 * list restarts the backfill, which drops the vectors of newly excluded
 * folders and embeds the ones let back in.
 *
 * The follow trigger is `subscribeIndexApplied` — the post-apply signal — not
 * the raw watcher stream, for two reasons. Ordering: `embed_apply` drops
 * chunks for paths without a `notes` row, so embedding a brand-new note off
 * the raw file event could race its index apply and lose the chunks until the
 * next backfill; post-apply, the row is always there. Coverage: asset
 * description writes re-index their referencing notes *outside* the watcher
 * pipeline (`reindexNotesReferencing` emits the same signal), and those notes
 * must re-embed for the description text to reach semantic search.
 *
 * Once initialized, synchronization outlives model residency: edits wake an
 * unloaded model, while idle unload/reload does not trigger another backfill.
 * Disabling the setting or changing graphs cancels work at batch boundaries.
 * All of it waits while the user types or scrolls ({@link USER_QUIET_MS}).
 *
 * On the iPhone, leaving the screen counts as disabled and releases the
 * model: iOS gives a background app no GPU, and kills one holding less memory
 * later. Coming back runs the incremental backfill again, which picks up what
 * changed meanwhile. The first download waits for an unmetered network
 * (`lib/semantic-download`) unless the user agreed to a metered one.
 */
export function EmbeddingsSync({
  followQuietMs = FOLLOW_QUIET_MS,
}: {
  /** Override for tests; production uses {@link FOLLOW_QUIET_MS}. */
  followQuietMs?: number
} = {}): null {
  const { graph, indexGeneration, indexReady } = useGraph()
  const { settings, updateSettings } = useSettings()
  const status = useEmbedStatus()
  const queue = useRef<Promise<void>>(Promise.resolve())
  const [previousModelId, setPreviousModelId] = useState<string | null>(null)
  const modelId =
    status.status === 'ready' || status.status === 'unloaded'
      ? status.model
      : status.status === 'loading'
        ? previousModelId
        : null
  if (modelId !== previousModelId) {
    setPreviousModelId(modelId)
  }

  // embed_apply/embed_remove are gated on the INDEX session generation, not
  // the file-write generation in GraphInfo — the counters are independent.
  const generation = indexGeneration
  const root = graph?.root ?? null
  // Main window only: a secondary note window loading the model and
  // re-embedding on the same watcher stream would duplicate every write.
  const visible = useDocumentVisible()
  const pausedInBackground = isMobileSurface() && !visible
  const enabled = settings.semanticSearchEnabled && isMainWindow() && !pausedInBackground
  const fileGeneration = graph?.generation ?? null
  const excludedFolders = useSemanticExclusions()

  useEffect(() => {
    if (fileGeneration === null || !isMainWindow()) {
      return
    }
    let active = true
    void loadSemanticExclusions(fileGeneration, () => !active)
    return () => {
      active = false
      clearSemanticExclusions()
    }
  }, [fileGeneration, root])

  // The opt-in predates the settings document (it lived in localStorage);
  // carry it over once so those users keep semantic search across the move.
  useEffect(() => {
    if (consumeLegacySemanticOptIn()) {
      updateSettings({ semanticSearchEnabled: true })
    }
  }, [updateSettings])

  // Load while enabled and untouched. Deliberately not retried on `failed`:
  // an automatic loop would hammer a broken download — recovery rides the
  // explicit enable/retry actions instead (see retryFailedEmbeddings).
  useEffect(() => {
    if (enabled && status.status === 'uninitialized') {
      void ensureEmbeddingsWhenUnmetered()
    }
  }, [enabled, status.status])

  // The phone left the screen: the work above is torn down with `enabled`;
  // let the model go too. One busy with a last embed stays until next time.
  useEffect(() => {
    if (pausedInBackground && settings.semanticSearchEnabled) {
      void embedRelease().catch(() => {})
    }
  }, [pausedInBackground, settings.semanticSearchEnabled])

  // One backfill per (graph, model) once ready, then live post-apply
  // follow-up. `enabled` is part of the gate so a mid-session disable tears
  // this down: pending queue items see `active` go false and skip, and the
  // subscription drops.
  useEffect(() => {
    if (
      !enabled ||
      generation === null ||
      root === null ||
      modelId === null ||
      !indexReady ||
      excludedFolders === null
    ) {
      return
    }
    let active = true
    const pendingFollow = new Map<string, { kind: 'upsert' | 'remove'; retried: boolean }>()
    /** A drain is queued and has not started; its snapshot will include later changes. */
    let drainQueued = false
    let quietTimer: ReturnType<typeof setTimeout> | undefined

    // Trailing debounce: each change restarts the quiet period, so a run of
    // autosaves while typing turns into one drain after the pause.
    const scheduleFollow = (): void => {
      clearTimeout(quietTimer)
      quietTimer = setTimeout(() => {
        quietTimer = undefined
        if (active && !drainQueued) {
          drainQueued = true
          queue.current = queue.current.then(drainFollow).catch((cause) => {
            // A rejection here must not poison the queue (later change items
            // chain off this promise) nor masquerade as a per-change failure.
            console.error('embedding sync failed:', cause)
          })
        }
      }, followQuietMs)
    }

    // One snapshot per drain, never a loop: changes that land while it waits
    // behind the backfill or runs (the user typing again) keep their own
    // quiet period instead of being embedded on top of the keystrokes.
    const drainFollow = async (): Promise<void> => {
      drainQueued = false
      if (quietTimer !== undefined) {
        return // newer changes restarted the quiet period; its timer drains
      }
      const jobs = [...pendingFollow]
      pendingFollow.clear()
      for (const [path, job] of jobs) {
        if (!active) {
          return
        }
        try {
          if (job.kind === 'remove') {
            await embedRemove(path, generation)
          } else {
            await embedNote({
              path,
              generation,
              modelId,
              isStale: () => !active,
              excludedFolders,
              yieldToUser,
            })
          }
        } catch (cause) {
          if (!active || pendingFollow.has(path)) {
            continue
          }
          // Retry once in the next drain, without overwriting a newer change
          // (in particular, a deletion arriving during an upsert).
          if (!job.retried) {
            pendingFollow.set(path, { ...job, retried: true })
          } else {
            console.error(`embedding sync failed for ${path}:`, cause)
          }
        }
      }
      if (active && pendingFollow.size > 0 && quietTimer === undefined) {
        scheduleFollow() // retries, with no newer change already scheduling one
      }
    }

    queue.current = queue.current
      .then(() => {
        if (!active) {
          return
        }
        return backfillEmbeddingsVisibly({
          generation,
          modelId,
          isStale: () => !active,
          excludedFolders,
          yieldToUser,
        }).then(() => {})
      })
      .catch((cause) => {
        // A rejection here must not poison the queue (later change items
        // chain off this promise) nor masquerade as a per-change failure.
        console.error('embedding backfill failed:', cause)
      })

    const unlisten = subscribeIndexApplied((changes, appliedGeneration) => {
      if (!active || appliedGeneration !== generation) {
        return // torn down, or a delayed emit from a superseded index session
      }
      for (const change of changes) {
        if (!isNotePath(change.path)) {
          continue // asset-file changes ride the same batches — never embedded
        }
        pendingFollow.set(change.path, {
          kind: change.kind === 'remove' ? 'remove' : 'upsert',
          retried: false,
        })
      }
      if (pendingFollow.size > 0) {
        scheduleFollow()
      }
    })

    return () => {
      active = false
      clearTimeout(quietTimer)
      pendingFollow.clear()
      unlisten()
    }
  }, [enabled, generation, root, modelId, indexReady, followQuietMs, excludedFolders])

  return null
}
