import { describe, expect, it } from 'vitest'
import {
  LAG_LINES_PER_MINUTE,
  ResponsivenessTracker,
  SUMMARY_INTERVAL_MS,
  type InputPlace,
} from './responsiveness'

const NOTE = (): InputPlace => ({ kind: 'note', chars: 284_112 })
const LIST = (): InputPlace => ({ kind: 'list' })
const OTHER = (): InputPlace => ({ kind: 'other' })

describe('ResponsivenessTracker', () => {
  it('logs a slow key with the size of the note, and stays quiet for fast ones', () => {
    const tracker = new ResponsivenessTracker(0)
    expect(tracker.recordInput('key', 1000, 1012, NOTE)).toBeNull()
    expect(tracker.recordInput('key', 2000, 2140, NOTE)).toBe(
      'lag: a key took 140 ms to reach the screen in a note (284,112 chars)',
    )
  })

  it('logs a frame gap with what the user was doing', () => {
    const tracker = new ResponsivenessTracker(0)
    expect(tracker.recordFrameGap('scroll', 1000, 1016, LIST)).toBeNull()
    expect(tracker.recordFrameGap('scroll', 2000, 2340, LIST)).toBe(
      'lag: the screen froze for 340 ms while scrolling in a note list',
    )
  })

  it('logs one stall once when the frame gap and the key delay overlap', () => {
    const tracker = new ResponsivenessTracker(0)
    expect(tracker.recordFrameGap('key', 1000, 1300, NOTE)).not.toBeNull()
    // The key pressed during that freeze reached the screen with it.
    expect(tracker.recordInput('key', 1100, 1310, NOTE)).toBeNull()
    expect(tracker.summary(SUMMARY_INTERVAL_MS)).toContain('1 freezes over 50 ms, longest 300 ms')
  })

  it('caps lag lines per minute and counts the rest in the summary', () => {
    const tracker = new ResponsivenessTracker(0)
    const lines = Array.from({ length: LAG_LINES_PER_MINUTE + 5 }, (_, index) => {
      const start = 1000 + index * 1000
      return tracker.recordFrameGap('key', start, start + 200, OTHER)
    })
    expect(lines.filter((line) => line !== null)).toHaveLength(LAG_LINES_PER_MINUTE)
    expect(tracker.summary(SUMMARY_INTERVAL_MS)).toContain('(5 not logged)')
  })

  it('summarises latencies every interval and starts a new window', () => {
    const tracker = new ResponsivenessTracker(0)
    for (const latency of [10, 12, 14, 16, 18, 20, 22, 24, 26, 120]) {
      tracker.recordInput('key', 1000, 1000 + latency, NOTE)
    }
    tracker.recordInput('tap', 5000, 5030, OTHER)
    expect(tracker.summary(SUMMARY_INTERVAL_MS - 1)).toBeNull()
    expect(tracker.summary(SUMMARY_INTERVAL_MS)).toBe(
      'responsiveness, last 5 min: 10 keys median 18 ms, p95 120 ms, worst 120 ms; ' +
        '1 clicks median 30 ms, p95 30 ms, worst 30 ms; 1 freezes over 50 ms, longest 120 ms',
    )
    expect(tracker.summary(2 * SUMMARY_INTERVAL_MS)).toBeNull()
  })

  it('measures the place only for a line it writes', () => {
    const tracker = new ResponsivenessTracker(0)
    let measured = 0
    const place = (): InputPlace => {
      measured += 1
      return { kind: 'other' }
    }
    tracker.recordInput('key', 1000, 1010, place)
    tracker.recordFrameGap('key', 1000, 1040, place)
    expect(measured).toBe(0)
    tracker.recordFrameGap('key', 2000, 2200, place)
    expect(measured).toBe(1)
  })

  it('writes no summary for a window without input, even when forced', () => {
    const tracker = new ResponsivenessTracker(0)
    expect(tracker.summary(60_000, true)).toBeNull()
  })

  it('logs a note that was slow to open, and summarises every opening', () => {
    const tracker = new ResponsivenessTracker(0)
    expect(tracker.recordNoteOpen(1000, 1060, () => 512)).toBeNull()
    expect(tracker.recordNoteOpen(2000, 2240, () => 284_112)).toBe(
      'lag: a note took 240 ms to open (284,112 chars)',
    )
    expect(tracker.summary(SUMMARY_INTERVAL_MS)).toBe(
      'responsiveness, last 5 min: 2 note opens median 60 ms, p95 240 ms, worst 240 ms; ' +
        'no freezes over 50 ms',
    )
  })

  it('summarises how smoothly the page scrolled, slow frames under a freeze included', () => {
    const tracker = new ResponsivenessTracker(0)
    let frame = 1000
    for (const length of [...Array<number>(238).fill(8), 25, 33]) {
      tracker.recordScrollFrame(frame, frame + length)
      frame += length
    }
    expect(tracker.summary(SUMMARY_INTERVAL_MS)).toBe(
      'responsiveness, last 5 min: scrolled 2 s in 240 frames, 2 over 20 ms, worst 33 ms; ' +
        'no freezes over 50 ms',
    )
    // A new window starts empty.
    tracker.recordInput('key', SUMMARY_INTERVAL_MS + 1000, SUMMARY_INTERVAL_MS + 1010, OTHER)
    expect(tracker.summary(2 * SUMMARY_INTERVAL_MS)).not.toContain('scrolled')
  })
})
