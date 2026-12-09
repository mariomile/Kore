import { useLayoutEffect, type RefObject } from 'react'
import { mentionFavicon } from './link-mentions'
import { isWebUrl } from './open-external-link'

/**
 * Draw the titled web links of a read-only rendering (`MarkdownView`) as the
 * editor's Mention pills (`link-mention-plugin`), so a day drawn statically
 * in the daily stream reads its links the way the editor does. Only classes
 * and a style property change, as `use-date-chip-dom` does, so the
 * renderer's own tree stays intact. A link that reads as its own address is
 * a plain link, there and in the editor.
 */
function decorateMentions(host: Element, favicons: boolean): void {
  for (const link of host.querySelectorAll<HTMLAnchorElement>('a.md-link')) {
    const href = link.getAttribute('href') ?? ''
    const text = (link.textContent ?? '').trim()
    const mention = isWebUrl(href) && text !== '' && text !== href
    link.classList.toggle('kore-mention-static', mention)
    const favicon = mention && favicons ? mentionFavicon(href) : null
    if (favicon === null) {
      link.style.removeProperty('--kore-mention-favicon')
    } else {
      link.style.setProperty('--kore-mention-favicon', `url("${encodeURI(favicon)}")`)
    }
  }
}

/**
 * Keep the titled links under `hostRef` drawn as Mention pills while it is
 * mounted. `favicons` is whether their sites may be asked for one (the
 * host's privacy gate). The observer catches a re-render of the view.
 */
export function useMentionDom(hostRef: RefObject<HTMLElement | null>, favicons: boolean): void {
  useLayoutEffect(() => {
    const host = hostRef.current
    if (host === null) {
      return
    }
    decorateMentions(host, favicons)
    const observer = new MutationObserver(() => {
      decorateMentions(host, favicons)
    })
    observer.observe(host, { subtree: true, childList: true, characterData: true })
    return () => {
      observer.disconnect()
    }
  }, [hostRef, favicons])
}
