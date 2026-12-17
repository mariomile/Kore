import type { ReactElement } from 'react'
import type { OpenPageTab, OpenSplitTab, PaneTree } from '@kore/core'
import { cn } from '@/lib/utils'

/**
 * A split tab's mark: its layout drawn small, the focused pane in the
 * accent, in the box an icon would take. It tells two splits apart at a
 * glance, where one generic "split" glyph would not.
 */
export function SplitTabGlyph({
  tab,
  className,
}: {
  tab: OpenSplitTab
  className?: string | undefined
}): ReactElement {
  return (
    <span aria-hidden className={cn('inline-flex shrink-0 p-px', className)}>
      <GlyphNode node={tab.tree} activePane={tab.activePane} />
    </span>
  )
}

function GlyphNode({
  node,
  activePane,
}: {
  node: PaneTree<OpenPageTab>
  activePane: string
}): ReactElement {
  if (node.kind === 'pane') {
    return (
      <span
        className={cn(
          'min-h-0 min-w-0 flex-1 rounded-[2px]',
          node.id === activePane ? 'bg-accent' : 'bg-current opacity-45',
        )}
      />
    )
  }
  return (
    <span
      className={cn('flex min-h-0 min-w-0 flex-1 gap-px', node.axis === 'column' && 'flex-col')}
    >
      {node.children.map((child, index) => (
        <span
          key={child.id}
          className="flex min-h-0 min-w-0"
          style={{ flexGrow: node.sizes[index] ?? 1, flexBasis: 0 }}
        >
          <GlyphNode node={child} activePane={activePane} />
        </span>
      ))}
    </span>
  )
}
