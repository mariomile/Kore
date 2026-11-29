import { useState, type ReactElement } from 'react'
import { errorMessage, isDeletionPause } from '@kore/core'
import { ConnectGithubDrawer } from '@/mobile/connect-github-drawer'
import { SettingsActionRow, SettingsGroup, SettingsValueRow } from '@/mobile/settings-list'
import { useGithubSyncSummary } from '@/mobile/use-github-sync-summary'
import { useSyncContext } from '@/providers/sync-provider'

/**
 * The iPhone's GitHub sync group: the connected repository and its live
 * status, connecting GitHub for a local vault (iCloud vaults sync through the
 * container instead, Plan 21), the yes to a paused mass deletion, and
 * disconnecting.
 */
export function MobileGithubSyncGroup(): ReactElement {
  const sync = useSyncContext()
  const backup = sync?.backup ?? null
  const { repo, status, canConnect } = useGithubSyncSummary()
  const [disconnecting, setDisconnecting] = useState(false)
  const [confirmingDeletions, setConfirmingDeletions] = useState(false)
  const [connectOpen, setConnectOpen] = useState(false)

  /** The user's yes to a sync paused before a mass deletion. */
  async function confirmDeletions(): Promise<void> {
    if (sync === null) {
      return
    }
    setConfirmingDeletions(true)
    try {
      await sync.confirmDeletions()
    } finally {
      setConfirmingDeletions(false)
    }
  }

  // Stop backing this vault up and forget the GitHub credential (one vault
  // per device — unlinking is signing out). The local clone stays; the
  // controller restarts into its disconnected state, and re-connecting
  // re-onboards.
  async function disconnect(): Promise<void> {
    if (sync === null) {
      return
    }
    setDisconnecting(true)
    try {
      await sync.disconnectGraph()
      await sync.signOut()
    } catch (err) {
      console.error('GitHub disconnect failed:', errorMessage(err))
    } finally {
      setDisconnecting(false)
    }
  }

  return (
    <>
      <SettingsGroup
        header="GitHub"
        footer={
          canConnect ? 'Sync notes with Kore on your other devices.' : (status?.detail ?? null)
        }
      >
        {repo !== null ? (
          <SettingsValueRow label="Repository" value={`${repo.owner}/${repo.name}`} />
        ) : null}
        {status !== null ? <SettingsValueRow label="Status" value={status.label} /> : null}
        {canConnect ? (
          <SettingsActionRow label="Connect GitHub" onPress={() => setConnectOpen(true)} />
        ) : null}
        {backup?.phase === 'connected' && isDeletionPause(backup.status) ? (
          <SettingsActionRow
            label="Delete files anyway"
            tone="destructive"
            pending={confirmingDeletions}
            onPress={() => void confirmDeletions()}
          />
        ) : null}
        {repo !== null ? (
          <SettingsActionRow
            label="Disconnect GitHub"
            tone="destructive"
            pending={disconnecting}
            onPress={() => void disconnect()}
          />
        ) : null}
      </SettingsGroup>
      <ConnectGithubDrawer open={connectOpen} onOpenChange={setConnectOpen} />
    </>
  )
}
