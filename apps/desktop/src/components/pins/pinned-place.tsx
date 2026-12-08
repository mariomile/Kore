import type { ReactElement } from 'react'
import type { PinnedPlace } from '@kore/core'
import { Folder } from '@/components/icons'
import { TagIcon } from '@/components/tags/tag-icon'
import type { Route } from '@/routing/route'

/** The page a pinned folder or type opens, on Mac and iPhone. */
export function routeForPinnedPlace(place: PinnedPlace): Route {
  return place.kind === 'folder'
    ? { kind: 'allNotes', filter: { kind: 'folder', folder: place.target } }
    : { kind: 'allNotes', filter: { kind: 'tag', tag: place.target } }
}

interface PinnedPlaceIconProps {
  place: PinnedPlace
  className: string
  emojiClassName: string
}

/** A pinned place's glyph: its type's icon, else a folder or a `#`. */
export function PinnedPlaceIcon({
  place,
  className,
  emojiClassName,
}: PinnedPlaceIconProps): ReactElement {
  return place.icon === undefined && place.kind === 'folder' ? (
    <Folder aria-hidden className={className} />
  ) : (
    <TagIcon icon={place.icon} className={className} emojiClassName={emojiClassName} />
  )
}
