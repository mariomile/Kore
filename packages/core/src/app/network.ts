import { z } from 'zod'
import { call } from '../ipc/invoke'

/**
 * Whether the current network is metered: cellular, a personal hotspot, or
 * Low Data Mode. Only the iPhone reports `true`; other builds never meter.
 */
export function networkIsExpensive(): Promise<boolean> {
  return call('network_is_expensive', {}, z.boolean())
}
