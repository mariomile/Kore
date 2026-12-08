import { networkIsExpensive } from '../app/network'
import { embedModelDownloaded } from './commands'

/**
 * Whether loading the model now would download it (~330 MB) over a metered
 * network, which the user must agree to first. A model already on disk, or
 * any unmetered network, loads without asking.
 */
export async function needsModelDownloadConsent(): Promise<boolean> {
  if (await embedModelDownloaded()) {
    return false
  }
  return await networkIsExpensive()
}
