import { CONNECTOR_AUTHORS } from './connector-settings'
import type { Change } from './store'

/** Oldest note whose way to a device is timed: one older waited for the device, not for Kore Cloud. */
const DELIVERY_HOURS = 24

const CONNECTORS: ReadonlySet<string> = new Set(Object.values(CONNECTOR_AUTHORS))

/** A note an agent wrote, taken by a device. */
export interface DeliveryRecord {
  readonly kind: 'delivery'
  /** From the write to the device. */
  readonly ms: number
}

/** The notes of `changes` an agent wrote lately, as a device takes them. */
export function deliveries(
  changes: readonly Pick<Change, 'author' | 'source' | 'updatedAt'>[],
  now: number = Date.now(),
): DeliveryRecord[] {
  return changes
    .filter(({ author, source }) => source !== null && author !== null && !CONNECTORS.has(author))
    .map(({ updatedAt }) => now - Date.parse(updatedAt))
    .filter((ms) => ms <= DELIVERY_HOURS * 3_600_000)
    .map((ms) => ({ kind: 'delivery', ms }))
}
