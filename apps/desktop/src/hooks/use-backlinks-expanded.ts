import { useState } from 'react'
import { useSessionFlag } from '@/lib/use-session-flag'

/**
 * Session-wide (all notes) expanded state, old Kore's `backlinks-expanded`.
 * Collapsed until the user opens it (Mario, 2026-12-13): a note opens on its
 * own text, with only the linking notes' titles beneath it.
 */
const EXPANDED_STORAGE_KEY = 'kore.backlinks-expanded'

/** The section's expansion: the shared flag plus the menu's Expand all / Collapse all. */
export interface BacklinksExpansion {
  expanded: boolean
  setExpanded: (next: boolean) => void
  /**
   * Set every group of this section to `next`, including groups whose own
   * chevron overrode the section flag (which a plain flag write that leaves
   * the flag unchanged would not reach).
   */
  setAll: (next: boolean) => void
  /** Bumped by {@link BacklinksExpansion.setAll}; part of each group's key so they remount. */
  epoch: number
}

/**
 * The incoming-backlinks section's expansion. The flag is one for the whole
 * session, shared live across every mounted surface — the desktop daily
 * stream shows one panel per day (and the mobile carousel one per mounted
 * slide), and the header toggle must move them together, not just the
 * instance that was tapped. Expand all / Collapse all also reset this
 * section's per-group overrides.
 */
export function useBacklinksExpansion(): BacklinksExpansion {
  const [expanded, setExpanded] = useSessionFlag(EXPANDED_STORAGE_KEY, false)
  const [epoch, setEpoch] = useState(0)
  return {
    expanded,
    setExpanded,
    setAll: (next) => {
      setExpanded(next)
      setEpoch((current) => current + 1)
    },
    epoch,
  }
}
