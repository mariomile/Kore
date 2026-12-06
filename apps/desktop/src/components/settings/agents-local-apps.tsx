import { useState, type ReactElement } from 'react'
import { useQuery, useQueryClient } from '@tanstack/react-query'
import {
  connectMcpClient,
  errorMessage,
  mcpClientConnection,
  mcpClientServers,
  mcpClientSetup,
  type McpClientId,
} from '@kore/core'
import { Button } from '@/components/ui/button'
import { AgentRow, ConnectedPill, MAC_AGENTS } from './agent-destinations'
import { CopyButton } from './copy-button'

/** What the row says once an app has Kore, until it is reopened. */
const RESTART_HINT: Record<McpClientId, string> = {
  'claude-desktop': 'Quit and reopen Claude Desktop to use it.',
  'claude-code': 'New Claude Code sessions use it.',
  cursor: 'Reopen Cursor to use it.',
}

const SERVERS_KEY = ['mcp-client-servers']

/**
 * The coding agents on this Mac, as rows of the "Add Kore to" list. They run
 * `kore mcp` themselves: one click writes the entry into the app's own
 * config (it follows the vault, see `connectMcpClient`) and the row then
 * reads Connected. Codex keeps its own config, so its row copies the one
 * command to paste.
 */
export function AgentsLocalApps({ cliPath }: { cliPath: string | null }): ReactElement {
  const queryClient = useQueryClient()
  const { data: servers } = useQuery({
    queryKey: SERVERS_KEY,
    queryFn: mcpClientServers,
  })
  const [busy, setBusy] = useState<McpClientId | null>(null)
  const [done, setDone] = useState<McpClientId | null>(null)
  const [error, setError] = useState<{ app: string; message: string } | null>(null)

  async function connect(client: McpClientId, path: string): Promise<void> {
    setBusy(client)
    setError(null)
    setDone(null)
    try {
      await connectMcpClient({ client, cliPath: path, servers: servers ?? [] })
      await queryClient.invalidateQueries({ queryKey: SERVERS_KEY })
      setDone(client)
    } catch (caught) {
      setError({ app: client, message: errorMessage(caught) })
    } finally {
      setBusy(null)
    }
  }

  return (
    <>
      {MAC_AGENTS.map((app) => {
        if (app.id === 'codex') {
          return (
            <AgentRow
              key={app.id}
              name={app.name}
              detail="On this Mac: paste the command in Terminal once"
              path={app.path}
              error={error?.app === app.id ? error.message : null}
              action={
                cliPath !== null ? (
                  <CopyButton
                    text={mcpClientSetup({ cliPath, readOnly: false }).codexCommand}
                    label="Copy command"
                    onError={(message) =>
                      setError(message === null ? null : { app: app.id, message })
                    }
                  />
                ) : undefined
              }
            />
          )
        }
        // Its label in `MCP_CLIENTS` is its name, which keys its server entry.
        const connection = servers === undefined ? null : mcpClientConnection(servers, app.name)
        return (
          <AgentRow
            key={app.id}
            name={app.name}
            detail={done === app.id ? RESTART_HINT[app.id] : 'On this Mac'}
            path={app.path}
            error={error?.app === app.id ? error.message : null}
            action={
              connection === 'connected' && busy !== app.id ? (
                <ConnectedPill />
              ) : (
                <Button
                  size="xs"
                  disabled={connection === null || cliPath === null || busy !== null}
                  onClick={() => {
                    if (cliPath !== null) {
                      void connect(app.id, cliPath)
                    }
                  }}
                >
                  {busy === app.id ? 'Adding…' : connection === 'pinned' ? 'Update' : 'Add'}
                </Button>
              )
            }
          />
        )
      })}
    </>
  )
}
