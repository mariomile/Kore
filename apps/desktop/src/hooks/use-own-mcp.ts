import { useCallback } from 'react'
import { useGraph } from '@/providers/graph-provider'
import { useSettings } from '@/providers/settings-provider'

interface OwnMcpValue {
  /** Whether the open vault's chat also loads the user's own MCP setup. */
  enabled: boolean
  /** Opt the open vault in or out; applied instantly, persisted with settings. */
  setEnabled: (enabled: boolean) => void
}

/**
 * The open vault's opt-in to the user's own MCP servers and connectors in
 * Kore chat, backed by the `ownMcpVaults` settings list (vault root paths).
 * Off for a vault that is not listed, and with no vault open.
 */
export function useOwnMcp(): OwnMcpValue {
  const { settings, updateSettingsWith } = useSettings()
  const root = useGraph().graph?.root ?? null
  const enabled = root !== null && settings.ownMcpVaults.includes(root)

  const setEnabled = useCallback(
    (next: boolean) => {
      if (root === null) {
        return
      }
      updateSettingsWith((current) => {
        const others = current.ownMcpVaults.filter((entry) => entry !== root)
        return { ownMcpVaults: next ? [...others, root] : others }
      })
    },
    [root, updateSettingsWith],
  )

  return { enabled, setEnabled }
}
