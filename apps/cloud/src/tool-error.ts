import { ToolRefusal } from '@kore/core/agent-tools/tool-refusal'
import { ALLOWANCE_SPENT, describeFailure, isAllowanceSpent, isDatabaseError } from './d1-errors'

/**
 * Why a tool call did not do what it was asked, as a client can act on it:
 * fix the arguments, read again, try again, or ask how a write ended.
 */
export type ToolErrorCode =
  /** An argument is missing or wrong. */
  | 'VALIDATION'
  /** No note, task or tool answers the name given. */
  | 'NOT_FOUND'
  /** Several notes have the title given, so a write can't tell which one is meant. */
  | 'AMBIGUOUS_TITLE'
  /** Something is already at that title or path. */
  | 'ALREADY_EXISTS'
  /** The vault has no type by that name. */
  | 'UNKNOWN_TYPE'
  /** The type is not as it was when the caller read its schema. */
  | 'SCHEMA_CHANGED'
  /** The note is not at the revision the caller expected. */
  | 'REVISION_CONFLICT'
  /** The vault changed since the page a cursor comes from. */
  | 'STALE_CURSOR'
  /** The idempotency key was already used for a different call. */
  | 'IDEMPOTENCY_CONFLICT'
  /** The vault's rules refuse it to this caller. */
  | 'PERMISSION'
  /** The note, or the call, is larger than Kore Cloud takes. */
  | 'LIMIT'
  /** Cloudflare's free daily allowance is spent: nothing was written, and the same call works tomorrow. */
  | 'ALLOWANCE'
  /** Others kept writing to the same note: nothing was written, and the same call may work now. */
  | 'CONTENDED'
  /** The database did not answer: nothing was written, and the same call may work now. */
  | 'TEMPORARY'
  /** Kore Cloud itself broke: nothing was written, and trying again won't help. */
  | 'INTERNAL'
  /** The write may have gone in: `get_operation_status` tells. */
  | 'OUTCOME_UNKNOWN'

/** What a code means for the caller, and for the rest of a batch. */
interface Failure {
  readonly outcome: 'conflict' | 'invalid' | 'retryable' | 'unknown' | 'failed'
  /** Whether the operations after it would fail too, whatever note they are for. */
  readonly stopsBatch?: true
}

/** What each code means: `invalid` and `conflict` are the caller's to mend, the others are Kore Cloud's own. */
export const FAILURES: Record<ToolErrorCode, Failure> = {
  VALIDATION: { outcome: 'invalid' },
  NOT_FOUND: { outcome: 'invalid' },
  AMBIGUOUS_TITLE: { outcome: 'invalid' },
  UNKNOWN_TYPE: { outcome: 'invalid' },
  PERMISSION: { outcome: 'invalid' },
  LIMIT: { outcome: 'invalid' },
  STALE_CURSOR: { outcome: 'invalid' },
  ALREADY_EXISTS: { outcome: 'conflict' },
  SCHEMA_CHANGED: { outcome: 'conflict' },
  REVISION_CONFLICT: { outcome: 'conflict' },
  IDEMPOTENCY_CONFLICT: { outcome: 'conflict' },
  CONTENDED: { outcome: 'retryable' },
  TEMPORARY: { outcome: 'retryable', stopsBatch: true },
  ALLOWANCE: { outcome: 'retryable', stopsBatch: true },
  OUTCOME_UNKNOWN: { outcome: 'unknown', stopsBatch: true },
  INTERNAL: { outcome: 'failed' },
}

const BREAKDOWNS: ReadonlySet<string> = new Set(
  Object.entries(FAILURES)
    .filter(([, { outcome }]) => outcome !== 'invalid' && outcome !== 'conflict')
    .map(([code]) => code),
)

/** Whether a call that ended with `outcome` was failed by Kore Cloud itself. */
export function isBreakdown(outcome: string): boolean {
  return BREAKDOWNS.has(outcome)
}

/** A {@link ToolRefusal} with what a client can act on. */
export class ToolError extends ToolRefusal {
  constructor(
    message: string,
    readonly code: ToolErrorCode = 'VALIDATION',
    /** What a client may act on beside the code, such as the note's current revision. */
    readonly details: Readonly<Record<string, unknown>> = {},
  ) {
    super(message, code === 'NOT_FOUND' ? 'notFound' : 'refused')
  }
}

/**
 * What to tell the agent when call `id` of `tool` threw `cause`: a refusal as
 * it is, anything else put in words and logged under that id. The shared task
 * tools only tell a missing task from the rest.
 */
export function reportFailure(tool: string, cause: unknown, id: string): ToolError {
  if (cause instanceof ToolError) {
    return cause
  }
  if (cause instanceof ToolRefusal) {
    return new ToolError(cause.message, cause.kind === 'notFound' ? 'NOT_FOUND' : 'VALIDATION')
  }
  console.error('mcp: call failed', { id, tool, cause: describeFailure(cause) })
  const details = { request_id: id }
  if (isAllowanceSpent(cause)) {
    return new ToolError(ALLOWANCE_SPENT, 'ALLOWANCE', details)
  }
  return isDatabaseError(cause)
    ? new ToolError(
        'Kore Cloud could not read the vault just now. Try again.',
        'TEMPORARY',
        details,
      )
    : new ToolError(
        'Kore Cloud broke on this call. The same call would likely break again.',
        'INTERNAL',
        details,
      )
}
