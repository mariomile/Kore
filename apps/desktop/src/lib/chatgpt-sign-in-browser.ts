import { openUrl } from '@tauri-apps/plugin-opener'
import { closeAuthSheet, openAuthSheet, type ChatGptSignInBrowser } from '@kore/core'
import { isMobileSurface } from '@/lib/platform-surface'

/**
 * Where OpenAI's sign-in page opens. On iPhone it is an in-app Safari sheet:
 * the redirect lands on Kore's own `127.0.0.1` listener, which iOS suspends
 * the moment Kore leaves the foreground. On the Mac it is the default
 * browser, and the tab is left for the user to close.
 */
export function chatGptSignInBrowser(): ChatGptSignInBrowser {
  if (isMobileSurface()) {
    return { open: openAuthSheet, close: closeAuthSheet }
  }
  return { open: openUrl, close: async () => {} }
}
