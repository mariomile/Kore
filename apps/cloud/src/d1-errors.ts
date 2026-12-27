/**
 * What a failed D1 call tells, by the messages Cloudflare documents
 * (developers.cloudflare.com/d1/observability/debug-d1).
 */

export const ALLOWANCE_SPENT =
  "Kore Cloud used up Cloudflare's free daily database allowance. It starts again at 00:00 UTC, or right away on Workers Paid."

function messageOf(cause: unknown): string {
  return cause instanceof Error ? cause.message : String(cause)
}

/** Whether D1 refused a query because the free plan's daily reads or writes are spent. */
export function isAllowanceSpent(cause: unknown): boolean {
  return /\bdaily rows? (?:read|writ)/i.test(messageOf(cause))
}

/** Whether the database failed, rather than Kore's own code. */
export function isDatabaseError(cause: unknown): boolean {
  return (
    /D1_|D1 DB|SQLITE_|network connection lost/i.test(messageOf(cause)) || isAllowanceSpent(cause)
  )
}

/**
 * Whether a batch that failed so is certain to have left nothing: SQLite
 * undid it, or D1 never took it on. After any other failure, a lost
 * connection above all, the batch may still go in.
 */
export function isUndone(cause: unknown): boolean {
  return isAllowanceSpent(cause) || /SQLITE_|D1 DB is overloaded/i.test(messageOf(cause))
}

/**
 * A failure as the logs may hold it. The message of an error in Kore's code
 * can quote the note it broke on, so only its kind and place are told.
 */
export function describeFailure(cause: unknown): string {
  if (isDatabaseError(cause) || !(cause instanceof Error)) {
    return messageOf(cause).slice(0, 300)
  }
  const place = cause.stack?.split('\n').find((line) => /^\s+at /.test(line)) ?? ''
  return `${cause.name}${place.replace(/^\s+/, ' ')}`
}
