import {
  logWebview,
  ResponsivenessTracker,
  yieldToEventLoop,
  type InputKind,
  type InputPlace,
} from '@kore/core'
import { isNativeShell } from '@/lib/platform'
import { isMainWindow } from '@/lib/windows/window-role'

/**
 * Frames are watched for this long after the last input. Lag the user is not
 * interacting with is not felt, and an always-on frame loop would wake the
 * thread sixty times a second while Kore sits idle.
 */
const WATCH_AFTER_INPUT_MS = 1000

/** Where an input landed; the tracker asks only for a line it writes. */
function placeOf(target: EventTarget | null): InputPlace {
  if (!(target instanceof Element)) {
    return { kind: 'other' }
  }
  const editor = target.closest('.ProseMirror')
  if (editor !== null) {
    return { kind: 'note', chars: editor.textContent.length }
  }
  return target.closest('[data-note-path]') === null ? { kind: 'other' } : { kind: 'list' }
}

/** Run `callback` once the next frame has been painted. */
function afterNextPaint(callback: () => void): void {
  requestAnimationFrame(() => {
    void yieldToEventLoop().then(callback)
  })
}

/**
 * Write lag the user feels into the local log, silently: every freeze of the
 * screen and every key or click that took longer than 100 ms to show, with
 * what the user was doing and the size of the note, plus a summary of input
 * latency every five minutes of use. The thresholds and wording live in
 * `@kore/core`'s `ResponsivenessTracker`; this file only measures. Main
 * window of the native shell only, on Mac and iPhone alike.
 */
export function installResponsivenessLog(): void {
  if (!isNativeShell() || !isMainWindow()) {
    return
  }
  const tracker = new ResponsivenessTracker(performance.now())
  const write = (line: string | null) => {
    if (line !== null) {
      logWebview('info', line).catch(() => {})
    }
  }

  let lastKind: InputKind = 'key'
  let lastTarget: EventTarget | null = null
  let lastInputAt = -Infinity
  let previousFrame: number | null = null
  let watching = false

  const onFrame = (frameTime: number) => {
    if (document.hidden || frameTime - lastInputAt > WATCH_AFTER_INPUT_MS) {
      watching = false
      previousFrame = null
      lastTarget = null
      write(tracker.summary(frameTime))
      return
    }
    if (previousFrame !== null) {
      const target = lastTarget
      write(tracker.recordFrameGap(lastKind, previousFrame, frameTime, () => placeOf(target)))
    }
    previousFrame = frameTime
    requestAnimationFrame(onFrame)
  }

  const noteInput = (kind: InputKind, event: Event) => {
    lastKind = kind
    lastTarget = event.target
    lastInputAt = performance.now()
    if (!watching) {
      watching = true
      requestAnimationFrame(onFrame)
    }
  }

  const measure = (kind: 'key' | 'tap', event: Event) => {
    noteInput(kind, event)
    const start = event.timeStamp
    const target = event.target
    afterNextPaint(() => {
      write(tracker.recordInput(kind, start, performance.now(), () => placeOf(target)))
    })
  }

  const options = { capture: true, passive: true } as const
  window.addEventListener('keydown', (event) => measure('key', event), options)
  window.addEventListener('pointerdown', (event) => measure('tap', event), options)
  window.addEventListener('wheel', (event) => noteInput('scroll', event), options)
  window.addEventListener('scroll', (event) => noteInput('scroll', event), options)
  document.addEventListener('visibilitychange', () => {
    if (document.hidden) {
      write(tracker.summary(performance.now(), true))
    }
  })
}
