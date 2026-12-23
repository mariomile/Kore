import { useCallback, useEffect, useRef, useState } from 'react'
import {
  CONNECTOR_SYNC_EVERY,
  CONNECTORS,
  connectConnector,
  connectorById,
  disconnectConnector,
  errorMessage,
  hasBridge,
  isConnectorConnected,
  normalizeConnectorFolder,
  normalizeConnectorPattern,
  normalizeDailyHeading,
  parseConnectorTags,
  type Connector,
  type ConnectorId,
  type ConnectorSettings,
  type ConnectorSyncEvery,
} from '@kore/core'
import { APP_NAME } from '@/lib/app-name'
import type { ConnectorRunStatus } from '@/lib/connector-controller'
import { formatDateTime, type DateTimePrefs } from '@/lib/dates'
import { providerFetch } from '@/lib/provider-fetch'
import { useConnectorSync } from '@/providers/connector-sync-provider'
import { useSettings } from '@/providers/settings-provider'

/** One connector as the settings surfaces render it. */
export interface ConnectorView {
  readonly connector: Connector
  readonly settings: ConnectorSettings
  /** Whether a credential is stored; `null` while the keychain read is pending. */
  readonly connected: boolean | null
  readonly running: boolean
  readonly status: ConnectorRunStatus | undefined
}

export interface UseConnectorsResult {
  readonly items: readonly ConnectorView[]
  /**
   * Verify and store a credential, then turn the connector on. Without
   * `importHistory` only items from now on are imported. Throws on rejection.
   */
  connect(id: ConnectorId, token: string, importHistory: boolean): Promise<void>
  /** Forget the credential and turn the connector off. */
  disconnect(id: ConnectorId): Promise<void>
  setEnabled(id: ConnectorId, enabled: boolean): void
  /** Save the destination folder; returns an error message for an unusable one. */
  setFolder(id: ConnectorId, folder: string): string | null
  /** Save the file name pattern; returns an error message for an unusable one. */
  setPattern(id: ConnectorId, pattern: string): string | null
  /** Save the tags new notes carry (comma-separated); empty restores the default. Never rejects. */
  setTags(id: ConnectorId, tags: string): null
  /** When automatic syncs run. */
  setSyncEvery(id: ConnectorId, every: ConnectorSyncEvery): void
  /** Turn one of the connector's content switches on or off. */
  setOption(id: ConnectorId, key: string, on: boolean): void
  /** Turn the daily-note links on or off. */
  setDailyLink(id: ConnectorId, on: boolean): void
  /** Save the daily-note heading; empty restores the default. Never rejects. */
  setDailyHeading(id: ConnectorId, heading: string): null
  /** Sync this connector now, whatever its frequency. */
  syncNow(id: ConnectorId): void
}

const SYNC_EVERY_LABELS: Record<ConnectorSyncEvery, string> = {
  5: 'Every 5 minutes',
  15: 'Every 15 minutes',
  30: 'Every 30 minutes',
  60: 'Every hour',
  launch: `When ${APP_NAME} opens`,
  manual: 'Only when I ask',
}

/**
 * The frequency choices as the pickers list them. `key` is the value as a
 * string, what a `<select>` or a Select item carries.
 */
export const SYNC_EVERY_OPTIONS: readonly {
  value: ConnectorSyncEvery
  key: string
  label: string
}[] = CONNECTOR_SYNC_EVERY.map((value) => ({
  value,
  key: String(value),
  label: SYNC_EVERY_LABELS[value],
}))

/** The label of a frequency choice. */
export function syncEveryLabel(every: ConnectorSyncEvery): string {
  return SYNC_EVERY_LABELS[every]
}

/** The frequency a picker's `key` stands for, or `undefined` for a stray one. */
export function syncEveryFromKey(key: string): ConnectorSyncEvery | undefined {
  return SYNC_EVERY_OPTIONS.find((option) => option.key === key)?.value
}

/**
 * Connector state and actions shared by the desktop settings section and the
 * mobile settings drawer. The credential lives in the keychain; where notes
 * land, their content, the frequency and the daily link live in the vault
 * (`.kore.json`, shared by every device); whether this device syncs and its
 * sync window are its own settings.
 */
