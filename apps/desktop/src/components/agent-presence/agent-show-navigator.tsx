import { useEffect } from 'react'
import { agentShowStore } from '@/lib/agent-presence'
import { todayIso } from '@/lib/dates'
import { notePathForRoute, routeForPath } from '@/routing/route'
import { useRouter } from '@/routing/router'

/** Keys that are not typing (moving, shortcuts' modifiers) leave the user "idle". */
const NOT_TYPING = new Set(['Shift', 'Control', 'Alt', 'Meta', 'CapsLock', 'Escape'])

/**
 * Opens the note an agent asked to show (`open_note`) as a tab, at a polite
 * moment: never under the user's fingers. A request that arrives mid-sentence
 * waits until they have been still for a few seconds (core's
 * `AGENT_SHOW_TYPING_GRACE_MS`); the note then lights the passages itself
 * ({@link AgentShowHighlight}). Leaving that note puts the highlight away,
 * so coming back later finds the page as the user left it. Headless; one
 * per workspace.
 */
export function AgentShowNavigator(): null {
  const { route, navigate } = useRouter()

  useEffect(() => {
    const shown = agentShowStore.shown()
    if (shown !== null && notePathForRoute(route, todayIso()) !== shown.path) {
      agentShowStore.dismiss(shown.id)
    }
  }, [route])

  useEffect(() => {
    let lastTypedAt = 0
    let timer: ReturnType<typeof setTimeout> | null = null
    const onKey = (event: KeyboardEvent): void => {
      if (!NOT_TYPING.has(event.key)) {
        lastTypedAt = Date.now()
      }
    }
    const check = (): void => {
      if (timer !== null) {
        clearTimeout(timer)
        timer = null
      }
      const now = Date.now()
      const due = agentShowStore.due(now, lastTypedAt)
      if (due !== null) {
        navigate(routeForPath(due.path))
        agentShowStore.markShown(due)
        return
      }
      const wait = agentShowStore.waitMs(now, lastTypedAt)
      if (wait !== null) {
        // The user typed since the request came in: look again once the
        // grace has run out from their last key.
        timer = setTimeout(check, Math.max(wait, 50))
      }
    }
    document.addEventListener('keydown', onKey, { capture: true })
    const unsubscribe = agentShowStore.subscribe(check)
    return () => {
      unsubscribe()
      document.removeEventListener('keydown', onKey, { capture: true })
      if (timer !== null) {
        clearTimeout(timer)
      }
    }
  }, [navigate])
  return null
}
