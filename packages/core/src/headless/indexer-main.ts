import { errorMessage } from '../errors'
import type { IpcBridge } from '../ipc/bridge'
import { setBridge } from '../ipc/bridge'
import { callHost, type HostCall } from './host-call'
import { indexVault } from './index-vault'
import { runTaskCommand } from './task-command'

/** An {@link IpcBridge} over the function the `kore` CLI hands its engine. */
function createHostBridge(call: HostCall): IpcBridge {
  return {
    invoke: async (command, args) => callHost(call, command, args),
    listen: async () => () => {},
  }
}

/**
 * The entry point of what `kore` runs from `@kore/core`: `index` for `kore
 * index`, `task` for the agents' task tools. The CLI runs this script on the
 * JavaScript engine inside it, not on Node (see `apps/cli/src/engine.rs`), so
 * nothing it imports may need more than the globals that module provides.
 * Resolves the run's exit code; 1 means it failed.
 */
export async function main(args: readonly string[], call: HostCall): Promise<number> {
  const [command, ...rest] = args
  try {
    if (command === 'task') {
      await runTaskCommand(call)
      return 0
    }
    setBridge(createHostBridge(call))
    return await indexVault({ rebuild: rest.includes('--rebuild') })
  } catch (error) {
    console.error(`kore ${command}: ${errorMessage(error)}`)
    return 1
  }
}
