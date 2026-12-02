import type { ReactElement } from 'react'
import { Check } from '@/components/icons'
import { useKitScript } from '@/components/memory/use-memory'
import { SettingsField } from '@/components/settings/field'
import { Button } from '@/components/ui/button'

/**
 * The vault's cyber-brain kit (Plan 35), when it has one: Kore's chat and
 * `kore mcp` write memory by running the vault's own script, and only the
 * script content the user allowed here runs. A synced edit to the script
 * takes the permission back until it is allowed again. When Kore ships a
 * newer kit, the same field offers the update Memory offers.
 */
export function AgentsMemoryKitField(): ReactElement | null {
  const kit = useKitScript()
  const { status } = kit
  if (status == null) {
    return null
  }

  return (
    <SettingsField
      legend="Memory (cyber-brain)"
      description={`This vault keeps memory with cyber-brain ${status.version}. Kore’s chat and kore mcp write facts, loops and decisions by running the vault’s own script, the same one every other agent uses.`}
    >
      <div className="mt-2 flex flex-col gap-2 text-xs">
        <p className="truncate font-mono text-text-muted" title={status.script}>
          {status.script} · {status.digest.slice(0, 12)}
        </p>
        {status.trust === 'trusted' ? (
          <span className="inline-flex items-center gap-1 text-text-secondary">
            <Check aria-hidden className="size-3.5" />
            Allowed to run
          </span>
        ) : (
          <div className="flex flex-col items-start gap-2">
            <p className="text-text-secondary">
              {status.trust === 'new'
                ? 'Kore hasn’t run this script on this Mac yet. Memory writes wait until you allow it.'
                : 'The script changed since you allowed it (a sync or an edit). Memory writes wait until you allow this version.'}
            </p>
            <Button size="xs" disabled={kit.busy} onClick={() => void kit.allow(status.digest)}>
              Allow this script
            </Button>
          </div>
        )}
        {kit.updateAvailable ? (
          <div className="flex flex-col items-start gap-2">
            <p className="text-text-secondary">
              Kore ships cyber-brain {status.bundled}. Updating changes only the kit’s scripts and
              skills: your notes and your part of AGENTS.md stay as they are.
            </p>
            <Button size="xs" disabled={kit.busy} onClick={() => void kit.update()}>
              {kit.busy ? 'Updating…' : `Update to ${status.bundled}`}
            </Button>
          </div>
        ) : null}
        {kit.error !== null ? <p className="text-destructive">{kit.error}</p> : null}
      </div>
    </SettingsField>
  )
}
