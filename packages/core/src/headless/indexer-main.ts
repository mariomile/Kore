import { z } from 'zod'
import { appErrorSchema, errorMessage } from '../errors'
import type { IpcBridge } from '../ipc/bridge'
import { setBridge } from '../ipc/bridge'
import { indexVault } from './index-vault'

/** One command's outcome; the error is an `AppError`, so call sites branch on its `kind`. */
const replySchema = z.union([z.object({ ok: z.unknown() }), z.object({ error: appErrorSchema })])

/** Runs one native command: its JSON arguments in, its JSON reply out. */
export type HostCall = (command: string, args: string) => string

/** An {@link IpcBridge} over the function the `kore` CLI hands its engine. */
function createHostBridge(call: HostCall): IpcBridge {
  return {
    invoke: async (command, args) => {
      const reply = replySchema.parse(JSON.parse(call(command, JSON.stringify(args))))
      if ('error' in reply) {
        throw reply.error
      }
      return reply.ok
    },
    listen: async () => () => {},
  }
}

/**
 * The entry point of `kore index`. The CLI runs this script on the JavaScript
 * engine inside it, not on Node (see `apps/cli/src/engine.rs`), so nothing it
 * imports may need more than the globals that module provides. Resolves the
 * run's exit code; 1 means it failed.
 */
export async function main(args: readonly string[], call: HostCall): Promise<number> {
  setBridge(createHostBridge(call))
  try {
    return await indexVault({ rebuild: args.includes('--rebuild') })
  } catch (error) {
    console.error(`kore index: ${errorMessage(error)}`)
    return 1
  }
}
