import { useState, type ReactElement, type ReactNode } from 'react'
import { useQuery, useQueryClient } from '@tanstack/react-query'
import { siClaude, siCursor } from 'simple-icons'
import {
  connectMcpClient,
  errorMessage,
  MCP_CLIENTS,
  mcpClientConnection,
  mcpClientServers,
  mcpClientSetup,
  type McpClientId,
  type McpClientServer,
} from '@kore/core'
import { Button } from '@/components/ui/button'
import { ConnectedPill } from './agent-destinations'
import { CopyButton } from './copy-button'
import { BrandTile, OPENAI_PATH } from './provider-brands'

const RESTART_HINT: Record<McpClientId, string> = {
  'claude-desktop': 'Quit and reopen Claude Desktop to use it.',
  'claude-code': 'New Claude Code sessions use it.',
  cursor: 'Reopen Cursor to use it.',
}

const LOCAL_MARK: Record<McpClientId, string> = {
  'claude-desktop': siClaude.path,
  'claude-code': siClaude.path,
  cursor: siCursor.path,
}

const SERVERS_KEY = ['mcp-client-servers']

/** The `kore` servers the apps on this Mac are configured with (shared by the tile and the list). */
export function useLocalMcpServers(): McpClientServer[] | undefined {
  return useQuery({ queryKey: SERVERS_KEY, queryFn: mcpClientServers }).data
}

/** Whether any app on this Mac already runs a Kore server that follows the vault. */
export function anyLocalAppConnected(servers: readonly McpClientServer[] | undefined): boolean {
  return MCP_CLIENTS.some(
    (client) => servers !== undefined && mcpClientConnection(servers, client.label) === 'connected',
  )
}

/**
 * The apps on this Mac that run `kore mcp` themselves: one click writes the
 * entry into each app's own config (it follows the vault, see
 * `connectMcpClient`), and Codex, which keeps its own config, gets its one
 * command to paste.
 */
export function AgentsLocalApps({ cliPath }: { cliPath: string }): ReactElement {
  const queryClient = useQueryClient()
  const servers = useLocalMcpServers()
  const [busy, setBusy] = useState<McpClientId | null>(null)
  const [done, setDone] = useState<McpClientId | null>(null)
  const [error, setError] = useState<{ app: string; message: string } | null>(null)

  async function connect(client: McpClientId): Promise<void> {
    setBusy(client)
    setError(null)
    setDone(null)
    try {
      await connectMcpClient({ client, cliPath, servers: servers ?? [] })
      await queryClient.invalidateQueries({ queryKey: SERVERS_KEY })
      setDone(client)
    } catch (caught) {
      setError({ app: client, message: errorMessage(caught) })
    } finally {
      setBusy(null)
    }
  }

  return (
    <ul className="flex flex-col gap-1">
      {MCP_CLIENTS.map((client) => {
        const connection = servers === undefined ? null : mcpClientConnection(servers, client.label)
        return (
          <AppRow
            key={client.id}
            mark={LOCAL_MARK[client.id]}
            label={client.label}
            note={done === client.id ? RESTART_HINT[client.id] : null}
            error={error?.app === client.id ? error.message : null}
          >
            {connection === 'connected' && busy !== client.id ? (
              <ConnectedPill />
            ) : connection !== null ? (
              <Button
                size="xs"
                variant="outline"
                disabled={busy !== null}
                onClick={() => void connect(client.id)}
              >
                {busy === client.id
                  ? 'Connecting…'
                  : connection === 'pinned'
                    ? 'Update'
                    : 'Connect'}
              </Button>
            ) : null}
          </AppRow>
        )
      })}
      <AppRow
        mark={OPENAI_PATH}
        label="Codex"
        note="Paste the command in Terminal once."
        error={error?.app === 'codex' ? error.message : null}
      >
        <CopyButton
          text={mcpClientSetup({ cliPath, readOnly: false }).codexCommand}
          label="Copy command"
          onError={(message) => setError(message === null ? null : { app: 'codex', message })}
        />
      </AppRow>
    </ul>
  )
}

function AppRow({
  mark,
  label,
  note,
  error,
  children,
}: {
  mark: string
  label: string
  note: string | null
  error: string | null
  children: ReactNode
}): ReactElement {
  return (
    <li className="flex min-h-11 items-center justify-between gap-3 py-1">
      <div className="flex min-w-0 items-center gap-3">
        <BrandTile path={mark} />
        <div className="flex min-w-0 flex-col">
          <span className="text-sm text-text">{label}</span>
          {note !== null ? <span className="text-xs text-text-muted">{note}</span> : null}
          {error !== null ? <span className="text-xs text-destructive">{error}</span> : null}
        </div>
      </div>
      <div className="shrink-0">{children}</div>
    </li>
  )
}
