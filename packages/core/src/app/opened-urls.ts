import { z } from 'zod'
import { getBridge, type Unlisten } from '../ipc/bridge'
import { call } from '../ipc/invoke'

/**
 * `kore://` URLs the iPhone opened Kore with (a pairing QR code scanned with
 * the Camera app). The shell queues them until taken, so one that launched
 * the app waits for the frontend; {@link OPENED_URL_EVENT} says to take them
 * now while it runs.
 */

/** Event the Rust shell emits when a URL is waiting. */
export const OPENED_URL_EVENT = 'app:opened-url'

/** Every waiting URL, oldest first; each is handed out once. */
export async function takeOpenedUrls(): Promise<string[]> {
  return await call('opened_urls_take', {}, z.array(z.string()))
}

/** Call `handler` with each opened URL: those already waiting, then new ones. */
export async function subscribeOpenedUrls(handler: (url: string) => void): Promise<Unlisten> {
  const drain = async () => {
    for (const url of await takeOpenedUrls()) {
      handler(url)
    }
  }
  const unlisten = await getBridge().listen(OPENED_URL_EVENT, () => {
    void drain().catch((cause: unknown) => {
      console.error('Reading an opened URL failed:', cause)
    })
  })
  await drain()
  return unlisten
}
