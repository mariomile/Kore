import { z } from 'zod'
import { sameVaultRoot } from '../cloud/app'
import { call } from '../ipc/invoke'
import type { MobileStorageInfo } from '../ipc/commands'

/**
 * The move from this iPhone app to Kore Native: settings, every vault's chat
 * history and the files no other place holds go into a folder both apps can
 * read, which Native imports. Keys never pass through here (Native reads the
 * keychain), and nothing in a vault changes.
 */

/** A vault to hand over: its chats, and its files unless they stay put. */
export interface HandoffVault {
  root: string
  name: string
  /** The files to leave out, all others go; null when the vault itself stays reachable. */
  leave: readonly string[] | null
}

/** The phone's own vault is the app's Documents folder, which has no name to show. */
const LOCAL_VAULT_NAME = 'Kore'

const handoffSchema = z.object({
  version: z.literal(1),
  createdMs: z.number(),
  vaults: z.array(
    z.object({
      name: z.string(),
      folder: z.string(),
      conversations: z.number(),
      messages: z.number(),
      chatAttachments: z.number(),
      files: z.number(),
      left: z.number(),
      symlinks: z.number(),
    }),
  ),
})

/** What went into the folder, counted as it was copied. */
export type NativeHandoff = z.infer<typeof handoffSchema>

const statusSchema = z.object({
  available: z.boolean(),
  imported: z.boolean(),
})

export type NativeHandoffStatus = z.infer<typeof statusSchema>

/**
 * Every vault on this iPhone. One in iCloud Drive stays there for Native to
 * open, so only its chats go. Of the phone's own vault everything goes except
 * what Kore Cloud was seen to hold, so a file nobody thought of goes too.
 */
export function handoffVaults(
  storage: Pick<MobileStorageInfo, 'localRoot' | 'icloudGraphRoots'>,
  synced: { root: string; held: readonly string[] } | null,
): HandoffVault[] {
  const held = synced !== null && sameVaultRoot(synced.root, storage.localRoot) ? synced.held : []
  return [
    { root: storage.localRoot, name: LOCAL_VAULT_NAME, leave: held },
    ...storage.icloudGraphRoots.map((root) => ({
      root,
      name: root.split('/').findLast((part) => part !== '') ?? root,
      leave: null,
    })),
  ]
}

/** Write the folder, replacing one Native has not imported yet. */
export async function writeNativeHandoff(vaults: readonly HandoffVault[]): Promise<NativeHandoff> {
  return await call('native_handoff_write', { vaults }, handoffSchema)
}

/** Whether this app can hand over to Native at all, and whether Native took everything. */
export async function nativeHandoffStatus(): Promise<NativeHandoffStatus> {
  return await call('native_handoff_status', {}, statusSchema)
}

/** Take the folder back, so Native cannot import one that is about to go stale. */
export async function withdrawNativeHandoff(): Promise<void> {
  await call('native_handoff_withdraw', {}, z.null())
}
