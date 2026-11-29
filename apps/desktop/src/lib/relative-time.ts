const rtf = new Intl.RelativeTimeFormat(undefined, { numeric: 'auto' })

const STEPS: readonly [Intl.RelativeTimeFormatUnit, number][] = [
  ['minute', 60],
  ['hour', 60],
  ['day', 24],
  ['week', 7],
  ['month', 4.35],
  ['year', 12],
]

/** "just now", "5 minutes ago", "yesterday": how long ago `at` was, in plain words. */
export function formatAgo(at: number, now: number): string {
  let value = (now - at) / 1000
  if (value < 60) {
    return 'just now'
  }
  let unit: Intl.RelativeTimeFormatUnit = 'second'
  for (const [next, size] of STEPS) {
    if (value < size && unit !== 'second') {
      break
    }
    value /= size
    unit = next
  }
  return rtf.format(-Math.floor(value), unit)
}
