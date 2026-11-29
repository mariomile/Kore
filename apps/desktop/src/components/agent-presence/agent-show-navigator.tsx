import { useEffect } from 'react'
import { agentShowStore } from '@/lib/agent-presence'
import { routeForPath } from '@/routing/route'
import { useRouter } from '@/routing/router'

/** Keys that are not typing (moving, shortcuts' modifiers) leave the user "idle". */
const NOT_TYPING = new Set(['Shift', 'Control', 'Alt', 'Meta', 'CapsLock', 'Escape'])

/**
 * Opens the note an agent asked to show (`open_note`) as a tab, at a polite
 * moment: never under the user's fingers. A request that arrives mid-sentence
 * waits until they have been still for a few seconds (core's
 * `AGENT_SHOW_TYPING_GRACE_MS`); the note then lights the passages itself
 * ({@link AgentShowHighlight}). Headless; one per workspace.
 */
export function AgentShowNavigator(): null {
  const { navigate } = useRouter()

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
    document.addEventListener('keydown', onKey, true)
    const unsubscribe = agentShowStore.subscribe(check)
    return () => {
      unsubscribe()
      document.removeEventListener('keydown', onKey, true)
      if (timer !== null) {
        clearTimeout(timer)
      }
    }
  }, [navigate])
  return null
}
