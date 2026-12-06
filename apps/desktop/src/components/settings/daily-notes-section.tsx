import { useState, type ReactElement } from 'react'
import { CalendarDays } from '@/components/icons'
import { InlineAlert } from '@/components/inline-alert'
import { Button } from '@/components/ui/button'
import { useDailyNotesSetup } from '@/hooks/use-daily-notes-setup'
import { cn } from '@/lib/utils'
import { CommitInput } from './commit-input'
import { InlineRow } from './inline-row'
import { SettingsSection } from './section'

const CONTROL_CLASS = 'w-60 shrink-0'

/**
 * Where this vault's daily notes live and how they are named: what Kore
 * found (Obsidian settings, the vault's own files, or its default), with
 * the file today's note maps to, and the user's override.
 */
export function DailyNotesSection(): ReactElement {
  const setup = useDailyNotesSetup()
  const [problem, setProblem] = useState<string | null>(null)

  return (
    <SettingsSection id="daily-notes">
      <div className="px-4 py-3.5">
        <div className="mb-3 flex min-h-7 items-center justify-between gap-4">
          <div className="flex min-w-0 items-center gap-2 text-xs text-text-muted">
            <CalendarDays className="size-4 shrink-0 text-text-secondary" />
            <span className="truncate">{setup.sourceLabel}</span>
          </div>
          {setup.custom ? (
            <Button variant="ghost" size="sm" onClick={setup.reset}>
              Use what Kore finds
            </Button>
          ) : null}
        </div>
        <InlineRow label="Folder" description="Where daily notes live. Empty means the vault root.">
          <CommitInput
            aria-label="Daily notes folder"
            value={setup.folder}
            placeholder="Vault root"
            onCommit={(folder) => setup.save({ folder })}
            onProblem={setProblem}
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
            value={setup.format}
            onCommit={(format) => setup.save({ format })}
            onProblem={setProblem}
            className={cn(CONTROL_CLASS, 'font-mono text-xs md:text-xs')}
          />
        </InlineRow>
        <div className="mt-3 flex items-center justify-between gap-4 rounded-md bg-surface-sunken px-2.5 py-1.5 text-[11px]">
          <span className="min-w-0 truncate font-mono text-text-secondary" title={setup.today}>
            Today → {setup.today}
          </span>
          <span className="shrink-0 text-text-muted">/ makes a subfolder</span>
        </div>
        {problem !== null ? (
          <InlineAlert tone="warning" className="mt-3">
            {problem}
          </InlineAlert>
        ) : null}
      </div>
    </SettingsSection>
  )
}
