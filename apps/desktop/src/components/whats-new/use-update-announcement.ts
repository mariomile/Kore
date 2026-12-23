import { getAppVersion, isUpdateSince, releasesSince } from '@kore/core'
import { APP_NAME } from '@/lib/app-name'
import { useBridgeReady } from '@/hooks/use-bridge-ready'
import { useMainWindowEffect } from '@/hooks/use-main-window-effect'
import { toast } from '@/components/ui/toast'
import { loadChangelog } from '@/lib/changelog'
import { marketingVersion } from '@/lib/marketing-version'
import { openWhatsNew } from './whats-new-store'

/** The version this device last launched, so the next launch can tell it was updated. */
export const LAST_SEEN_VERSION_KEY = 'kore.whats-new.last-seen-version'

function readLastSeen(): string | null {
  try {
    return localStorage.getItem(LAST_SEEN_VERSION_KEY)
  } catch {
    return null
  }
}

function writeLastSeen(version: string): void {
  try {
    localStorage.setItem(LAST_SEEN_VERSION_KEY, version)
  } catch {
    // Storage is unavailable: the next launch simply announces nothing.
  }
}

/**
 * Announces an update once per launch, from the main window of either
 * surface, as soon as the bridge can report the version.
 */
export function useUpdateAnnouncement(): void {
  const bridgeReady = useBridgeReady()
  useMainWindowEffect(() => {
    if (!bridgeReady) {
      return
    }
    announceUpdate().catch((cause: unknown) => {
      console.error('update announcement failed:', cause)
    })
  }, [bridgeReady])
}

/**
 * When Kore runs a newer version
 * than it did last time, a toast says so with its headline change and opens
 * "What's new" on the releases since. A first launch only records the
 * version, and an update with no user-facing changes stays quiet.
 */
async function announceUpdate(): Promise<void> {
  const current = marketingVersion(await getAppVersion())
  const lastSeen = readLastSeen()
  writeLastSeen(current)
  if (!isUpdateSince(lastSeen, current)) {
    return
  }
  const fresh = releasesSince(await loadChangelog(), lastSeen, current)
  const changes = fresh.flatMap((release) => release.groups.flatMap((group) => group.items))
  const headline = changes[0]
  if (headline === undefined) {
    return
  }
  const id = toast.add({
    title: `${APP_NAME} updated to ${current}`,
    description: changes.length > 1 ? `${headline} · and ${changes.length - 1} more` : headline,
    timeout: 12_000,
    actionProps: {
      children: 'What’s new',
      onClick: () => {
        toast.close(id)
        openWhatsNew(lastSeen)
      },
    },
  })
}
