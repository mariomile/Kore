import { relaunch } from '@tauri-apps/plugin-process'
import { check, type Update } from '@tauri-apps/plugin-updater'

/**
 * The auto-update lifecycle (Plan 15), as plain-language phases the UI renders
 * directly. When background installs are on (the default), a found update
 * downloads and installs quietly and lands on `ready`: the new version is on
 * disk and the next launch runs it, so restarting is an offer, never a step.
 * Otherwise it waits on `available` for the user. The app never blocks on an
 * update, and a failed check leaves the app exactly as it was.
 */
export type UpdateState =
  | { phase: 'idle' }
  | { phase: 'checking' }
  | { phase: 'upToDate' }
  /** `dismissed`: the user closed the prompt for this version in this run. */
  | { phase: 'available'; version: string; dismissed: boolean }
  /** `silent`: the background install started it, not the user. */
  | { phase: 'downloading'; version: string; percent: number | null; silent: boolean }
  /** Installed on disk: a restart, or the next launch, runs it. */
  | { phase: 'ready'; version: string; dismissed: boolean }
  /** `during` tells surfaces what failed: a check retries by re-checking, a
      failed install still has its found update and retries by installing. */
  | { phase: 'error'; message: string; during: 'check' | 'install' }

export interface UpdateController {
  getState: () => UpdateState
  subscribe: (listener: () => void) => () => void
  /** Begin auto-checking (when enabled): once now, then on an interval. */
  start: () => void
  /** User-initiated check — surfaces "up to date" and failures, unlike auto. */
  checkNow: () => Promise<void>
  /** Download + install the found update; progress lands in the state. */
  install: () => Promise<void>
  /**
   * Install the found update quietly, as a background install would — for
   * when the user turns background installs on with an update waiting.
   */
  installInBackground: () => Promise<void>
  /** Flush every window, then relaunch into the installed update. */
  restart: () => Promise<void>
  /** Stop prompting for the current version in this run. */
  dismiss: () => void
  dispose: () => void
}

export interface UpdateControllerOptions {
  /** Check on start and every {@link autoCheckIntervalMs} when true. */
  autoCheck: boolean
  autoCheckIntervalMs?: number
  /**
   * Whether a found update installs in the background. Read at each found
   * update, so it may wait for stored settings to load. Absent = never.
   */
  shouldInstallInBackground?: () => Promise<boolean>
  /**
   * Flush every window's dirty buffers before a relaunch. A relaunch skips
   * the ⌘Q flush handshake, so without this a debounced save could be lost.
   */
  flushWindows?: () => Promise<void>
}

/** Six hours — frequent enough to catch releases, quiet enough to be free. */
const DEFAULT_AUTO_CHECK_INTERVAL_MS = 6 * 60 * 60 * 1000

function errorMessage(error: unknown): string {
  return error instanceof Error ? error.message : String(error)
}

/**
 * Drives `@tauri-apps/plugin-updater` as a subscribable state machine. The
 * plugin verifies every downloaded payload against the minisign pubkey in
 * `tauri.conf.json` before installing — a tampered or unsigned artifact
 * surfaces here as a plain `error` state, never as an install.
 *
 * Background work fails silently by design: offline is a normal condition,
 * the release endpoint being unreachable must never cost the user attention,
 * and the next check retries.
 */
