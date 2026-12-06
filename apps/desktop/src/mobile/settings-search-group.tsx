import { useId, useState, type ReactElement } from 'react'
import { Button } from '@/components/ui/button'
import {
  Dialog,
  DialogClose,
  DialogContent,
  DialogDescription,
  DialogFooter,
  DialogTitle,
} from '@/components/ui/dialog'
import {
  ensureEmbeddingsVisibly,
  retryFailedEmbeddings,
  useEmbeddingBackfillProgress,
} from '@/lib/semantic'
import {
  allowMeteredModelDownload,
  modelDownloadNeedsConsent,
  useWaitingForUnmeteredNetwork,
} from '@/lib/semantic-download'
import { semanticSearchPhase, semanticSearchStatusLabel } from '@/lib/semantic-phase'
import { useEmbedStatus } from '@/lib/use-embed-status'
import {
  SettingsActionRow,
  SettingsGroup,
  SettingsSwitchRow,
  SettingsValueRow,
} from '@/mobile/settings-list'
import { useSettings } from '@/providers/settings-provider'

const DESCRIPTION =
  'Find notes by meaning in search and chat, in any language. It runs on this iPhone. Turning it on downloads a model of about 330 MB once.'

/**
 * Semantic search on iPhone (Plan 09), the mobile leg of the Mac's Search
 * settings: the opt-in switch, the model download and the first indexing
 * pass as one status row. Turning it on over cellular, a hotspot or Low Data
 * Mode asks first; the automatic load waits for Wi-Fi meanwhile, with a
 * "Download now" row to skip the wait.
 */
export function MobileSearchGroup(): ReactElement {
  const { settings, updateSettings } = useSettings()
  const enabled = settings.semanticSearchEnabled
  const status = useEmbedStatus(enabled)
  const waitingForUnmetered = useWaitingForUnmeteredNetwork()
  const progress = useEmbeddingBackfillProgress()
  const phase = semanticSearchPhase({ enabled, status, waitingForUnmetered, progress })
  const footerId = useId()
  /** What to run once the user agrees to a metered download; null = no question open. */
  const [pendingConsent, setPendingConsent] = useState<(() => void) | null>(null)

  const turnOn = (): void => {
    updateSettings({ semanticSearchEnabled: true })
    // The sync loads an untouched runtime; a failed one retries only on an
    // explicit action like this.
    void retryFailedEmbeddings()
  }
  const reload = (): void => {
    void ensureEmbeddingsVisibly()
  }
  const askFirst = async (load: () => void): Promise<void> => {
    if (await modelDownloadNeedsConsent()) {
      setPendingConsent(() => load)
      return
    }
    load()
  }

  return (
    <>
      <SettingsGroup
        header="Search"
        footer={phase.kind === 'failed' ? `Couldn’t load the model: ${phase.message}` : DESCRIPTION}
        footerId={footerId}
      >
        <SettingsSwitchRow
          label="Semantic search"
          checked={enabled}
          descriptionId={footerId}
          onCheckedChange={(checked) => {
            if (checked) {
              void askFirst(turnOn)
            } else {
              updateSettings({ semanticSearchEnabled: false })
            }
          }}
        />
        {phase.kind !== 'off' ? (
          <SettingsValueRow label="Status" value={semanticSearchStatusLabel(phase)} />
        ) : null}
        {phase.kind === 'waiting' ? (
          <SettingsActionRow
            label="Download now"
            onPress={() => {
              allowMeteredModelDownload()
              reload()
            }}
          />
        ) : null}
        {phase.kind === 'failed' ? (
          <SettingsActionRow label="Try again" onPress={() => void askFirst(reload)} />
        ) : null}
      </SettingsGroup>
      <Dialog
        open={pendingConsent !== null}
        onOpenChange={(open) => {
          if (!open) {
            setPendingConsent(null)
          }
        }}
      >
        <DialogContent>
          <DialogTitle>Download over cellular?</DialogTitle>
          <DialogDescription>
            Semantic search downloads a model of about 330 MB. On Wi-Fi it downloads without asking.
          </DialogDescription>
          <DialogFooter>
            <DialogClose render={<Button variant="ghost">Not now</Button>} />
            <Button
              onClick={() => {
                const load = pendingConsent
                setPendingConsent(null)
                allowMeteredModelDownload()
                load?.()
              }}
            >
              Download
            </Button>
          </DialogFooter>
        </DialogContent>
      </Dialog>
    </>
  )
}
