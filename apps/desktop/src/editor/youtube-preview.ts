import { clockLabel, youtubeApiPlayerUrl, youtubeVideoRef, type YouTubeVideoRef } from '@kore/core'
import { PLAYER_ALLOW } from './link-card-dom'
import { claimPlayback, releasePlayback } from './playback'
import { element, strokeGlyph } from './widget-dom'

/**
 * A YouTube Preview (`![](youtube-url)`) that plays inside the note. Meowdown
 * draws the poster and lets the host play it instead (its click event is
 * cancelable); Kore does, so the video can do three things a plain embed
 * cannot: keep playing in a small player docked to the corner when it
 * scrolls out of view, save the playing second into the note ("Save
 * moment"), and jump to a moment when one of those links is pressed.
 *
 * The player is YouTube's own frame with its JavaScript API on, talked to
 * over `postMessage`. Nothing loads until Play.
 */

/** The fields of Meowdown's `meowdown-embed-youtube-click` event Kore reads. */
export interface YouTubeClickDetail {
  readonly videoId: string
  readonly startSeconds: number
  /** The poster image (or its button) that was pressed. */
  readonly element: Element
}

export const YOUTUBE_CLICK_EVENT = 'meowdown-embed-youtube-click'

/** Read a click event's detail, or null when it is not Meowdown's. */
export function youtubeClickDetail(event: Event): YouTubeClickDetail | null {
  if (!(event instanceof CustomEvent)) {
    return null
  }
  const detail: unknown = event.detail
  if (typeof detail !== 'object' || detail === null) {
    return null
  }
  const { videoId, startSeconds, element: pressed } = detail as Record<string, unknown>
  return typeof videoId === 'string' && pressed instanceof Element
    ? {
        videoId,
        startSeconds: typeof startSeconds === 'number' ? startSeconds : 0,
        element: pressed,
      }
    : null
}

/** What a playing preview asks of the editor around it. */
export interface YouTubePreviewHost {
  /** Write a moment line under the video drawn at `at` (its stage, or its chips). */
  saveMoment: (at: Element, videoId: string, seconds: number) => void
}

interface PlayingVideo {
  readonly videoId: string
  readonly frame: HTMLIFrameElement
  /** The second it is at, as YouTube last reported it. */
  seconds: number
  readonly stop: () => void
}

let playing: PlayingVideo | null = null

const YOUTUBE_ORIGINS = new Set(['https://www.youtube-nocookie.com', 'https://www.youtube.com'])

/** Send a player API command to `frame`. */
function command(frame: HTMLIFrameElement, func: string, args: readonly unknown[] = []): void {
  frame.contentWindow?.postMessage(JSON.stringify({ event: 'command', func, args }), '*')
}

/** The playing second a message from the player reports, or null. */
function reportedSeconds(data: unknown): number | null {
  if (typeof data !== 'string') {
    return null
  }
  let message: unknown
  try {
    message = JSON.parse(data)
  } catch {
    return null
  }
  if (typeof message !== 'object' || message === null) {
    return null
  }
  const info: unknown = (message as { info?: unknown }).info
  const time: unknown =
    typeof info === 'object' && info !== null
      ? (info as { currentTime?: unknown }).currentTime
      : null
  return typeof time === 'number' && Number.isFinite(time) ? time : null
}

function pillButton(className: string, label: string, text: string): HTMLButtonElement {
  const button = element('button', className, text)
  button.type = 'button'
  button.setAttribute('aria-label', label)
  return button
}

/**
 * Play `detail`'s video in place of its poster. Returns false (the poster
 * plays it the default way) when the poster is not where Meowdown draws it.
 */
