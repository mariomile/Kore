import { useState } from 'react'
import { useQuery, useQueryClient } from '@tanstack/react-query'
import {
  connectMcpClient,
  errorMessage,
  mcpClientConnection,
  mcpClientServers,
  mcpClientSetup,
  type McpClientConnection,
  type McpClientId,
} from '@kore/core'
import type { MacAgent } from './agent-destinations'

/** What the steps say once an app has Kore, until it is reopened. */
export const RESTART_HINT: Record<McpClientId, string> = {
  'claude-desktop': 'Quit and reopen Claude Desktop to use it.',
  'claude-code': 'New Claude Code sessions use it.',
  cursor: 'Reopen Cursor to use it.',
}

const SERVERS_KEY = ['mcp-client-servers']

export interface LocalApps {
  /** The `kore` CLI to start; null until known. */
  cliPath: string | null
  /** Its entry in the app's own config; null while unknown, and always for Codex. */
  stateOf: (app: MacAgent) => McpClientConnection | null
  /** Write Kore into the app's own config. */
  connect: (app: MacAgent) => Promise<void>
  /** The command or file that adds Kore by hand. */
  manualSetup: (app: MacAgent) => { text: string; label: string } | null
  busy: McpClientId | null
  done: McpClientId | null
  error: { app: string; message: string } | null
}

/**
 * The coding agents on this Mac. They run `kore mcp` themselves: one click
 * writes the entry into the app's own config (it follows the vault, see
 * `connectMcpClient`) and it then reads Connected. Codex keeps its own
 * config, so it gets the one command to paste.
 */
export function useLocalApps(cliPath: string | null): LocalApps {
  const queryClient = useQueryClient()
  const { data: servers } = useQuery({ queryKey: SERVERS_KEY, queryFn: mcpClientServers })
  const [busy, setBusy] = useState<McpClientId | null>(null)
  const [done, setDone] = useState<McpClientId | null>(null)
  const [error, setError] = useState<{ app: string; message: string } | null>(null)

  async function connect(app: MacAgent): Promise<void> {
    if (app.id === 'codex' || cliPath === null) {
      return
    }
    setBusy(app.id)
    setError(null)
    setDone(null)
    try {
      await connectMcpClient({ client: app.id, cliPath, servers: servers ?? [] })
      await queryClient.invalidateQueries({ queryKey: SERVERS_KEY })
      setDone(app.id)
    } catch (caught) {
      setError({ app: app.id, message: errorMessage(caught) })
    } finally {
      setBusy(null)
    }
  }

  return {
    cliPath,
    // Its label in `MCP_CLIENTS` is its name, which keys its server entry.
    stateOf: (app) =>
      app.id === 'codex' || servers === undefined ? null : mcpClientConnection(servers, app.name),
    connect,
    manualSetup: (app) => {
      if (cliPath === null) {
        return null
      }
      const setup = mcpClientSetup({ cliPath, readOnly: false })
      switch (app.id) {
        case 'claude-code':
          return { text: setup.claudeCodeCommand, label: 'Copy command' }
        case 'codex':
          return { text: setup.codexCommand, label: 'Copy command' }
        case 'cursor':
          return { text: setup.configJson, label: 'Copy JSON' }
      }
    },
    busy,
    done,
    error,
  }
}
