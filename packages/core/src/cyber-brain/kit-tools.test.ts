import { expect, it } from 'vitest'
import { KIT_TOOLS } from './kit-tools'

/** The CLI's MCP server serves them from its copy: `vitest -u` rewrites it. */
it('keeps the CLI’s copy of the memory tools current', async () => {
  await expect(`${JSON.stringify(KIT_TOOLS, null, 2)}\n`).toMatchFileSnapshot(
    '../../../../apps/cli/src/mcp/memory-tools.gen.json',
  )
})
