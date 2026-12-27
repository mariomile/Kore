/**
 * How a wiki-link target is normalized for matching, and what looking one up
 * answers. Pure: the lookup itself is the index's (`indexing/queries.ts`).
 */

import { isCalendarDate } from '@kore/utils'
import { foldKey } from './keys'

const ISO_DATE_RE = /^\d{4}-\d{2}-\d{2}$/

/** A wiki-link target normalized for matching. */
export interface NormalizedTarget {
  /** Original target, trimmed. */
  raw: string
  /** Case-folded key for case-insensitive title/alias matching. */
  key: string
  /** Set when the target is a **real** `YYYY-MM-DD` daily-note reference. */
  date?: string
}

/**
 * Trim, case-fold, and detect a `YYYY-MM-DD` daily-note target. Detection is
 * calendar-valid, not just shape-valid: an impossible date (`2026-02-31`) must
 * not be offered or resolved as a daily anywhere — the desktop's daily route
 * validates the calendar, so a shape-only match here would diverge (suggested
 * as a daily, but clicking it would create a regular note).
 */
export function normalizeWikiTarget(target: string): NormalizedTarget {
  const raw = target.trim()
  const normalized: NormalizedTarget = { raw, key: foldKey(raw) }
  if (ISO_DATE_RE.test(raw) && isCalendarDate(raw)) {
    normalized.date = raw
  }
  return normalized
}

/** Outcome of resolving a `[[wiki link]]` against the graph. */
export type Resolution = { kind: 'resolved'; ref: string } | { kind: 'unresolved'; text: string }

export function resolved(ref: string): Resolution {
  return { kind: 'resolved', ref }
}

export function unresolved(text: string): Resolution {
  return { kind: 'unresolved', text }
}
