import { errorMessage } from '../errors'
import { setBridge } from '../ipc/bridge'
import { indexVault } from './index-vault'
import { createStdioBridge } from './stdio-bridge'
import { planSources, syncSources } from './sync-sources'

/**
 * The entry point of `kore sources`: index the vault, pull the configured
 * connectors into it, and index again, so what they wrote is searchable at
 * once. It needs the network, so the CLI spawns it under Node with piped stdio
 * and serves its native commands itself; see `apps/cli/src/commands/sources.rs`.
 *
 * Stdout carries the bridge protocol, so every log goes to stderr. Exits with
 * {@link indexVault}'s code, or 1 on failure.
 */
async function main(): Promise<number> {
  // Library code logs with console.log/info in places; on stdout that would
  // corrupt the protocol stream.
  console.log = console.error
  console.info = console.error

  const bridge = createStdioBridge(process.stdin, process.stdout)
  setBridge(bridge)
  try {
    // A usage problem (no token, an unknown source) is reported before the
    // vault is indexed for nothing.
    const sources = await planSources(process.env)
    if (sources === null) {
      return 0
    }
    // The first index lets the engine find notes the plugins already wrote.
    return await indexVault({
      rebuild: false,
      pull: async (generation) => {
        const reports = await syncSources(sources, generation)
        return reports.some((report) => report.created + report.updated > 0)
      },
    })
  } finally {
    bridge.close()
  }
}

main().then(
  (code) => {
    process.exitCode = code
  },
  (error: unknown) => {
    console.error(`kore sources: ${errorMessage(error)}`)
    process.exitCode = 1
  },
)
