import { useSyncExternalStore } from 'react'
import {
  agentPresenceChangesWithTime,
  agentPresenceClockKey,
  createAgentPresenceStore,
  createAgentShowStore,
  type AgentPresence,
  type AgentPresenceEvent,
  type AgentShow,
} from '@kore/core'

/**
 * The app's one picture of agents working in the vault (core's
 * `createAgentPresenceStore`), shared by the presence pill, the note
 * shading and the sidebar. Module scope because every pane and both
 * surfaces read the same agents, and one clock serves them all: it ticks
 * only while time can still change the picture (reads fade, quiet agents
 * turn idle), and stops once every agent is gone or only waits for Undo.
 */
export const agentPresenceStore = createAgentPresenceStore()

const TICK_MS = 1_000
const EMPTY: readonly AgentPresence[] = []

let picture: readonly AgentPresence[] = EMPTY
let clockKey = ''
let timer: ReturnType<typeof setInterval> | null = null
const listeners = new Set<() => void>()

/**
 * Re-read the picture. An event always redraws; a clock tick redraws only
 * when it changed what time changes, so a quiet second never re-renders
 * every row and editor.
 */
function refresh(fromClock: boolean): void {
  const next = agentPresenceStore.snapshot(Date.now())
  const key = agentPresenceClockKey(next)
  const changed = !fromClock || key !== clockKey
  clockKey = key
  if (changed) {
    picture = next.length === 0 ? EMPTY : next
  }
  const ticking = agentPresenceChangesWithTime(next)
  if (ticking && timer === null) {
    timer = setInterval(() => refresh(true), TICK_MS)
  } else if (!ticking && timer !== null) {
    clearInterval(timer)
    timer = null
  }
  if (changed) {
    for (const listener of listeners) {
      listener()
    }
  }
}

agentPresenceStore.subscribe(() => refresh(false))

function subscribe(listener: () => void): () => void {
  listeners.add(listener)
  return () => {
    listeners.delete(listener)
  }
}

/** Agents in the vault now, newest activity first. */
export function useAgentPresence(): readonly AgentPresence[] {
  return useSyncExternalStore(subscribe, () => picture)
}

/** The agent reading `path` right now, if any (a string, so rows re-render only on change). */
export function useAgentReading(path: string): string | null {
  return useSyncExternalStore(
    subscribe,
    () => picture.find((agent) => agent.reading.includes(path))?.agent ?? null,
  )
}

/**
 * Notes agents asked to show the user (`open_note`): waiting for a polite
 * moment to switch, then lit in the note until the user deals with them.
 */
export const agentShowStore = createAgentShowStore()

function subscribeShow(listener: () => void): () => void {
  return agentShowStore.subscribe(listener)
}

/** What an agent is showing in `path` right now, if anything. */
export function useAgentShownIn(path: string): AgentShow | null {
  return useSyncExternalStore(subscribeShow, () => agentShowStore.shownIn(path))
}

/** One event from an agent, into every picture it belongs to. */
export function applyAgentEvent(event: AgentPresenceEvent): void {
  agentPresenceStore.apply(event)
  agentShowStore.request(event)
}
