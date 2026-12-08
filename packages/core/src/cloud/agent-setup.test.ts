import { describe, expect, it } from 'vitest'
import { agentSetupMessage, remoteMcpConfigJson } from './agent-setup'

const URL = 'https://kore-cloud.mario.workers.dev/mcp'

describe('agent setup', () => {
  it('asks a chat agent to add Kore by its link, over OAuth', () => {
    expect(agentSetupMessage(URL)).toContain(URL)
    expect(agentSetupMessage(URL)).toMatch(/streamable HTTP with OAuth/)
  })

  it('gives file-configured apps the link with the key as a bearer header', () => {
    expect(JSON.parse(remoteMcpConfigJson(URL, 'secret'))).toEqual({
      mcpServers: {
        kore: { url: URL, headers: { Authorization: 'Bearer secret' } },
      },
    })
  })
})
