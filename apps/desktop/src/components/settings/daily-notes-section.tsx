import type { ReactElement } from 'react'
import { dailyPath, getVaultLayout } from '@kore/core'
import { CalendarDays } from '@/components/icons'
import { useToday } from '@/lib/use-today'
import { CommitInput } from './commit-input'
import { InlineRow } from './inline-row'
import { SettingsSection } from './section'

const CONTROL_CLASS = 'w-60 shrink-0'

/**
 * MOCK (look review only, nothing is saved): where this vault's daily notes
 * live and how they are named, as Kore found them, with the file today's
 * note maps to. Editing a field will override what Kore detected.
 */
export function DailyNotesSection(): ReactElement {
  const layout = getVaultLayout()
  const today = dailyPath(useToday())
  const source = layout.obsidian ? 'Obsidian' : 'Kore'

  return (
    <SettingsSection id="daily-notes">
      <div className="px-4 py-3.5">
        <div className="mb-3 flex items-center gap-2 text-xs text-text-muted">
          <CalendarDays className="size-4 shrink-0 text-text-secondary" />
          <span>
            Found in this vault’s <span className="font-medium text-text">{source}</span> settings
          </span>
        </div>
        <InlineRow label="Folder" description="Where daily notes live. Empty means the vault root.">
          <CommitInput
            aria-label="Daily notes folder"
            value={layout.dailyFolder}
            placeholder="Vault root"
            onCommit={() => null}
            className={CONTROL_CLASS}
          />
        </InlineRow>
        <InlineRow
          label="File name"
          description="YYYY, MM, DD, MMMM, dddd and the rest of Obsidian’s date tokens."
          className="mt-3"
        >
          <CommitInput
            aria-label="Daily note file name"
            value={layout.dailyFormat}
            onCommit={() => null}
            className={`${CONTROL_CLASS} font-mono text-xs md:text-xs`}
          />
        </InlineRow>
        <div className="mt-3 flex items-center justify-between gap-4 rounded-md bg-surface-sunken px-2.5 py-1.5 text-[11px]">
          <span className="min-w-0 truncate font-mono text-text-secondary" title={today}>
            Today → {today}
          </span>
          <span className="shrink-0 text-text-muted">/ makes a subfolder</span>
        </div>
      </div>
    </SettingsSection>
  )
}