export function startYouTubePreview(detail: YouTubeClickDetail, host: YouTubePreviewHost): boolean {
  const poster = detail.element.closest('[data-poster]')
  if (!(poster instanceof HTMLElement)) {
    return false
  }
  const video: YouTubeVideoRef = {
    videoId: detail.videoId,
    startSeconds: detail.startSeconds > 0 ? detail.startSeconds : null,
  }
  const slot = element('div', 'kore-yt-slot')
  const stage = element('div', 'kore-yt-stage')
  const frame = element('iframe', 'kore-yt-frame')
  frame.src = youtubeApiPlayerUrl(video, window.location.origin)
  frame.title = 'YouTube video'
  frame.allow = PLAYER_ALLOW
  frame.allowFullscreen = true
  frame.referrerPolicy = 'strict-origin-when-cross-origin'

  const bar = element('div', 'kore-yt-bar')
  const clock = element('span', 'kore-yt-clock', clockLabel(detail.startSeconds))
  const save = pillButton('kore-yt-save', 'Save this moment to the note', '+ Save moment')
  const close = element('button', 'kore-yt-close')
  close.type = 'button'
  close.setAttribute('aria-label', 'Close player')
  close.append(strokeGlyph(['M6 6l12 12', 'M18 6L6 18']))
  const status = element('span', 'kore-yt-status', 'Playing in the note')
  bar.append(status, clock, save)
  stage.append(frame, close, bar)
  slot.append(stage)
  poster.replaceWith(slot)

  const state: PlayingVideo = {
    videoId: detail.videoId,
    frame,
    seconds: detail.startSeconds,
    stop: () => {
      observer?.disconnect()
      dock(stage, false)
      window.removeEventListener('message', onMessage)
      slot.replaceWith(poster)
      releasePlayback(state.stop)
      if (playing === state) {
        playing = null
      }
    },
  }

  const onMessage = (event: MessageEvent) => {
    if (event.source !== frame.contentWindow || !YOUTUBE_ORIGINS.has(event.origin)) {
      return
    }
    const seconds = reportedSeconds(event.data)
    if (seconds !== null) {
      state.seconds = seconds
      clock.textContent = clockLabel(seconds)
    }
  }
  window.addEventListener('message', onMessage)
  // The API reports the time only to a page that said it is listening.
  frame.addEventListener('load', () => {
    frame.contentWindow?.postMessage(JSON.stringify({ event: 'listening', id: 1 }), '*')
  })

  save.addEventListener('click', (event) => {
    event.preventDefault()
    host.saveMoment(stage, detail.videoId, state.seconds)
  })
  close.addEventListener('click', (event) => {
    event.preventDefault()
    state.stop()
  })

  // Out of view, the video keeps playing in a small player in the corner;
  // the slot keeps its room so the note does not jump.
  let observer: IntersectionObserver | null = null
  if (typeof IntersectionObserver !== 'undefined') {
    observer = new IntersectionObserver((entries) => {
      if (!slot.isConnected) {
        state.stop()
        return
      }
      const docked = !entries.some((entry) => entry.isIntersecting)
      if (docked === stage.hasAttribute('data-docked')) {
        return
      }
      slot.style.height = docked ? `${slot.offsetHeight}px` : ''
      dock(stage, docked)
    })
    observer.observe(slot)
  }

  claimPlayback(state.stop)
  playing = state
  return true
}

/**
 * Dock the stage to the window's corner, or back into its slot. A fixed box
 * inside the note would be clipped by the pane around it, so the docked
 * player rides the top layer as a manual popover: it is not moved in the
 * DOM, so the video keeps playing without reloading.
 */
function dock(stage: HTMLElement, docked: boolean): void {
  if (docked === stage.hasAttribute('data-docked')) {
    return
  }
  stage.toggleAttribute('data-docked', docked)
  if (typeof stage.showPopover !== 'function') {
    return
  }
  if (docked) {
    stage.popover = 'manual'
    stage.showPopover()
  } else if (stage.popover !== null) {
    stage.hidePopover()
    stage.removeAttribute('popover')
  }
}

/**
 * Jump the playing video to the moment `href` links (`youtu.be/ID?t=425`),
 * when it is that video. Returns false (open the link) otherwise.
 */
export function seekPlayingVideo(href: string): boolean {
  const target = youtubeVideoRef(href)
  if (playing === null || target === null || target.videoId !== playing.videoId) {
    return false
  }
  const seconds = target.startSeconds ?? 0
  command(playing.frame, 'seekTo', [seconds, true])
  command(playing.frame, 'playVideo')
  playing.seconds = seconds
  return true
}

/** The second `videoId` is playing at in the note, or null when it is not playing. */
export function playingSeconds(videoId: string): number | null {
  return playing?.videoId === videoId ? playing.seconds : null
}
