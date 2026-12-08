/**
 * What an agent outside Kore needs to reach Kore Cloud (Plan 34), in the
 * shapes agents take it: a chat message for agents configured by talking to
 * them (Instinct), and a JSON config for apps configured by file.
 */

/**
 * The message that asks an agent to add Kore by itself. It names the
 * transport and the sign-in, so the agent opens Kore's approval page.
 */
export function agentSetupMessage(connectorUrl: string): string {
  return `Add this remote MCP server and call it Kore: ${connectorUrl}. It uses streamable HTTP with OAuth sign-in.`
}

/**
 * Claude's install link: it opens Claude's Add custom connector dialog with
 * the name and link filled in, so the connector is called Kore instead of a
 * name Claude makes up from the Worker's hostname. The user still presses
 * Add. Format: https://claude.com/docs/connectors/building/directory-vs-custom
 */
export function claudeConnectorInstallUrl(connectorUrl: string): string {
  const query = new URLSearchParams({
    modal: 'add-custom-connector',
    connectorName: 'Kore',
    connectorUrl,
  })
  return `https://claude.ai/customize/connectors?${query.toString()}`
}

/**
 * An MCP config for apps that take a file instead of a link: the remote
 * server with the owner key as its bearer header, which Kore Cloud accepts
 * in place of the OAuth sign-in.
 */
export function remoteMcpConfigJson(connectorUrl: string, ownerKey: string): string {
  const config = {
    mcpServers: {
      kore: {
        url: connectorUrl,
        headers: { Authorization: `Bearer ${ownerKey}` },
      },
    },
  }
  return JSON.stringify(config, null, 2)
}
