import type { ReactElement } from 'react'
import { Refresh } from '@/components/icons'
import { useKitScript } from '@/components/memory/use-memory'
import { Button } from '@/components/ui/button'
import { toast } from '@/components/ui/toast'
import { cn } from '@/lib/utils'

/**
 * "Update memory" on the Mac: when Kore ships a newer cyber-brain kit than
 * the vault runs, one tap installs it with the kit's own `upgrade`. Only
 * the kit's files change (scripts, skills, SPEC, the managed block of
 * AGENTS.md); notes and the user's part of AGENTS.md stay as they are.
 * Renders nothing when the vault is current or has no kit.
 */
export function MemoryKitUpdate({ className }: { className?: string }): ReactElement | null {
  const kit = useKitScript()
  if (!kit.updateAvailable || kit.status == null) return null
  const { version, bundled } = kit.status

  async function update(): Promise<void> {
    if (await kit.update()) {
      toast.add({ type: 'success', title: `Memory updated to cyber-brain ${bundled}` })
    }
  }

  return (
    <div
      className={cn(
        'flex items-center gap-3 rounded-2xl bg-surface-hover py-3 pr-3 pl-3',
        className,
      )}
    >
      <span className="flex size-9 flex-none items-center justify-center rounded-full bg-accent-soft text-accent">
        <Refresh aria-hidden className="size-4.5" />
      </span>
      <div className="min-w-0 flex-1">
        <p className="text-sm font-medium text-text">cyber-brain {bundled} is ready</p>
        <p className="text-xs text-text-muted">
          {kit.error ??
            `This vault runs ${version}. Updating changes only the kit’s scripts and skills: your notes and your part of AGENTS.md stay as they are.`}
        </p>
      </div>
      <Button size="xs" disabled={kit.busy} onClick={() => void update()}>
        {kit.busy ? 'Updating…' : 'Update memory'}
      </Button>
    </div>
  )
}
