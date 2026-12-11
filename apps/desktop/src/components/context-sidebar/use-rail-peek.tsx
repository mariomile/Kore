import { useState, type MouseEvent, type ReactElement } from 'react'
import { LinkPeek, type LinkPeekRequest } from '@/components/link-peek'
import { useNoteLinkNavigation } from '@/hooks/use-note-link-navigation'
import { routeForPath } from '@/routing/route'
import { isModEvent } from '@meowdown/core'

/**
 * How a note row in the Details rail behaves: a click reads the note in a
 * peek beside the rail, so the page you were on stays put, and ⌘-click opens
 * it. Returns the row's click handler and the peek to render (null when none).
 */
export function useRailPeek(): {
  open: (path: string, event: MouseEvent<HTMLElement>) => void
  peek: ReactElement | null
} {
  const navigateNoteLink = useNoteLinkNavigation()
  const [request, setRequest] = useState<LinkPeekRequest | null>(null)
  return {
    open: (path, event) => {
      if (isModEvent(event)) {
        navigateNoteLink({ target: routeForPath(path), openInSplit: false })
      } else {
        setRequest({
          target: path.replace(/\.md$/i, ''),
          anchor: event.currentTarget,
          side: 'left',
        })
      }
    },
    peek:
      request === null ? null : (
        <LinkPeek key={request.target} request={request} onClose={() => setRequest(null)} />
      ),
  }
}