export function createUpdateController(options: UpdateControllerOptions): UpdateController {
  const intervalMs = options.autoCheckIntervalMs ?? DEFAULT_AUTO_CHECK_INTERVAL_MS
  const listeners = new Set<() => void>()
  let state: UpdateState = { phase: 'idle' }
  let pendingUpdate: Update | null = null
  let dismissedVersion: string | null = null
  let timer: ReturnType<typeof setInterval> | null = null

  function setState(next: UpdateState): void {
    state = next
    for (const listener of listeners) {
      listener()
    }
  }

  // Read through a call so post-await guards see the live object — TypeScript
  // would otherwise keep the pre-await narrowing of the closed-over `state`.
  function currentState(): UpdateState {
    return state
  }

  async function runCheck(silent: boolean): Promise<void> {
    if (state.phase === 'checking' || state.phase === 'downloading' || state.phase === 'ready') {
      return
    }
    // A silent check never touches visible state except to add a found
    // update: no "Checking…" blink over the sidebar row, and no retracting
    // anything on an empty answer (transient: release mid-edit, manifest
    // propagation) or a failure (offline is normal). Only the user's own
    // check shows its lifecycle, and only its answer is authoritative.
    if (!silent) {
      setState({ phase: 'checking' })
    }
    // Every setState replaces the object, so identity = "nothing else (e.g.
    // an install of a previously-found update) transitioned while we awaited".
    const baseline = state
    try {
      const update = await check()
      const background = update !== null && ((await options.shouldInstallInBackground?.()) ?? false)
      if (currentState() !== baseline) {
        return // something raced us; its state wins
      }
      if (update) {
        pendingUpdate = update
        if (background) {
          // The user's own check shows the install it starts, failures included.
          await runInstall(silent)
        } else {
          setState({
            phase: 'available',
            version: update.version,
            dismissed: update.version === dismissedVersion,
          })
        }
      } else if (!silent) {
        pendingUpdate = null
        setState({ phase: 'upToDate' })
      }
    } catch (error) {
      if (currentState() !== baseline) {
        return
      }
      if (silent) {
        console.warn('update check failed (ignored):', error)
      } else {
        setState({ phase: 'error', message: errorMessage(error), during: 'check' })
      }
    }
  }

  async function runInstall(silent: boolean): Promise<void> {
    const update = pendingUpdate
    const before = state
    if (!update || before.phase === 'downloading' || before.phase === 'ready') {
      return
    }
    let contentLength: number | null = null
    let received = 0
    const setPercent = (percent: number | null): void => {
      setState({ phase: 'downloading', version: update.version, percent, silent })
    }
    setPercent(null)
    try {
      await update.downloadAndInstall((event) => {
        switch (event.event) {
          case 'Started':
            contentLength = event.data.contentLength ?? null
            received = 0
            break
          case 'Progress':
            received += event.data.chunkLength
            if (contentLength !== null && contentLength > 0) {
              setPercent(Math.min(100, Math.round((received / contentLength) * 100)))
            }
            break
          case 'Finished':
            setPercent(100)
            break
        }
      })
      setState({
        phase: 'ready',
        version: update.version,
        dismissed: update.version === dismissedVersion,
      })
    } catch (error) {
      if (silent) {
        // Back to where it was: the next check finds the update again.
        console.warn('background update install failed (ignored):', error)
        setState(before)
      } else {
        setState({ phase: 'error', message: errorMessage(error), during: 'install' })
      }
    }
  }

  async function restart(): Promise<void> {
    try {
      await options.flushWindows?.()
    } catch (error) {
      // A failed flush must not trap the user on the old version: each
      // note's save error is already surfaced where it happened.
      console.warn('update: flush before restart failed (ignored):', error)
    }
    await relaunch()
  }

  return {
    getState: () => state,
    subscribe: (listener) => {
      listeners.add(listener)
      return () => {
        listeners.delete(listener)
      }
    },
    start: () => {
      if (!options.autoCheck || timer !== null) {
        return
      }
      void runCheck(true)
      timer = setInterval(() => void runCheck(true), intervalMs)
    },
    checkNow: () => {
      // Asking again means "show me": prompt for a version put off earlier.
      dismissedVersion = null
      if (state.phase === 'ready' && state.dismissed) {
        setState({ ...state, dismissed: false })
      }
      return runCheck(false)
    },
    install: () => runInstall(false),
    installInBackground: () => runInstall(true),
    restart,
    dismiss: () => {
      if ((state.phase === 'available' || state.phase === 'ready') && !state.dismissed) {
        dismissedVersion = state.version
        setState({ ...state, dismissed: true })
      }
    },
    dispose: () => {
      if (timer !== null) {
        clearInterval(timer)
        timer = null
      }
      listeners.clear()
    },
  }
}
