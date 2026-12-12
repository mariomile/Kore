import { useMemo } from 'react'
import { definePlugin } from '@prosekit/core'
import { knownLinkPreview, linkProvider, youtubeVideoRef } from '@kore/core'
import { useExtension } from '@meowdown/react'
import { brandMark, image } from './link-card-dom'
import { createLinkMentionPlugin } from './link-mention-plugin'
import { useOpenCardLink } from './use-open-card-link'
import { strokeGlyph } from './widget-dom'
import { playMomentInNote } from './youtube-previews'

interface LinkMentionsProps {
  /**
   * Whether this note's links may be asked for their favicon. A favicon is a
   * request to the linked host, so a `private: true` note draws only marks
   * it already has; the caller fails closed while privacy is unknown.
   */
  enabled: boolean
}

/** The favicon a Mention shows: the one its preview found, else `/favicon.ico`. */
export function mentionFavicon(url: string): string | null {
  try {
    return knownLinkPreview(url)?.iconUrl ?? new URL('/favicon.ico', url).href
  } catch {
    return null
  }
}

/** A globe: the mark of a site with no logo of its own (yet). */
function globeGlyph(): SVGSVGElement {
  return strokeGlyph(
    [
      'M12 3a9 9 0 1 0 0 18a9 9 0 1 0 0-18',
      'M3 12h18',
      'M12 3c2.5 2.5 3.5 5.5 3.5 9s-1 6.5-3.5 9c-2.5-2.5-3.5-5.5-3.5-9s1-6.5 3.5-9',
    ],
    'kore-mention-icon',
  )
}

/**
 * The pill's mark: the site's own logo for the sites Kore draws as
 * themselves, else its favicon (the one its preview found, else
 * `/favicon.ico`) over a globe that stays when there is none.
 */
function mentionIcon(url: string, fetchable: boolean): SVGSVGElement | HTMLElement {
  const brand = linkProvider(url) ?? (youtubeVideoRef(url) === null ? null : 'youtube')
  if (brand !== null) {
    return brandMark(brand, 'kore-mention-icon')
  }
  const globe = globeGlyph()
  if (!fetchable) {
    return globe
  }
  const favicon = mentionFavicon(url)
  if (favicon === null) {
    return globe
  }
  const slot = document.createElement('span')
  slot.className = 'kore-mention-icon'
  const picture = image('kore-mention-favicon', favicon)
  picture.addEventListener('load', () => globe.remove())
  slot.append(globe, picture)
  return slot
}

/**
 * Titled web links in a line draw as Mention pills: the site's mark and the
 * link's words (`link-mention-plugin`). Mounted as a NoteEditor child.
 */
export function LinkMentions({ enabled }: LinkMentionsProps): null {
  const open = useOpenCardLink()
  useExtension(
    useMemo(
      () =>
        definePlugin(
          createLinkMentionPlugin({
            icon: (url) => mentionIcon(url, enabled),
            // A saved moment of a video in this note plays it from there.
            open: (url, event) => {
              if (!playMomentInNote(event.target, url)) open(url, event)
            },
          }),
        ),
      [enabled, open],
    ),
  )
  return null
}
