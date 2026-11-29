import { setBridge, setLocalWriteEcho, type AppPlatform, type IpcBridge } from '@kore/core'
import { createDevBridge } from '@/dev/dev-bridge'
import { createDevFileStore } from '@/dev/dev-file-store'
import { createDevIndexDb } from '@/dev/dev-index-db'
import { seedGraphFiles } from '@/dev/seed-graph'
import { dispatchDeepLink } from '@/lib/deep-links/intake'

let installation: Promise<void> | null = null

/**
 * Install the in-browser dev bridge (dev builds only): an in-memory graph
 * seeded with demo notes, backed by the real index schema in wasm SQLite.
 * Loaded lazily by `PlatformRoot` whenever plain-browser dev has no native
 * shell — with platform `desktop` by default, or `ios`/`android` when the
 * `?platform=` override forces the mobile tree. The chosen tree then boots
 * through its ordinary path: graph open, full index rebuild from the seeded
 * files, queries over `db_query`.
 *
 * Idempotent: React 19 StrictMode double-fires the installing effect, and the
 * second call must not re-seed or swap the bridge mid-boot.
 */
export function installDevBridge(platform: AppPlatform): Promise<void> {
  installation ??= install(platform)
  return installation
}

/** Resolves in a fresh task, after the current one and its microtasks end. */
function nextTask(): Promise<void> {
  return new Promise((resolve) => {
    const channel = new MessageChannel()
    channel.port1.onmessage = () => {
      channel.port1.close()
      resolve()
    }
    channel.port2.postMessage(null)
  })
}

/**
 * The dev bridge answering on the native IPC's schedule. Tauri runs a command
 * in another process and delivers the reply as a new webview task, so work
 * chained across `await call(...)` never fuses into one main-thread block in
 * the app. Answered inline, the in-memory bridge turned every chain (a save,
 * its reindex, the refetches after it) into a single long task, and the
 * performance gate (`?seed=obsidian`) measured blocking the app does not have.
 */
function acrossTasks(bridge: IpcBridge): IpcBridge {
  return {
    ...bridge,
    invoke: async (command, args) => {
      await nextTask()
      const response = await bridge.invoke(command, args)
      await nextTask()
      return response
    },
  }
}

async function install(platform: AppPlatform): Promise<void> {
  const index = await createDevIndexDb()
  // `?seed=large` swaps the demo graph for the profiling vault (thousands
  // of notes), `?seed=obsidian` for the Obsidian-shaped one, `?seed=visual`
  // for a few notes with pictures; their modules only load when asked for.
  const seedName = new URLSearchParams(window.location.search).get('seed')
  const visual =
    seedName === 'visual' ? (await import('@/dev/seed-visual-vault')).seedVisualVault() : null
  const seed =
    visual !== null
      ? visual.files
      : seedName === 'large'
        ? (await import('@/dev/seed-large-graph')).seedLargeGraphFiles()
        : seedName === 'obsidian'
          ? (await import('@/dev/seed-obsidian-vault')).seedObsidianVaultFiles()
          : seedGraphFiles()
  const files = createDevFileStore(seed)
  setBridge(
    acrossTasks(
      createDevBridge({
        platform,
        files,
        index,
        ...(visual !== null ? { assets: visual.assets } : {}),
      }),
    ),
  )
  // No watcher exists in plain-browser dev (the Rust watcher is desktop's
  // change source), so let the write commands echo their own changes —
  // exactly the mobile arrangement — or edits never reindex until reload.
  setLocalWriteEcho(true)
  // A console handle for poking the shim while debugging mobile surfaces:
  // `__koreDev.query('select path, title from notes')`, `.files.read(...)`,
  // `.openLink('kore://note/<path>')` (how the performance gate navigates).
  Object.assign(window, {
    __koreDev: { query: index.query, files, openLink: dispatchDeepLink },
  })
  console.info(`[dev-bridge] installed: platform=${platform}, in-memory graph + wasm SQLite index`)
}
