import { TaskToolError } from '@kore/core/tasks/task-vault'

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
  /** The idempotency key was already used for a different call. */
  | 'IDEMPOTENCY_CONFLICT'
  /** The vault's rules refuse it to this caller. */
  | 'PERMISSION'
  /** The note, or today's free allowance, is at its limit. */
  | 'LIMIT'
  /** Nothing was written, and the same call may work now. */
  | 'TEMPORARY'
  /** Kore Cloud itself broke: nothing was written, and trying again won't help. */
  | 'INTERNAL'
  /** The write may have gone in: `get_operation_status` tells. */
  | 'OUTCOME_UNKNOWN'

/** A refusal the agent should read, not a crash. */
export class ToolError extends TaskToolError {
  constructor(
    message: string,
    readonly code: ToolErrorCode = 'VALIDATION',
    /** What a client may act on beside the code, such as the note's current revision. */
    readonly details: Readonly<Record<string, unknown>> = {},
  ) {
    super(message, code === 'NOT_FOUND' ? 'notFound' : 'refused')
  }
}

/** Any refusal as a {@link ToolError}; the shared task tools only tell a missing task from the rest. */
export function toToolError(error: TaskToolError): ToolError {
  return error instanceof ToolError
    ? error
    : new ToolError(error.message, error.kind === 'notFound' ? 'NOT_FOUND' : 'VALIDATION')
}
