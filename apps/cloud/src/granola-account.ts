import { deleteSetting, readSetting, saveSetting } from './settings-row'

/**
 * What Kore Cloud keeps of the Granola connection between runs: the key, how
 * far the read of the meeting list has come, and when a new one is due.
 */

const ACCOUNT_KEY = 'granola:account'
/** When the owner last asked for every meeting: a row of its own, so no run's progress overwrites it. */
const ASKED_KEY = 'granola:asked'

/** How long after the start of one full read the next one is due. */
const FULL_READ_EVERY_MS = 24 * 60 * 60 * 1000

/** How far a read of the meeting list has come. */
export interface ListPosition {
  /** The page to read next; `null`: the first. */
  cursor: string | null
  /**
   * The ids on that page that gave no note (no summary, gone, refused), which
   * the page's next reading skips.
   */
  skipped: string[]
}

export interface GranolaAccount {
  /** Names this connection: a run started on an earlier one never saves its progress here. */
  connection: string
  token: string
  /** IANA zone the meetings' dates and times are written in. */
  timeZone: string
  /** When the last finished full read started; `null` until the first import is through. */
  fullReadAt: string | null
  /** The full read under way, which each run takes further. */
  fullRead: (ListPosition & { readonly startedAt: string }) | null
  created: number
  /**
   * New meetings waiting for their daily notes, by Granola id: the link
   * names the note where it is when the line goes in ("Apply" may move it).
   */
  pendingDaily: { id: string; title: string; date: string; time: string | null }[]
  lastRunAt: string | null
  lastError: string | null
}

/** An account as any Worker wrote it: before 0.27.0, `since` was the start of the last finished pass. */
interface StoredAccount extends Omit<GranolaAccount, 'fullReadAt' | 'fullRead'> {
  fullReadAt?: string | null
  fullRead?: GranolaAccount['fullRead']
  since?: string | null
  pass?: unknown
}

export async function readGranolaAccount(db: D1Database): Promise<GranolaAccount | null> {
  const stored = await readSetting<StoredAccount>(db, ACCOUNT_KEY)
  if (stored === null) {
    return null
  }
  const { since = null, pass: _pass, fullReadAt = since, fullRead = null, ...account } = stored
  return { ...account, fullReadAt, fullRead }
}

/** Keep a checked key. It may see other meetings than the one before, so all of them are read again. */
export async function saveGranolaKey(
  db: D1Database,
  key: { readonly token: string; readonly timeZone: string },
): Promise<void> {
  await askForFullRead(db)
  const previous = await readGranolaAccount(db)
  await saveSetting(db, ACCOUNT_KEY, {
    connection: previous?.connection ?? crypto.randomUUID(),
    ...key,
    fullReadAt: previous?.fullReadAt ?? null,
    fullRead: null,
    created: previous?.created ?? 0,
    pendingDaily: previous?.pendingDaily ?? [],
    lastRunAt: previous?.lastRunAt ?? null,
    lastError: null,
  } satisfies GranolaAccount)
}

export async function forgetGranolaAccount(db: D1Database): Promise<void> {
  await deleteSetting(db, ACCOUNT_KEY)
}

/** Have every meeting read again: by the next run, or after the full read under way. */
export async function askForFullRead(db: D1Database): Promise<void> {
  await saveSetting(db, ASKED_KEY, new Date().toISOString())
}

/**
 * Start a full read when one is due: none has finished, one was asked for
 * since the last started, or a day has passed. One still under way after a
 * day starts over, as its cursor may have gone stale.
 */
export async function startDueFullRead(
  db: D1Database,
  account: GranolaAccount,
  now: Date,
): Promise<void> {
  const last = account.fullRead?.startedAt ?? account.fullReadAt
  const asked = account.fullRead === null ? await readSetting<string>(db, ASKED_KEY) : null
  if (
    last === null ||
    (asked !== null && asked > last) ||
    now.getTime() - Date.parse(last) > FULL_READ_EVERY_MS
  ) {
    account.fullRead = { startedAt: now.toISOString(), cursor: null, skipped: [] }
  }
}

/**
 * Keep a run's progress; a disconnect or a new key saved meanwhile is never
 * overwritten, and a read begun with the old key doesn't go on with the new.
 */
export async function saveGranolaProgress(
  db: D1Database,
  progress: GranolaAccount,
  now: Date,
): Promise<void> {
  const current = await readGranolaAccount(db)
  if (current === null || current.connection !== progress.connection) {
    return
  }
  const { created, pendingDaily, lastError } = progress
  const { fullReadAt, fullRead } = current.token === progress.token ? progress : current
  await saveSetting(db, ACCOUNT_KEY, {
    ...current,
    fullReadAt,
    fullRead,
    created,
    pendingDaily,
    lastError,
    lastRunAt: now.toISOString(),
  } satisfies GranolaAccount)
}
