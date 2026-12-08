import { useState, type ReactElement } from 'react'
import { ChevronRight } from '@/components/icons'
import type { WikilinkClickHandler } from '@meowdown/core'
import { BacklinkSnippet } from '@/components/backlink-snippet'
import { mentionCountLabel } from '@/lib/backlink-sort'
import type { BacklinkSource } from '@/lib/group-backlinks'
import type { ModClickEvent } from '@/lib/windows/open-in-new-window'

interface BacklinkSourceGroupProps {
  source: BacklinkSource
  /** The first group renders without the space that separates groups. */
  first: boolean
  /**
   * Panel-level toggle. Each change resets the group's own state, which the
   * group chevron can then override until the next panel toggle.
   */
  expanded: boolean
  /**
   * Open the source note (the panel wires this to the router). The click
   * event rides along so ⌘-click can open it in the pane beside this one.
   */
  onOpen: (path: string, event?: ModClickEvent) => void
  /** Navigate a clicked `[[wiki link]]` inside a snippet to its target. */
  onWikilinkClick: WikilinkClickHandler
  /** Resolve `![…](…)` sources inside a snippet to displayable URLs. */
  resolveImageUrl: (src: string) => string | undefined
}

/**
 * One referencing note in the incoming-backlinks section, in old Reflect's
 * presentation: an accent-colored title that opens the note, the linking
 * lines beneath as selectable text, and a chevron in the indent to its
 * left — revealed on hover — that toggles just this group. The group chevron
 * deliberately overrides the panel-level toggle (old Reflect's behavior):
 * collapsing the panel collapses every group, after which one source can be
 * peeked at without re-expanding the rest. A source that mentions the note
 * more than once says how often, muted beside its title. Groups are separated
 * by space alone (no rules, no boxes), like the iPhone section.
 */
export function BacklinkSourceGroup({
  source,
  first,
  expanded: expandedOverride,
  onOpen,
  onWikilinkClick,
  resolveImageUrl,
}: BacklinkSourceGroupProps): ReactElement {
  const [expanded, setExpanded] = useState(expandedOverride)
  const mentions = mentionCountLabel(source.mentionCount)

  // Reset to the panel-level toggle whenever it changes; the group chevron can
  // then locally override again until the next panel toggle. Adjusting state
  // during render (React applies it before paint, no wasted re-render) is the
  // recommended alternative to a prop-syncing effect.
  const [appliedOverride, setAppliedOverride] = useState(expandedOverride)
  if (appliedOverride !== expandedOverride) {
    setAppliedOverride(expandedOverride)
    setExpanded(expandedOverride)
  }

  return (
    <div className="group relative">
      {first ? null : <div aria-hidden className="h-5" />}

      <div className="relative flex items-center gap-2">
        <button
          type="button"
          onClick={(event) => onOpen(source.path, event)}
          className="min-w-0 cursor-pointer truncate text-left text-xs text-accent"
        >
          {source.title}
        </button>
        {mentions === null ? null : (
          <span className="shrink-0 text-xs text-text-muted tabular-nums">{mentions}</span>
        )}

        {source.snippets.length > 0 ? (
          <button
            type="button"
            aria-expanded={expanded}
            aria-label={`${expanded ? 'Collapse' : 'Expand'} references from ${source.title}`}
            onClick={() => setExpanded(!expanded)}
            className="absolute inset-y-0 -left-5 flex items-center text-text-muted opacity-0 transition-opacity group-hover:opacity-100 focus-visible:opacity-100"
          >
            <ChevronRight
              aria-hidden
              className={`size-3 transition-transform ${expanded ? 'rotate-90' : ''}`}
            />
          </button>
        ) : null}
      </div>

      {expanded ? (
        <div className="mt-1 space-y-1">
          {source.snippets.map((snippet) => (
            <BacklinkSnippet
              key={snippet.key}
              text={snippet.text}
              notePath={source.path}
              tasks={snippet.tasks}
              onWikilinkClick={onWikilinkClick}
              resolveImageUrl={resolveImageUrl}
            />
          ))}
        </div>
      ) : null}
    </div>
  )
}
