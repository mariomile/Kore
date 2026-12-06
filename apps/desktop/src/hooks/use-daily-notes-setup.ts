import { useState } from 'react'
import {
  dailyPath,
  dailySetupProblem,
  errorMessage,
  getVaultLayout,
  loadVaultLayout,
  saveDailySetup,
  type DailySetup,
  type DailySource,
} from '@kore/core'
import { toast } from '@/components/ui/toast'
import { useToday } from '@/lib/use-today'
import { useGraph } from '@/providers/graph-provider'

/** Where the vault's daily notes came from, as the settings say it. */
const SOURCE_LABELS: Record<DailySource, string> = {
  kore: 'Kore’s own layout',
  obsidian: 'Found in this vault’s Obsidian settings',
  files: 'Found among this vault’s notes',
  custom: 'Set by you',
}

export interface DailyNotesSetup {
  readonly folder: string
  readonly format: string
  readonly sourceLabel: string
  /** The user changed what Kore found; {@link reset} goes back to it. */
  readonly custom: boolean
  /** Graph-relative path of today's daily note under this setup. */
  readonly today: string
  /** Store a change; returns why it can't be used, or `null`. */
  readonly save: (change: Partial<DailySetup>) => string | null
  /** Forget the user's choice and go back to what Kore finds. */
  readonly reset: () => void
}

/**
 * Settings → Daily notes on Mac and iPhone: the open vault's daily folder
 * and format, and the one way to change them. A change lands in
 * `.kore.json` (every device and the CLI read it), is adopted at once, and
 * the index re-derives which notes are dailies in the background.
 */
export function useDailyNotesSetup(): DailyNotesSetup {
  const { graph, refreshIndex } = useGraph()
  const [layout, setLayout] = useState(getVaultLayout)
  const isoToday = useToday()

  const apply = (setup: DailySetup | null): void => {
    if (graph === null) {
      return
    }
    void (async () => {
      await saveDailySetup(setup, graph.generation)
      setLayout(await loadVaultLayout(graph.generation))
      refreshIndex()
    })().catch((cause: unknown) => {
      toast.add({ title: 'Daily notes not changed', description: errorMessage(cause) })
    })
  }

  return {
    folder: layout.dailyFolder,
    format: layout.dailyFormat,
    sourceLabel: SOURCE_LABELS[layout.dailySource],
    custom: layout.dailySource === 'custom',
    today: dailyPath(isoToday, layout),
    save: (change) => {
      const setup = { folder: layout.dailyFolder, format: layout.dailyFormat, ...change }
      if (setup.folder === layout.dailyFolder && setup.format === layout.dailyFormat) {
        return null
      }
      const problem = dailySetupProblem(setup)
      if (problem === null) {
        apply(setup)
      }
      return problem
    },
    reset: () => apply(null),
  }
}
