import { useState, type ReactElement } from 'react'
import { dailySetupProblem } from '@kore/core'
import { InlineAlert } from '@/components/inline-alert'
import { Button } from '@/components/ui/button'
import { Drawer, DrawerBody, DrawerContent, DrawerTitle } from '@/components/ui/drawer'
import { Input } from '@/components/ui/input'
import { useDailyNotesSetup, type DailyNotesSetup } from '@/hooks/use-daily-notes-setup'
import { SettingsGroup, SettingsNavRow } from '@/mobile/settings-list'

/**
 * Settings → Daily notes on iPhone: the vault's daily folder and file name
 * as Kore found them, and a sheet to change both, the Mac section's twin.
 */
export function MobileDailyNotesGroup(): ReactElement {
  const setup = useDailyNotesSetup()
  const [open, setOpen] = useState(false)
  return (
    <>
      <SettingsGroup header="Daily notes" footer={`${setup.sourceLabel}. Today: ${setup.today}`}>
        <SettingsNavRow
          label="Folder"
          value={setup.folder === '' ? 'Vault root' : setup.folder}
          onPress={() => setOpen(true)}
        />
        <SettingsNavRow label="File name" value={setup.format} onPress={() => setOpen(true)} />
      </SettingsGroup>
      <Drawer open={open} onOpenChange={setOpen}>
        <DrawerContent aria-label="Daily notes">
          {open ? <DailyNotesSheet setup={setup} onClose={() => setOpen(false)} /> : null}
        </DrawerContent>
      </Drawer>
    </>
  )
}

function DailyNotesSheet({
  setup,
  onClose,
}: {
  setup: DailyNotesSetup
  onClose: () => void
}): ReactElement {
  const [folder, setFolder] = useState(setup.folder)
  const [format, setFormat] = useState(setup.format)
  const problem = dailySetupProblem({ folder, format })

  return (
    <>
      <DrawerTitle>Daily notes</DrawerTitle>
      <DrawerBody>
        <label className="flex flex-col gap-1.5 text-sm font-medium">
          Folder
          <Input
            value={folder}
            placeholder="Vault root"
            autoCapitalize="off"
            autoCorrect="off"
            onChange={(event) => setFolder(event.target.value)}
          />
        </label>
        <label className="flex flex-col gap-1.5 text-sm font-medium">
          File name
          <Input
            value={format}
            autoCapitalize="off"
            autoCorrect="off"
            className="font-mono"
            onChange={(event) => setFormat(event.target.value)}
          />
        </label>
        <p className="text-[13px] text-text-muted">
          YYYY, MM, DD, MMMM, dddd and the rest of Obsidian’s date tokens. A / makes a subfolder.
        </p>
        {problem !== null ? <InlineAlert tone="warning">{problem}</InlineAlert> : null}
        <div className="flex justify-end gap-2">
          {setup.custom ? (
            <Button
              type="button"
              variant="ghost"
              onClick={() => {
                setup.reset()
                onClose()
              }}
            >
              Use what Kore finds
            </Button>
          ) : null}
          <Button
            type="button"
            disabled={problem !== null}
            onClick={() => {
              setup.save({ folder, format })
              onClose()
            }}
          >
            Save
          </Button>
        </div>
      </DrawerBody>
    </>
  )
}
