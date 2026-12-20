import type { ReactElement } from 'react'
import { foldTag, isHtmlPath, type OpenTab } from '@kore/core'
import { SplitTabGlyph } from '@/components/split-tab-glyph'
import { TagIcon } from '@/components/tags/tag-icon'
import { useTagIcons } from '@/hooks/use-tag-icons'
import {
  Book,
  Chart,
  Chat,
  Checklist,
  Folder,
  Globe,
  Graph,
  History,
  Layers,
  LayoutGrid,
  Note,
  Pencil,
  Search,
  Trash,
  Notebook,
} from '@/components/icons'

interface OpenTabIconProps {
  tab: OpenTab
  className?: string
}

/**
 * Render the semantic icon that identifies a workspace tab. A tag page tab
 * carries the tag's own icon (or the `#` glyph), the same mark as its
 * sidebar row.
 */
export function OpenTabIcon({ tab, className }: OpenTabIconProps): ReactElement {
  const tagIcons = useTagIcons()
  if (tab.kind === 'surface' && tab.surface === 'allNotes' && tab.filter.kind === 'tag') {
    return <TagIcon icon={tagIcons.get(foldTag(tab.filter.tag))} className={className} />
  }
  if (tab.kind === 'surface' && tab.surface === 'allNotes' && tab.filter.kind === 'folder') {
    return <Folder aria-hidden className={className} />
  }
  if (tab.kind === 'note') {
    return <Note aria-hidden className={className} />
  }
  if (tab.kind === 'chat') {
    return <Chat aria-hidden className={className} />
  }
  if (tab.kind === 'base') {
    return <LayoutGrid aria-hidden className={className} />
  }
  if (tab.kind === 'canvas') {
    return <Layers aria-hidden className={className} />
  }
  if (tab.kind === 'localGraph') {
    return <Graph aria-hidden className={className} />
  }
  if (tab.kind === 'file') {
    // The same marks as the file's row in a folder: a page for a PDF.
    return isHtmlPath(tab.path) ? (
      <Globe aria-hidden className={className} />
    ) : (
      <Note aria-hidden className={className} />
    )
  }
  if (tab.kind === 'library') {
    return <Book aria-hidden className={className} />
  }
  if (tab.kind === 'split') {
    return <SplitTabGlyph tab={tab} className={className} />
  }
  switch (tab.surface) {
    case 'daily':
      return <Pencil aria-hidden className={className} />
    case 'allNotes':
      return <Note aria-hidden className={className} />
    case 'search':
      return <Search aria-hidden className={className} />
    case 'tasks':
      return <Checklist aria-hidden className={className} />
    case 'insights':
      return <Chart aria-hidden className={className} />
    case 'memory':
      return <Notebook aria-hidden className={className} />
    case 'activity':
      return <History aria-hidden className={className} />
    case 'trash':
      return <Trash aria-hidden className={className} />
    case 'graphMap':
      return <Graph aria-hidden className={className} />
    case 'browser':
      return <Globe aria-hidden className={className} />
  }
}