export function useConnectors(): UseConnectorsResult {
  const { settings: deviceSettings, updateSettingsWith, whenSettingsLoaded } = useSettings()
  const { snapshot, syncNow, connectors, updateConnector } = useConnectorSync()
  // Outside the sync provider (tests, a bare harness) the device's own settings.
  const settings = connectors ?? deviceSettings.connectors
  const [connected, setConnected] = useState<Partial<Record<ConnectorId, boolean>>>({})
  // A sync requested together with a settings change runs once that change
  // is committed, so the loop sees the connector as enabled.
  const syncRequested = useRef<ConnectorId | null>(null)
  useEffect(() => {
    const requested = syncRequested.current
    if (requested !== null) {
      syncRequested.current = null
      syncNow(requested)
    }
  })

  useEffect(() => {
    if (!hasBridge()) {
      return // browser dev: no keychain
    }
    let cancelled = false
    void Promise.all(
      CONNECTORS.map(async (connector) => {
        // An unreadable keychain reads as "not connected": the user can
        // re-enter the credential, and a sync would fail on it anyway.
        const isConnected = await isConnectorConnected(connector.id).catch(() => false)
        return [connector.id, isConnected] as const
      }),
    ).then((entries) => {
      if (!cancelled) {
        setConnected(Object.fromEntries(entries))
      }
    })
    return () => {
      cancelled = true
    }
  }, [])

  const inProvider = connectors != null
  const patch = useCallback(
    (id: ConnectorId, change: Partial<ConnectorSettings>) => {
      if (inProvider) {
        updateConnector(id, change)
        return
      }
      updateSettingsWith((current) => ({
        connectors: { ...current.connectors, [id]: { ...current.connectors[id], ...change } },
      }))
    },
    [inProvider, updateConnector, updateSettingsWith],
  )

  const connect = useCallback(
    async (id: ConnectorId, token: string, importHistory: boolean) => {
      await whenSettingsLoaded()
      await connectConnector(id, token, providerFetch)
      setConnected((current) => ({ ...current, [id]: true }))
      patch(id, {
        enabled: true,
        lastSyncedAt: null,
        importFrom: importHistory ? null : new Date().toISOString(),
      })
      syncRequested.current = id
    },
    [patch, whenSettingsLoaded],
  )

  const disconnect = useCallback(
    async (id: ConnectorId) => {
      await disconnectConnector(id)
      setConnected((current) => ({ ...current, [id]: false }))
      patch(id, { enabled: false, lastSyncedAt: null, importFrom: null })
    },
    [patch],
  )

  const setFolder = useCallback(
    (id: ConnectorId, folder: string): string | null => {
      try {
        const normalized = normalizeConnectorFolder(folder)
        patch(id, { folder: normalized === connectorById(id).defaultFolder ? null : normalized })
        return null
      } catch (cause) {
        return errorMessage(cause)
      }
    },
    [patch],
  )

  const setPattern = useCallback(
    (id: ConnectorId, pattern: string): string | null => {
      const connector = connectorById(id)
      try {
        const normalized = normalizeConnectorPattern(pattern, connector)
        patch(id, { pattern: normalized === connector.defaultPattern ? null : normalized })
        return null
      } catch (cause) {
        return errorMessage(cause)
      }
    },
    [patch],
  )

  const setTags = useCallback(
    (id: ConnectorId, tags: string): null => {
      const parsed = parseConnectorTags(tags)
      patch(id, { tags: parsed.length === 0 ? null : parsed })
      return null
    },
    [patch],
  )

  const items = CONNECTORS.map((connector) => ({
    connector,
    settings: settings[connector.id],
    connected: connected[connector.id] ?? null,
    running: snapshot.running === connector.id,
    status: snapshot.statuses[connector.id],
  }))

  return {
    items,
    connect,
    disconnect,
    setEnabled: (id, enabled) => patch(id, { enabled }),
    setFolder,
    setPattern,
    setTags,
    setSyncEvery: (id, syncEvery) => patch(id, { syncEvery }),
    setOption: (id, key, on) => patch(id, { options: { ...settings[id].options, [key]: on } }),
    setDailyLink: (id, dailyLink) => patch(id, { dailyLink }),
    setDailyHeading: (id, heading) => {
      patch(id, { dailyHeading: normalizeDailyHeading(heading, connectorById(id)) })
      return null
    },
    syncNow,
  }
}

/** One line describing a connector's sync state. */
export function connectorStatusText(view: ConnectorView, prefs: DateTimePrefs): string {
  if (view.running) {
    return 'Syncing…'
  }
  if (view.status?.kind === 'failed') {
    return view.status.message
  }
  if (view.status?.kind === 'synced') {
    const { created, updated } = view.status
    if (created === 0 && updated === 0) {
      return 'Up to date'
    }
    return [
      created > 0 ? `${created} new ${created === 1 ? 'note' : 'notes'}` : null,
      updated > 0 ? `${updated} updated` : null,
    ]
      .filter((part) => part !== null)
      .join(', ')
  }
  if (view.settings.lastSyncedAt !== null) {
    return `Last synced ${formatDateTime(Date.parse(view.settings.lastSyncedAt), prefs)}`
  }
  return view.settings.enabled ? 'Waiting for the first sync' : 'Off'
}
