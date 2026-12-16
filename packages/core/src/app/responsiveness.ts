/**
 * The policy behind Kore's responsiveness log: which moments count as lag,
 * how they read in the local log, and the periodic summary of how fast input
 * reached the screen, how long notes took to open and how smoothly the page
 * scrolled. Pure bookkeeping over timestamps the host measures (the desktop
 * app's `responsiveness-log.ts` wires it to the DOM), so the rules can be
 * tested without a browser.
 *
 * Lines never carry note text or titles, only the kind of input, where it
 * happened, and the size of the note being edited.
 */

/** A freeze or input delay at least this long gets its own log line. */
export const LAG_THRESHOLD_MS = 50

/** A note that takes at least this long to open gets its own log line. */
export const SLOW_OPEN_MS = 100

/**
 * A frame this long while scrolling is counted as slow in the summary: at
 * least one frame was lost, at 60 Hz as at 120 Hz. Under
 * {@link LAG_THRESHOLD_MS} it gets no line of its own, yet a scroll full of
 * them is not smooth.
 */
export const SLOW_SCROLL_FRAME_MS = 20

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

/** `7 keys median 12 ms, p95 30 ms, worst 41 ms`, or nothing for none. */
function describeLatencies(label: string, latencies: readonly number[]): string[] {
  if (latencies.length === 0) {
    return []
  }
  const sorted = [...latencies].sort((a, b) => a - b)
  const median = Math.round(percentile(sorted, 0.5))
  const p95 = Math.round(percentile(sorted, 0.95))
  const worst = Math.round(sorted[sorted.length - 1] ?? 0)
  return [`${sorted.length} ${label} median ${median} ms, p95 ${p95} ms, worst ${worst} ms`]
}

/** The frames drawn while the page scrolled. */
interface ScrollTally {
  ms: number
  frames: number
  slow: number
  worstMs: number
}

/** How smoothly the page scrolled; frames over seconds is the frame rate. */
function describeScroll(scroll: ScrollTally): string[] {
  if (scroll.frames === 0) {
    return []
  }
  const seconds = Math.max(1, Math.round(scroll.ms / 1000))
  return [
    `scrolled ${seconds} s in ${scroll.frames.toLocaleString('en-US')} frames, ` +
      `${scroll.slow} over ${SLOW_SCROLL_FRAME_MS} ms, worst ${Math.round(scroll.worstMs)} ms`,
  ]
}

/** Everything measured between two summaries. */
interface Tally {
  readonly start: number
  readonly latencies: Record<'key' | 'tap', number[]>
  readonly opens: number[]
  readonly scroll: ScrollTally
  freezes: number
  longestFreezeMs: number
  /** Lag lines the per-minute cap kept out of the log. */
  suppressed: number
}

function newTally(start: number): Tally {
  return {
    start,
    latencies: { key: [], tap: [] },
    opens: [],
    scroll: { ms: 0, frames: 0, slow: 0, worstMs: 0 },
    freezes: 0,
    longestFreezeMs: 0,
    suppressed: 0,
  }
}

/**
 * Collects input latencies and frame gaps and decides which become log lines.
 * Every method takes `now` (milliseconds on the host's monotonic clock) and
 * returns the line to log, or `null` when there is nothing worth writing.
 * `place` is only called for a line about to be written: measuring it can
 * mean reading a long note's text.
 */
export class ResponsivenessTracker {
  /** What has been measured since the last summary. */
  private tally: Tally
  private lineTimes: number[] = []
  /** End of the last freeze or delay already logged, so one stall logs once. */
  private loggedUntil = -Infinity

  constructor(now: number) {
    this.tally = newTally(now)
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
    this.tally.latencies[kind].push(now - start)
    const what = kind === 'key' ? 'a key' : 'a click'
    return this.stall(
      start,
      now,
      (ms) => `lag: ${what} took ${ms} ms to reach the screen${describePlace(place())}`,
    )
  }

  /**
   * One note's opening, from the click or key that asked for it (`start`) to
   * the frame that showed the whole note. `chars` is the note's size, read
   * only for a line about to be written.
   */
  recordNoteOpen(start: number, now: number, chars: () => number): string | null {
    const durationMs = now - start
    this.tally.opens.push(durationMs)
    if (durationMs < SLOW_OPEN_MS) {
      return null
    }
    return this.lagLine(
      now,
      () =>
        `lag: a note took ${Math.round(durationMs)} ms to open ` +
        `(${chars().toLocaleString('en-US')} chars)`,
    )
  }

  /**
   * One frame drawn while the page was scrolling, for the summary. `start`
   * is the previous frame's time. A long one is also a freeze: the host
   * reports the same gap to {@link recordFrameGap}.
   */
  recordScrollFrame(start: number, now: number): void {
    const durationMs = now - start
    const scroll = this.tally.scroll
    scroll.ms += durationMs
    scroll.frames += 1
    scroll.worstMs = Math.max(scroll.worstMs, durationMs)
    if (durationMs >= SLOW_SCROLL_FRAME_MS) {
      scroll.slow += 1
    }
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
    const tally = this.tally
    if (!force && now - tally.start < SUMMARY_INTERVAL_MS) {
      return null
    }
    this.tally = newTally(now)
    const parts = [
      ...describeLatencies('keys', tally.latencies.key),
      ...describeLatencies('clicks', tally.latencies.tap),
      ...describeLatencies('note opens', tally.opens),
      ...describeScroll(tally.scroll),
    ]
    if (parts.length === 0 && tally.freezes === 0) {
      return null
    }
    const minutes = Math.max(1, Math.round((now - tally.start) / 60_000))
    const freezes =
      tally.freezes === 0
        ? `no freezes over ${LAG_THRESHOLD_MS} ms`
        : `${tally.freezes} freezes over ${LAG_THRESHOLD_MS} ms, longest ${Math.round(tally.longestFreezeMs)} ms` +
          (tally.suppressed > 0 ? ` (${tally.suppressed} not logged)` : '')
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
    this.tally.freezes += 1
    this.tally.longestFreezeMs = Math.max(this.tally.longestFreezeMs, durationMs)
    this.loggedUntil = now
    return this.lagLine(now, () => describe(Math.round(durationMs)))
  }

  private lagLine(now: number, line: () => string): string | null {
    this.lineTimes = this.lineTimes.filter((time) => now - time < 60_000)
    if (this.lineTimes.length >= LAG_LINES_PER_MINUTE) {
      this.tally.suppressed += 1
      return null
    }
    this.lineTimes.push(now)
    return line()
  }
}
