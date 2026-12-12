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

/**
 * A note that arrives this long after the last click or key was not asked
 * for by it (a restored session, a link from another app, an agent).
 */
const OPEN_AFTER_ACTION_MS = 5000

/** Set by {@link installResponsivenessLog}; nothing listens before it. */
let onNoteArrived: ((pane: Element) => void) | null = null

/**
 * A note that was opening is on screen now, whole. Called by the editor's
 * `NoteArrival` with the element the note is drawn in.
 */
export function noteArrived(pane: Element): void {
  onNoteArrived?.(pane)
}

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
 * screen, every key or click that took longer than 50 ms to show and every
 * note that was slow to open, with what the user was doing and the size of
 * the note, plus a summary every five minutes of use: input latency, how
 * long notes took to open, and how smoothly the page scrolled. The
 * thresholds and wording live in `@kore/core`'s `ResponsivenessTracker`;
 * this file only measures. Main window of the native shell only, on Mac and
 * iPhone alike.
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
  /** The last click or key: what a note that opens next was asked for by. */
  let lastActionAt = -Infinity
  let previousFrame: number | null = null
  /** The page scrolled since the previous frame. */
  let scrolled = false
  let watching = false

  const onFrame = (frameTime: number) => {
    // Before the watch can end: a freeze that began while the user was
    // active counts even when it outlasts the watch.
    if (previousFrame !== null && !document.hidden) {
      const target = lastTarget
      write(tracker.recordFrameGap(lastKind, previousFrame, frameTime, () => placeOf(target)))
      if (scrolled) {
        tracker.recordScrollFrame(previousFrame, frameTime)
      }
    }
    scrolled = false
    if (document.hidden || frameTime - lastInputAt > WATCH_AFTER_INPUT_MS) {
      watching = false
      previousFrame = null
      lastTarget = null
      write(tracker.summary(frameTime))
      return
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

  const scroll = (event: Event) => {
    scrolled = true
    noteInput('scroll', event)
  }

  /** Panes whose note has arrived before. */
  const arrived = new WeakSet<Element>()
  onNoteArrived = (pane) => {
    const start = lastActionAt
    // A pane that arrives again is reloading in place (its note changed on
    // disk): nobody opened it.
    const reloading = arrived.has(pane)
    arrived.add(pane)
    if (reloading) {
      return
    }
    afterNextPaint(() => {
      const now = performance.now()
      // One action opens one note, the first to be seen: a tab kept warm in
      // the background, or a day still behind its static drawing, was not
      // asked for.
      if (
        start !== lastActionAt ||
        now - start > OPEN_AFTER_ACTION_MS ||
        !pane.checkVisibility({ opacityProperty: true, visibilityProperty: true })
      ) {
        return
      }
      lastActionAt = -Infinity
      write(
        tracker.recordNoteOpen(
          start,
          now,
          () => pane.querySelector('.ProseMirror')?.textContent.length ?? 0,
        ),
      )
    })
  }

  const options = { capture: true, passive: true } as const
  window.addEventListener(
    'keydown',
    (event) => {
      lastActionAt = event.timeStamp
      measure('key', event)
    },
    options,
  )
  window.addEventListener('pointerdown', (event) => measure('tap', event), options)
  // A press opens nothing; the click it ends in does.
  window.addEventListener(
    'click',
    (event) => {
      lastActionAt = event.timeStamp
    },
    options,
  )
  window.addEventListener('wheel', scroll, options)
  window.addEventListener('scroll', scroll, options)
  document.addEventListener('visibilitychange', () => {
    if (document.hidden) {
      // No frame is drawn while hidden: the gap to the next one is no freeze.
      previousFrame = null
      write(tracker.summary(performance.now(), true))
    }
  })
}
