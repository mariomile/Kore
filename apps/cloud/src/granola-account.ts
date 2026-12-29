import type { ConnectorAccount } from './connector-run'

/**
 * What Kore Cloud keeps of the Granola connection between runs beside what
 * every source does: the key, how far the read of the meeting list has come,
 * and when a new one is due.
 */

/** How long after the start of one full read the next one is due. */
const FULL_READ_EVERY_MS = 24 * 60 * 60 * 1000

/** How far a read of the meeting list has come. */
export interface ListPosition {
  /** The page to read next; `null`: the first. */
  cursor: string | null
  /** The ids on that page with no note to give (no summary, gone), which the page's next reading skips. */
  skipped: string[]
}

export interface GranolaAccount extends ConnectorAccount {
  token: string
  /** When the last finished full read started; `null` until the first import is through. */
  fullReadAt: string | null
  /** The full read under way, which each run takes further. */
  fullRead: (ListPosition & { readonly startedAt: string }) | null
  /**
   * New meetings waiting for their daily notes, by Granola id: the link
   * names the note where it is when the line goes in ("Apply" may move it).
   */
  pendingDaily: { id: string; title: string; date: string; time: string | null }[]
}

/** An account as any Worker wrote it: before 0.27.0, `since` was the start of the last finished pass. */
type StoredAccount = Omit<GranolaAccount, 'fullReadAt' | 'fullRead'> &
  Partial<Pick<GranolaAccount, 'fullReadAt' | 'fullRead'>> & {
    since?: string | null
    pass?: unknown
  }

export function upgradeGranolaAccount(stored: StoredAccount): GranolaAccount {
  const { since = null, pass: _pass, fullReadAt = since, fullRead = null, ...account } = stored
  return { ...account, fullReadAt, fullRead }
}

/** A read of every meeting, from the first page. */
export function newFullRead(now: Date): NonNullable<GranolaAccount['fullRead']> {
  return { startedAt: now.toISOString(), cursor: null, skipped: [] }
}

/**
 * The full read to go on with: the one under way, or a new one when none has
 * finished, one was asked for since the last started, or a day has passed.
 * One still under way after a day starts over, as its cursor may have gone
 * stale; `null` when none is due.
 */
export function dueFullRead(
  account: GranolaAccount,
  askedAt: string | null,
  now: Date,
): GranolaAccount['fullRead'] {
  const { fullRead, fullReadAt } = account
  const last = fullRead?.startedAt ?? fullReadAt
  if (
    last === null ||
    (fullRead === null && askedAt !== null && askedAt > last) ||
    now.getTime() - Date.parse(last) > FULL_READ_EVERY_MS
  ) {
    return newFullRead(now)
  }
  return fullRead
}
