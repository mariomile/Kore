import { z } from 'zod'
import { call } from '../ipc/invoke'
import { kitIsOlder } from './config'

/**
 * Whether the vault's kit script may run (Plan 35). The script is code that
 * arrives with the vault, and a synced vault can change it from another
 * machine, so Kore runs it only once the user allowed its exact content.
 * The native side hashes the whole scripts folder and keeps the allowed
 * digest beside the index (`kore-kit-script`); the same answer gates the
 * app, `kore brain` and `kore mcp`.
 */

const kitScriptStatusSchema = z
  .object({
    version: z.string(),
    /** The entry script, graph-relative. */
    script: z.string(),
    /** `trusted`: allowed as it is; `new`: never allowed here; `changed`: edited since. */
    trust: z.enum(['trusted', 'new', 'changed']),
    /** The digest of the scripts on disk now. */
    digest: z.string(),
    /** The kit version Kore ships, which {@link updateKit} installs. */
    bundled: z.string(),
  })
  .nullable()

/** The kit's script and whether it may run; null when the vault has no kit. */
export type KitScriptStatus = z.infer<typeof kitScriptStatusSchema>

/** Where the open graph's kit script stands. */
export async function kitScriptStatus(): Promise<KitScriptStatus> {
  return await call('kit_script_status', {}, kitScriptStatusSchema)
}

/**
 * Allow the kit script whose digest the user was shown. Refused when the
 * scripts changed in between, so what runs is always what was approved.
 */
export async function allowKitScript(digest: string, generation: number): Promise<KitScriptStatus> {
  return await call('kit_script_trust', { digest, generation }, kitScriptStatusSchema)
}

/** Whether Kore ships a newer kit than the vault runs, so Memory offers the update. */
export function kitUpdateAvailable(status: KitScriptStatus): boolean {
  return status !== null && kitIsOlder(status.version, status.bundled)
}

/**
 * Bring the vault's kit to the one Kore ships, with the kit's own `upgrade`:
 * scripts, skills, SPEC and the managed block of `AGENTS.md` are replaced,
 * everything the user wrote stays. Kore's own scripts stay allowed.
 */
export async function updateKit(generation: number): Promise<KitScriptStatus> {
  return await call('kit_upgrade', { generation }, kitScriptStatusSchema)
}

/** How the run record names Kore's chat. */
export const MEMORY_CHAT_AGENT = 'Kore chat'
