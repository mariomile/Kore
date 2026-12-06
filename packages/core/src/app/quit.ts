import { z } from 'zod'
import { getBridge, type Unlisten } from '../ipc/bridge'
import { call } from '../ipc/invoke'

/**
 * The quit-time flush handshake. macOS ⌘Q requests app exit without closing
 * the window first, so the window's close-requested flush never runs; the Rust
 * shell defers that exit once and emits {@link QUIT_REQUESTED_EVENT}, the
 * frontend flushes dirty note buffers, then confirms — and the confirm exits
 * for real.
 */

/** Event name the Rust shell emits when it deferred an exit for flushing. */
export const QUIT_REQUESTED_EVENT = 'app:quit-requested'

/** Subscribe to the shell's deferred-quit notification. */
export function subscribeQuitRequested(handler: () => void): Promise<Unlisten> {
  return getBridge().listen(QUIT_REQUESTED_EVENT, () => {
    handler()
  })
}

/**
 * Confirm a deferred quit after flushing. The app exits inside this call, so
 * the returned promise may never settle — fire and forget.
 */
export function confirmQuit(): Promise<void> {
  return call('quit_confirm', {}, z.null()).then(() => undefined)
}

/** Event the Rust shell emits once every window confirmed a {@link flushAllWindows}. */
const WINDOWS_FLUSHED_EVENT = 'app:windows-flushed'

/** The longest {@link flushAllWindows} waits for the windows to confirm. */
export const FLUSH_WINDOWS_TIMEOUT_MS = 5_000

/**
 * Ask every window to flush its dirty buffers without quitting — the same
 * handshake as ⌘Q, concluded by a report instead of an exit. An update
 * relaunch needs it: a relaunch carries an exit code, which skips the
 * deferred-quit path. Resolves once every window confirmed, or after
 * {@link FLUSH_WINDOWS_TIMEOUT_MS} so a wedged window never blocks the
 * restart.
 */
export async function flushAllWindows(): Promise<void> {
  let resolve = (): void => {}
  const flushed = new Promise<void>((settle) => {
    resolve = settle
  })
  const unlisten = await getBridge().listen(WINDOWS_FLUSHED_EVENT, () => resolve())
  const timer = setTimeout(() => resolve(), FLUSH_WINDOWS_TIMEOUT_MS)
  try {
    await call('flush_windows', {}, z.null())
    await flushed
  } finally {
    clearTimeout(timer)
    unlisten()
  }
}
