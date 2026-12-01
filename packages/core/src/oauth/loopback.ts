import { z } from 'zod'
import { call } from '../ipc/invoke'

/**
 * Typed bindings for the OAuth redirect primitives: a one-shot `127.0.0.1`
 * listener (`oauth_loopback.rs`) and, on iPhone, the in-app browser sheet
 * that keeps Kore in the foreground while the user signs in
 * (`auth_sheet.rs`). The flows built on them live with their provider.
 */

const voidSchema = z.null()

/**
 * Open a loopback listener for a redirect to `path`, on `preferredPort` when
 * it is free (any free port otherwise). Resolves to the bound port.
 */
export async function startLoopbackListener(preferredPort: number, path: string): Promise<number> {
  return await call('oauth_loopback_start', { preferredPort, path }, z.number().int())
}

/** The redirect's raw query string, once the browser lands on the listener. */
export async function waitForLoopbackRedirect(port: number): Promise<string> {
  return await call('oauth_loopback_wait', { port }, z.string())
}

/** iPhone: show an https sign-in page in the in-app browser sheet. */
export async function openAuthSheet(url: string): Promise<void> {
  await call('auth_sheet_open', { url }, voidSchema)
}

/** iPhone: dismiss the in-app browser sheet (a no-op elsewhere). */
export async function closeAuthSheet(): Promise<void> {
  await call('auth_sheet_close', {}, voidSchema)
}
