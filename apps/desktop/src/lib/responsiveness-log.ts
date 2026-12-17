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

type Write = (line: string | null) => void

/** The frames drawn while the user is active. */
interface FrameWatch {
  /** The user did something: watch the frames that follow. */
  readonly input: (kind: InputKind, event: Event) => void
  /** The page scrolled: the frame that follows is one of the scroll. */
  readonly scrolled: (event: Event) => void
  /** The window is hidden: the gap to its next frame is no freeze. */
  readonly pause: () => void
}

/** How long notes take to open. */
interface NoteOpenTimer {
  /** A click or key: what a note that opens next was asked for by. */
  readonly asked: (event: Event) => void
  /** A note is drawn, whole, in `pane`. */
  readonly arrived: (pane: Element) => void
}

/** Set by {@link installResponsivenessLog}; nothing listens before it. */
let noteOpens: NoteOpenTimer | null = null

/**
 * A note that was opening is on screen now, whole. Called by the editor's
 * `NoteArrival` with the element the note is drawn in.
 */
export function noteArrived(pane: Element): void {
  noteOpens?.arrived(pane)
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
 * Freezes of the screen, and how smoothly the page scrolls: every gap
 * between two frames, for {@link WATCH_AFTER_INPUT_MS} after each input.
 */
function watchFrames(tracker: ResponsivenessTracker, write: Write): FrameWatch {
  let lastKind: InputKind = 'key'
  let lastTarget: EventTarget | null = null
  let lastInputAt = -Infinity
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

  const input = (kind: InputKind, event: Event) => {
    lastKind = kind
    lastTarget = event.target
    lastInputAt = performance.now()
    if (!watching) {
      watching = true
      requestAnimationFrame(onFrame)
    }
  }

  return {
    input,
    scrolled: (event) => {
      scrolled = true
      input('scroll', event)
    },
    pause: () => {
      previousFrame = null
    },
  }
}

/**
 * Each note's opening, from the click or key that asked for it to the frame
 * that shows the note whole.
 */
function timeNoteOpens(tracker: ResponsivenessTracker, write: Write): NoteOpenTimer {
  let askedAt = -Infinity
  /** Panes whose note has arrived before. */
  const seen = new WeakSet<Element>()

  return {
    asked: (event) => {
      askedAt = event.timeStamp
    },
    arrived: (pane) => {
      const start = askedAt
      // A note that arrives again in the pane it is already in was not
      // opened: its editor was made anew (the note became writable, a
      // conflict was settled).
      const again = seen.has(pane)
      seen.add(pane)
      if (again) {
        return
      }
      afterNextPaint(() => {
        const now = performance.now()
        // One action opens one note, the first to be seen: a tab kept warm in
        // the background, or a day still behind its static drawing, was not
        // asked for. An engine that cannot tell which is seen (WebKit before
        // Safari 17.4, on systems Kore still runs on) times none.
        if (
          start !== askedAt ||
          now - start > OPEN_AFTER_ACTION_MS ||
          !('checkVisibility' in pane) ||
          !pane.checkVisibility({ opacityProperty: true, visibilityProperty: true })
        ) {
          return
        }
        askedAt = -Infinity
        write(
          tracker.recordNoteOpen(
            start,
            now,
            () => pane.querySelector('.ProseMirror')?.textContent.length ?? 0,
          ),
        )
      })
    },
  }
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
  const write: Write = (line) => {
    if (line !== null) {
      logWebview('info', line).catch(() => {})
    }
  }
  const frames = watchFrames(tracker, write)
  const opens = timeNoteOpens(tracker, write)
  noteOpens = opens

  /** One key or press, timed to the frame that shows what it did. */
  const measure = (kind: 'key' | 'tap', event: Event) => {
    frames.input(kind, event)
    const start = event.timeStamp
    const target = event.target
    afterNextPaint(() => {
      write(tracker.recordInput(kind, start, performance.now(), () => placeOf(target)))
    })
  }

  const options = { capture: true, passive: true } as const
  window.addEventListener(
    'keydown',
    (event) => {
      opens.asked(event)
      measure('key', event)
    },
    options,
  )
  window.addEventListener('pointerdown', (event) => measure('tap', event), options)
  // A press opens nothing; the click it ends in does.
  window.addEventListener('click', opens.asked, options)
  window.addEventListener('wheel', frames.scrolled, options)
  window.addEventListener('scroll', frames.scrolled, options)
  document.addEventListener('visibilitychange', () => {
    if (document.hidden) {
      frames.pause()
      write(tracker.summary(performance.now(), true))
    }
  })
}
