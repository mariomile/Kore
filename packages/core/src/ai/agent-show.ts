import type { AgentPresenceEvent } from './agent-presence'

/**
 * An agent putting a note in front of the user (`kore mcp`'s `open_note`):
 * the note opens and the passages it names are lit, with the agent's
 * avatar beside them. This is the policy over those requests: one at a
 * time (the newest wins), never while the user is typing (the switch waits
 * until their hands have been still for {@link AGENT_SHOW_TYPING_GRACE_MS}),
 * and stale ones dropped. The app does the switching and the drawing.
 */
export interface AgentShow {
  /** Unique per request, so the same passage shown twice plays twice. */
  readonly id: number
  readonly agent: string
  readonly path: string
  readonly passages: readonly string[]
  readonly atMs: number
}

/** The user typed this recently: an agent waits before switching notes. */
export const AGENT_SHOW_TYPING_GRACE_MS = 4_000
/** A request still waiting after this long is no longer worth a switch. */
export const AGENT_SHOW_EXPIRES_MS = 60_000

export interface AgentShowStore {
  /** Queue a `show` event; any other kind is ignored. */
  request(event: AgentPresenceEvent): void
  /**
   * The waiting request, when it is polite to act on it now: the user has
   * not typed for the grace period. Expired requests are dropped here.
   */
  due(nowMs: number, lastTypedAtMs: number): AgentShow | null
  /** How long until {@link due} could answer, or null with nothing waiting. */
  waitMs(nowMs: number, lastTypedAtMs: number): number | null
  /** The app opened the note: its passages are lit from now on. */
  markShown(show: AgentShow): void
  /** What is lit now, if anything. */
  shown(): AgentShow | null
  /** What is lit in `path`, if anything. */
  shownIn(path: string): AgentShow | null
  /** The user dealt with it (edited the note, pressed Esc, left it). */
  dismiss(id: number): void
  subscribe(listener: () => void): () => void
}

export function createAgentShowStore(): AgentShowStore {
  let nextId = 1
  let pending: AgentShow | null = null
  let shown: AgentShow | null = null
  const listeners = new Set<() => void>()
  const notify = (): void => {
    for (const listener of listeners) {
      listener()
    }
  }
  const expired = (show: AgentShow, nowMs: number): boolean =>
    nowMs - show.atMs > AGENT_SHOW_EXPIRES_MS

  return {
    request(event) {
      if (event.kind !== 'show' || event.path === undefined) {
        return
      }
      pending = {
        id: nextId++,
        agent: event.agent,
        path: event.path,
        passages: event.passages ?? [],
        atMs: event.atMs,
      }
      notify()
    },
    due(nowMs, lastTypedAtMs) {
      if (pending !== null && expired(pending, nowMs)) {
        pending = null
      }
      if (pending === null || nowMs - lastTypedAtMs < AGENT_SHOW_TYPING_GRACE_MS) {
        return null
      }
      return pending
    },
    waitMs(nowMs, lastTypedAtMs) {
      if (pending !== null && expired(pending, nowMs)) {
        pending = null
      }
      if (pending === null) {
        return null
      }
      return Math.max(0, lastTypedAtMs + AGENT_SHOW_TYPING_GRACE_MS - nowMs)
    },
    markShown(show) {
      if (pending?.id === show.id) {
        pending = null
      }
      shown = show
      notify()
    },
    shown() {
      return shown
    },
    shownIn(path) {
      return shown?.path === path ? shown : null
    },
    dismiss(id) {
      if (shown?.id === id) {
        shown = null
        notify()
      }
    },
    subscribe(listener) {
      listeners.add(listener)
      return () => {
        listeners.delete(listener)
      }
    },
  }
}
