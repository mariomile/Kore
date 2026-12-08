/**
 * The policy behind Kore's responsiveness log: which moments count as lag,
 * how they read in the local log, and the periodic summary of how fast input
 * reached the screen. Pure bookkeeping over timestamps the host measures (the
 * desktop app's `responsiveness-log.ts` wires it to the DOM), so the rules
 * can be tested without a browser.
 *
 * Lines never carry note text or titles, only the kind of input, where it
 * happened, and the size of the note being edited.
 */

/** A freeze or input delay at least this long gets its own log line. */
export const LAG_THRESHOLD_MS = 100

/** Lag lines allowed per minute; a burst past it is counted in the summary. */
export const LAG_LINES_PER_MINUTE = 20

/** How often a summary of the measured input latencies is written. */
export const SUMMARY_INTERVAL_MS = 5 * 60_000

/** What the user was doing when the latency or freeze was measured. */
export type InputKind = 'key' | 'tap' | 'scroll'

/** Where the input landed: in a note (with its size), a list, or elsewhere. */
export type InputPlace =
  | { readonly kind: 'note'; readonly chars: number }
  | { readonly kind: 'list' }
  | { readonly kind: 'other' }

const ACTIVITY: Record<InputKind, string> = {
  key: 'typing',
  tap: 'clicking',
  scroll: 'scrolling',
}

function describePlace(place: InputPlace): string {
  switch (place.kind) {
    case 'note':
      return ` in a note (${place.chars.toLocaleString('en-US')} chars)`
    case 'list':
      return ' in a note list'
    case 'other':
      return ''
  }
}

function percentile(sorted: readonly number[], fraction: number): number {
  const index = Math.min(sorted.length - 1, Math.ceil(fraction * sorted.length) - 1)
  return sorted[Math.max(0, index)] ?? 0
}

/**
 * Collects input latencies and frame gaps and decides which become log lines.
 * Every method takes `now` (milliseconds on the host's monotonic clock) and
 * returns the line to log, or `null` when there is nothing worth writing.
 * `place` is only called for a line about to be written: measuring it can
 * mean reading a long note's text.
 */
export class ResponsivenessTracker {
  private latencies: Record<'key' | 'tap', number[]> = { key: [], tap: [] }
  private freezes = 0
  private longestFreezeMs = 0
  private suppressed = 0
  private windowStart: number
  private lineTimes: number[] = []
  /** End of the last freeze or delay already logged, so one stall logs once. */
  private loggedUntil = -Infinity

  constructor(now: number) {
    this.windowStart = now
  }

  /**
   * One input's delay from the event to the frame that showed its result.
   * `start` is the event's timestamp on the same clock as `now`.
   */
  recordInput(
    kind: 'key' | 'tap',
    start: number,
    now: number,
    place: () => InputPlace,
  ): string | null {
    this.latencies[kind].push(now - start)
    const what = kind === 'key' ? 'a key' : 'a click'
    return this.stall(
      start,
      now,
      (ms) => `lag: ${what} took ${ms} ms to reach the screen${describePlace(place())}`,
    )
  }

  /**
   * A gap between two animation frames while the user was active. `start` is
   * the previous frame's time; gaps under the threshold are ordinary frames.
   */
  recordFrameGap(
    kind: InputKind,
    start: number,
    now: number,
    place: () => InputPlace,
  ): string | null {
    return this.stall(
      start,
      now,
      (ms) => `lag: the screen froze for ${ms} ms while ${ACTIVITY[kind]}${describePlace(place())}`,
    )
  }

  /**
   * The summary line once {@link SUMMARY_INTERVAL_MS} has passed since the
   * last one, or sooner with `force` (the window is being hidden). `null`
   * when no input was measured in the window. Starts a new window.
   */
  summary(now: number, force = false): string | null {
    if (!force && now - this.windowStart < SUMMARY_INTERVAL_MS) {
      return null
    }
    const minutes = Math.max(1, Math.round((now - this.windowStart) / 60_000))
    const parts = (['key', 'tap'] as const).flatMap((kind) => {
      const sorted = [...this.latencies[kind]].sort((a, b) => a - b)
      if (sorted.length === 0) {
        return []
      }
      const label = kind === 'key' ? 'keys' : 'clicks'
      const median = Math.round(percentile(sorted, 0.5))
      const p95 = Math.round(percentile(sorted, 0.95))
      const worst = Math.round(sorted[sorted.length - 1] ?? 0)
      return [`${sorted.length} ${label} median ${median} ms, p95 ${p95} ms, worst ${worst} ms`]
    })
    const hadInput = parts.length > 0 || this.freezes > 0
    const freezes =
      this.freezes === 0
        ? `no freezes over ${LAG_THRESHOLD_MS} ms`
        : `${this.freezes} freezes over ${LAG_THRESHOLD_MS} ms, longest ${Math.round(this.longestFreezeMs)} ms` +
          (this.suppressed > 0 ? ` (${this.suppressed} not logged)` : '')
    this.latencies = { key: [], tap: [] }
    this.freezes = 0
    this.longestFreezeMs = 0
    this.suppressed = 0
    this.windowStart = now
    if (!hadInput) {
      return null
    }
    return `responsiveness, last ${minutes} min: ${[...parts, freezes].join('; ')}`
  }

  /**
   * The line for a stall from `start` to `now`, if it is long enough, not
   * part of one already logged, and within the per-minute cap.
   */
  private stall(start: number, now: number, describe: (ms: number) => string): string | null {
    const durationMs = now - start
    if (durationMs < LAG_THRESHOLD_MS || start < this.loggedUntil) {
      return null
    }
    this.freezes += 1
    this.longestFreezeMs = Math.max(this.longestFreezeMs, durationMs)
    this.loggedUntil = now
    return this.lagLine(now, () => describe(Math.round(durationMs)))
  }

  private lagLine(now: number, line: () => string): string | null {
    this.lineTimes = this.lineTimes.filter((time) => now - time < 60_000)
    if (this.lineTimes.length >= LAG_LINES_PER_MINUTE) {
      this.suppressed += 1
      return null
    }
    this.lineTimes.push(now)
    return line()
  }
}
